# CS3 compute: network, VPN, the workplace subnets and the shared security rules.
# It reads the data layer (table, user pool, registry) from the persistent state.

locals {
  name = "innovatech-cs3-dev"
}

# The outputs of the data layer (cs3/persistent)
data "terraform_remote_state" "persistent" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "cs3/persistent.tfstate"
    region = var.aws_region
  }
}

# Network and VPN: the modules of CS1 and CS2
module "network" {
  source = "../../modules/network"

  project_name      = "innovatech-cs3"
  environment       = "dev"
  data_subnet_cidrs = []
}

module "vpn" {
  source = "../../modules/vpn"

  project_name           = "innovatech-cs3"
  environment            = "dev"
  vpc_id                 = module.network.vpc_id
  private_route_table_id = module.network.private_route_table_id
  db_security_group_id   = module.network.db_security_group_id
  customer_gateway_ip    = var.netlab_public_ip
  tunnel1_preshared_key  = var.vpn_tunnel1_psk
  tunnel2_preshared_key  = var.vpn_tunnel2_psk
}

# Private subnets for the workplace VMs
resource "aws_subnet" "workplace" {
  count             = 2
  vpc_id            = module.network.vpc_id
  cidr_block        = ["10.0.30.0/24", "10.0.31.0/24"][count.index]
  availability_zone = ["eu-west-1a", "eu-west-1b"][count.index]

  tags = {
    Name = "${local.name}-workplace-${count.index + 1}"
  }
}

resource "aws_route_table_association" "workplace" {
  count          = 2
  subnet_id      = aws_subnet.workplace[count.index].id
  route_table_id = module.network.private_route_table_id
}

# The ports k3s needs between the server and the node
resource "aws_security_group_rule" "k3s" {
  for_each = {
    "6443"  = "tcp" # Kubernetes API
    "8472"  = "udp" # pod network (flannel)
    "10250" = "tcp" # kubelet
  }

  type                     = "ingress"
  from_port                = tonumber(each.key)
  to_port                  = tonumber(each.key)
  protocol                 = each.value
  source_security_group_id = module.network.app_security_group_id
  security_group_id        = module.network.app_security_group_id
}

# Workplace VMs: no inbound traffic at all (RDP goes through Systems Manager)
resource "aws_security_group" "workplace" {
  name   = "${local.name}-workplace-sg"
  vpc_id = module.network.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
