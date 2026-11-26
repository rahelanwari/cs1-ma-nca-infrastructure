# The data layer of CS3: the employee table, the Cognito user pool, the image
# registry and the budget. These stay when the compute is destroyed every night.

data "aws_caller_identity" "current" {}

locals {
  name = "innovatech-cs3-dev"
}

# ---------------------------------------------------------------- database
# One row per employee. Deletion protection on, so a wrong destroy cannot wipe it.
resource "aws_dynamodb_table" "employees" {
  name                        = "cs3-employees"
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "employee_id"
  deletion_protection_enabled = true

  attribute {
    name = "employee_id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }
}

# ---------------------------------------------------------------- identity
# Cognito: the accounts of the employees (with MFA)
resource "aws_cognito_user_pool" "workforce" {
  name                     = "innovatech-workforce"
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]
  mfa_configuration        = "ON"
  deletion_protection      = "ACTIVE"

  software_token_mfa_configuration {
    enabled = true
  }

  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = true
    temporary_password_validity_days = 3
  }

  admin_create_user_config {
    allow_admin_create_user_only = true # only the portal makes accounts

    invite_message_template {
      email_subject = "Welcome to Innovatech"
      email_message = "Your user name is {username} and your temporary password is {####}. Use it for the HR portal and for your workplace."
      sms_message   = "Your user name is {username} and your temporary password is {####}."
    }
  }
}

resource "aws_cognito_user_group" "groups" {
  for_each     = toset(["hr", "it-admin", "employee"])
  name         = each.key
  user_pool_id = aws_cognito_user_pool.workforce.id
}

resource "aws_cognito_user_pool_domain" "login" {
  domain       = "innovatech-cs3-${data.aws_caller_identity.current.account_id}"
  user_pool_id = aws_cognito_user_pool.workforce.id
}

# The first HR account. Cognito e-mails the temporary password.
resource "aws_cognito_user" "admin" {
  user_pool_id             = aws_cognito_user_pool.workforce.id
  username                 = var.admin_email
  desired_delivery_mediums = ["EMAIL"]

  attributes = {
    email          = var.admin_email
    email_verified = true
  }
}

resource "aws_cognito_user_in_group" "admin" {
  user_pool_id = aws_cognito_user_pool.workforce.id
  group_name   = aws_cognito_user_group.groups["hr"].name
  username     = aws_cognito_user.admin.username
}

# ---------------------------------------------------------------- image registry
resource "aws_ecr_repository" "portal" {
  for_each     = toset(["api", "frontend"])
  name         = "innovatech-cs3-portal-${each.key}"
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

# ---------------------------------------------------------------- cost guard
resource "aws_budgets_budget" "monthly" {
  name         = "innovatech-cs3-monthly"
  budget_type  = "COST"
  limit_amount = "50"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.admin_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.admin_email]
  }
}

# ---------------------------------------------------------------- alert e-mail
# The CloudWatch alarms of the compute send their e-mail through this topic.
# It lives in the data layer, so I confirm the subscription only once.
resource "aws_sns_topic" "alerts" {
  name = "${local.name}-alerts"
}

resource "aws_sns_topic_subscription" "alerts_email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.admin_email
}
