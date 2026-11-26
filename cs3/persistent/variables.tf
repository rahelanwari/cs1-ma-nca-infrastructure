variable "aws_region" {
  type    = string
  default = "eu-west-1"
}

variable "admin_email" {
  description = "The first HR account of the portal, and the budget e-mails"
  type        = string
  default     = "560249@student.fontys.nl"
}
