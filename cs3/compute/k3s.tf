# k3s cluster: one server and one node, installed by user data.
# No SSH: admin access only through Systems Manager.

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

# The join token of the cluster, in Secrets Manager (not in the user data)
resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

resource "aws_secretsmanager_secret" "k3s_token" {
  name                    = "${local.name}-k3s-token"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "k3s_token" {
  secret_id     = aws_secretsmanager_secret.k3s_token.id
  secret_string = random_password.k3s_token.result
}

# Role of the k3s instances. The API pods use it too.
resource "aws_iam_role" "k3s" {
  name = "${local.name}-k3s-role"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "k3s" {
  for_each   = toset(["AmazonSSMManagedInstanceCore", "AmazonEC2ContainerRegistryReadOnly"])
  role       = aws_iam_role.k3s.name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}

# Only what the portal needs (least privilege). Table and pool come from the data layer.
resource "aws_iam_role_policy" "portal" {
  name = "portal"
  role = aws_iam_role.k3s.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:Scan"]
        Resource = data.terraform_remote_state.persistent.outputs.table_arn
      },
      {
        Effect   = "Allow"
        Action   = ["cognito-idp:AdminCreateUser", "cognito-idp:AdminAddUserToGroup", "cognito-idp:AdminDisableUser", "cognito-idp:AdminUserGlobalSignOut"]
        Resource = data.terraform_remote_state.persistent.outputs.user_pool_arn
      },
      {
        Effect   = "Allow"
        Action   = "ec2:RunInstances"
        Resource = "*"
      },
      {
        Effect    = "Allow"
        Action    = "ec2:CreateTags"
        Resource  = "*"
        Condition = { StringEquals = { "ec2:CreateAction" = "RunInstances" } }
      },
      {
        Effect    = "Allow"
        Action    = "ec2:StopInstances"
        Resource  = "*"
        Condition = { StringEquals = { "aws:ResourceTag/ManagedBy" = "portal" } } # only workplace VMs
      },
      {
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = aws_iam_role.workplace.arn
      },
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = aws_secretsmanager_secret.k3s_token.arn
      }
    ]
  })
}

resource "aws_iam_instance_profile" "k3s" {
  name = "${local.name}-k3s-profile"
  role = aws_iam_role.k3s.name
}

locals {
  registry = data.terraform_remote_state.persistent.outputs.ecr_registry

  # the Kubernetes manifest of the portal, with the values of this environment
  portal_yaml = templatefile("${path.module}/templates/portal.yaml.tftpl", {
    registry           = local.registry
    region             = var.aws_region
    table_name         = data.terraform_remote_state.persistent.outputs.table_name
    user_pool_id       = data.terraform_remote_state.persistent.outputs.user_pool_id
    app_client_id      = aws_cognito_user_pool_client.alb.id
    launch_template_id = aws_launch_template.workplace.id
    subnet_ids         = join(",", aws_subnet.workplace[*].id)
  })
}

resource "aws_instance" "server" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = module.network.app_subnet_ids[0]
  vpc_security_group_ids = [module.network.app_security_group_id]
  iam_instance_profile   = aws_iam_instance_profile.k3s.name

  metadata_options {
    http_tokens                 = "required" # IMDSv2
    http_put_response_hop_limit = 2          # so the pods can use the role
  }

  root_block_device {
    volume_size = 20
    encrypted   = true
  }

  user_data_replace_on_change = true
  user_data = templatefile("${path.module}/templates/k3s-server.sh.tftpl", {
    region       = var.aws_region
    k3s_version  = var.k3s_version
    token_secret = aws_secretsmanager_secret.k3s_token.name
    registry     = local.registry
    portal_yaml  = local.portal_yaml
    alloy_config = templatefile("${path.module}/templates/alloy.alloy.tftpl", { loki_url = var.loki_url })
  })

  tags = {
    Name = "${local.name}-k3s-server"
  }

  depends_on = [module.network, aws_secretsmanager_secret_version.k3s_token]
}

resource "aws_instance" "node" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = module.network.app_subnet_ids[1]
  vpc_security_group_ids = [module.network.app_security_group_id]
  iam_instance_profile   = aws_iam_instance_profile.k3s.name

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_size = 20
    encrypted   = true
  }

  user_data_replace_on_change = true
  user_data = templatefile("${path.module}/templates/k3s-node.sh.tftpl", {
    region       = var.aws_region
    k3s_version  = var.k3s_version
    token_secret = aws_secretsmanager_secret.k3s_token.name
    server_ip    = aws_instance.server.private_ip
    alloy_config = templatefile("${path.module}/templates/alloy.alloy.tftpl", { loki_url = var.loki_url })
  })

  tags = {
    Name = "${local.name}-k3s-node"
  }
}
