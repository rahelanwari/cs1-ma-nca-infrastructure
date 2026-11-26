# Workplace VMs and device management.
# The portal starts one VM per employee from the launch template.
# The VM registers itself in Systems Manager, and the State Manager
# associations below install and check the software every 30 minutes.

resource "aws_iam_role" "workplace" {
  name = "${local.name}-workplace-role"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "workplace" {
  role       = aws_iam_role.workplace.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "workplace" {
  name = "${local.name}-workplace-profile"
  role = aws_iam_role.workplace.name
}

resource "aws_launch_template" "workplace" {
  name                   = "${local.name}-workplace"
  image_id               = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.workplace.id]

  iam_instance_profile {
    arn = aws_iam_instance_profile.workplace.arn
  }

  metadata_options {
    http_tokens = "required"
  }

  block_device_mappings {
    device_name = "/dev/sda1"

    ebs {
      volume_size = 30
      encrypted   = true
    }
  }
}

# The policies: a baseline for every workplace and the apps per role
locals {
  apt = "DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 -y"

  workplace_policies = {
    baseline = {
      tag    = "tag:Type"
      value  = "workplace"
      script = <<-EOT
        ${local.apt} update
        ${local.apt} install unattended-upgrades ufw xfce4 xrdp dbus-x11
        adduser xrdp ssl-cert
        ufw default deny incoming
        ufw --force enable
        systemctl enable --now xrdp
        snap install firefox
      EOT
    }
    apps-hr = {
      tag    = "tag:Role"
      value  = "hr"
      script = "${local.apt} update && ${local.apt} install libreoffice"
    }
    apps-developer = {
      tag    = "tag:Role"
      value  = "developer"
      script = "${local.apt} update && ${local.apt} install git && snap install code --classic"
    }
    apps-sales = {
      tag    = "tag:Role"
      value  = "sales"
      script = "${local.apt} update && ${local.apt} install libreoffice && snap install thunderbird"
    }
  }
}

resource "aws_ssm_association" "workplace" {
  for_each = local.workplace_policies

  association_name    = "${local.name}-${each.key}"
  name                = "AWS-RunShellScript"
  schedule_expression = "rate(30 minutes)"

  parameters = {
    commands = each.value.script
  }

  targets {
    key    = each.value.tag
    values = [each.value.value]
  }
}
