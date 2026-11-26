# The compute stack reads these through terraform_remote_state.

output "account_id" {
  value = data.aws_caller_identity.current.account_id
}

output "table_name" {
  value = aws_dynamodb_table.employees.name
}

output "table_arn" {
  value = aws_dynamodb_table.employees.arn
}

output "user_pool_id" {
  value = aws_cognito_user_pool.workforce.id
}

output "user_pool_arn" {
  value = aws_cognito_user_pool.workforce.arn
}

output "user_pool_domain" {
  value = aws_cognito_user_pool_domain.login.domain
}

output "ecr_registry" {
  value = split("/", aws_ecr_repository.portal["api"].repository_url)[0]
}

output "alerts_topic_arn" {
  value = aws_sns_topic.alerts.arn
}
