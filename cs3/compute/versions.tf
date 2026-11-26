# CS3 compute. This is the part that costs money (network, VPN, k3s, load
# balancer, workplaces). I build it in the morning and destroy it at night.
# use_lockfile needs Terraform 1.10 or newer.

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  backend "s3" {
    bucket       = "innovatech-cs3-tfstate-rahel-7x2k"
    key          = "cs3/compute.tfstate"
    region       = "eu-west-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      CaseStudy = "cs3"
      Layer     = "compute"
    }
  }
}
