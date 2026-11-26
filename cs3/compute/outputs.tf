output "portal_url" {
  value = "https://${aws_lb.portal.dns_name}"
}

output "vpn_tunnel1_address" {
  value = module.vpn.tunnel1_address
}

output "vpn_tunnel2_address" {
  value = module.vpn.tunnel2_address
}

output "k3s_server_id" {
  value = aws_instance.server.id
}

output "dashboard_url" {
  value = "https://${var.aws_region}.console.aws.amazon.com/cloudwatch/home?region=${var.aws_region}#dashboards/dashboard/${aws_cloudwatch_dashboard.cs3.dashboard_name}"
}
