# CS3 data layer (persistent). This part stays: it holds the data that must
# survive a redeploy (FR-07). I never run destroy on this folder.
# use_lockfile needs Terraform 1.10 or newer.

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket       = "innovatech-cs3-tfstate-rahel-7x2k"
    key          = "cs3/persistent.tfstate"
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
      Layer     = "persistent"
    }
  }
}
