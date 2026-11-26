variable "aws_region" {
  type    = string
  default = "eu-west-1"
}

variable "state_bucket" {
  description = "The S3 bucket that holds the Terraform state (to read the data layer)"
  type        = string
  default     = "innovatech-cs3-tfstate-rahel-7x2k"
}

variable "netlab_public_ip" {
  description = "Public IP address of fw01 in NetLab"
  type        = string
  default     = "145.220.75.5"
}

variable "vpn_tunnel1_psk" {
  type      = string
  sensitive = true
}

variable "vpn_tunnel2_psk" {
  type      = string
  sensitive = true
}

variable "k3s_version" {
  type    = string
  default = "v1.31.4+k3s1"
}

variable "instance_type" {
  type    = string
  default = "t3.medium"
}

variable "loki_url" {
  description = "Loki on mgmt01, through the VPN"
  type        = string
  default     = "http://192.168.20.10:3100/loki/api/v1/push"
}
