# Health monitoring of CS3: CloudWatch alarms that e-mail me, and one dashboard
# with the portal, the k3s machines, the VPN to NetLab and the data layer.
# The costs are watched by the budget in cs3/persistent.

locals {
  # The e-mail topic from the data layer. try() keeps the plan working if the
  # data layer does not have the topic yet; then the alarms have no e-mail.
  alert_topics = compact([try(data.terraform_remote_state.persistent.outputs.alerts_topic_arn, "")])

  k3s_machines = {
    server = aws_instance.server.id
    node   = aws_instance.node.id
  }
}

# ---------------------------------------------------------------- alarms
# A k3s machine fails its EC2 status check (hardware or operating system)
resource "aws_cloudwatch_metric_alarm" "k3s_status" {
  for_each            = local.k3s_machines
  alarm_name          = "${local.name}-k3s-${each.key}-status-check"
  alarm_description   = "The k3s ${each.key} fails its EC2 status check"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  dimensions          = { InstanceId = each.value }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  alarm_actions       = local.alert_topics
}

# A k3s machine is busy for 15 minutes
resource "aws_cloudwatch_metric_alarm" "k3s_cpu" {
  for_each            = local.k3s_machines
  alarm_name          = "${local.name}-k3s-${each.key}-high-cpu"
  alarm_description   = "The k3s ${each.key} uses more than 80% CPU for 15 minutes"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  dimensions          = { InstanceId = each.value }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  alarm_actions       = local.alert_topics
}

# The load balancer sees a k3s machine as unhealthy for 15 minutes
resource "aws_cloudwatch_metric_alarm" "unhealthy_targets" {
  alarm_name        = "${local.name}-portal-unhealthy-targets"
  alarm_description = "The load balancer cannot reach Traefik on a k3s machine"
  namespace         = "AWS/ApplicationELB"
  metric_name       = "UnHealthyHostCount"
  dimensions = {
    LoadBalancer = aws_lb.portal.arn_suffix
    TargetGroup  = aws_lb_target_group.traefik.arn_suffix
  }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 3
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  alarm_actions       = local.alert_topics
}

# The portal answers with more than 5 server errors (5xx) in 5 minutes
resource "aws_cloudwatch_metric_alarm" "portal_5xx" {
  alarm_name          = "${local.name}-portal-5xx"
  alarm_description   = "The portal returns server errors (5xx)"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  dimensions          = { LoadBalancer = aws_lb.portal.arn_suffix }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alert_topics
}

# Both VPN tunnels to NetLab are down for 10 minutes: no logs reach Loki.
# TunnelState is 1 when both tunnels are up, 0.5 with one, 0 with none.
resource "aws_cloudwatch_metric_alarm" "vpn_down" {
  alarm_name          = "${local.name}-vpn-down"
  alarm_description   = "Both VPN tunnels to NetLab are down"
  namespace           = "AWS/VPN"
  metric_name         = "TunnelState"
  dimensions          = { VpnId = module.vpn.vpn_connection_id }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 0.5
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = local.alert_topics
}

# ---------------------------------------------------------------- dashboard
resource "aws_cloudwatch_dashboard" "cs3" {
  dashboard_name = "${local.name}-health"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "text", x = 0, y = 0, width = 24, height = 2
        properties = {
          markdown = "# Innovatech CS3 – health of the HR platform\nPortal (load balancer), k3s machines, VPN to NetLab and the employee table. The alarms e-mail me; the costs are in AWS Budgets."
        }
      },
      {
        type = "alarm", x = 0, y = 2, width = 24, height = 3
        properties = {
          title = "Alarms"
          alarms = concat(
            [for a in aws_cloudwatch_metric_alarm.k3s_status : a.arn],
            [for a in aws_cloudwatch_metric_alarm.k3s_cpu : a.arn],
            [
              aws_cloudwatch_metric_alarm.unhealthy_targets.arn,
              aws_cloudwatch_metric_alarm.portal_5xx.arn,
              aws_cloudwatch_metric_alarm.vpn_down.arn,
            ]
          )
        }
      },
      {
        type = "metric", x = 0, y = 5, width = 12, height = 6
        properties = {
          title  = "Portal: requests and server errors"
          region = var.aws_region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", aws_lb.portal.arn_suffix],
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", aws_lb.portal.arn_suffix],
            ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", aws_lb.portal.arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 5, width = 12, height = 6
        properties = {
          title  = "Portal: healthy and unhealthy k3s machines"
          region = var.aws_region
          stat   = "Maximum"
          period = 60
          metrics = [
            ["AWS/ApplicationELB", "HealthyHostCount", "TargetGroup", aws_lb_target_group.traefik.arn_suffix, "LoadBalancer", aws_lb.portal.arn_suffix],
            ["AWS/ApplicationELB", "UnHealthyHostCount", "TargetGroup", aws_lb_target_group.traefik.arn_suffix, "LoadBalancer", aws_lb.portal.arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 11, width = 12, height = 6
        properties = {
          title  = "k3s machines: CPU (%)"
          region = var.aws_region
          stat   = "Average"
          period = 300
          metrics = [
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.server.id, { label = "k3s-server" }],
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.node.id, { label = "k3s-node" }],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 11, width = 12, height = 6
        properties = {
          title  = "Portal: response time (seconds)"
          region = var.aws_region
          stat   = "Average"
          period = 300
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", aws_lb.portal.arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 17, width = 12, height = 6
        properties = {
          title  = "VPN to NetLab: tunnel state (1 = both up)"
          region = var.aws_region
          stat   = "Maximum"
          period = 300
          metrics = [
            ["AWS/VPN", "TunnelState", "VpnId", module.vpn.vpn_connection_id],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 17, width = 12, height = 6
        properties = {
          title  = "Employee table: reads and writes"
          region = var.aws_region
          stat   = "Sum"
          period = 300
          metrics = [
            ["AWS/DynamoDB", "ConsumedReadCapacityUnits", "TableName", data.terraform_remote_state.persistent.outputs.table_name],
            ["AWS/DynamoDB", "ConsumedWriteCapacityUnits", "TableName", data.terraform_remote_state.persistent.outputs.table_name],
          ]
        }
      },
    ]
  })
}
