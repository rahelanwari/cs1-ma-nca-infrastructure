# The load balancer of the portal. It does the Cognito login (with the user pool
# from the data layer) and then forwards to Traefik in the k3s cluster.

# The app client for the login. It needs the load balancer address, so it lives
# here, but it points at the user pool from the data layer.
resource "aws_cognito_user_pool_client" "alb" {
  name                                 = "${local.name}-alb"
  user_pool_id                         = data.terraform_remote_state.persistent.outputs.user_pool_id
  generate_secret                      = true
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email"]
  supported_identity_providers         = ["COGNITO"]
  callback_urls                        = ["https://${aws_lb.portal.dns_name}/oauth2/idpresponse"]
}

# A self-signed certificate (there is no domain name in the sandbox)
resource "tls_private_key" "alb" {
  algorithm = "RSA"
}

# The load balancer only accepts a certificate with a full domain name, so the
# certificate carries the DNS name of the load balancer itself.
resource "tls_self_signed_cert" "alb" {
  private_key_pem       = tls_private_key.alb.private_key_pem
  validity_period_hours = 8760
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]
  dns_names             = [aws_lb.portal.dns_name]

  subject {
    common_name = "portal.innovatech-cs3.internal"
  }
}

resource "aws_acm_certificate" "alb" {
  private_key      = tls_private_key.alb.private_key_pem
  certificate_body = tls_self_signed_cert.alb.cert_pem
}

resource "aws_lb" "portal" {
  name                       = "${local.name}-alb"
  load_balancer_type         = "application"
  security_groups            = [module.network.alb_security_group_id]
  subnets                    = module.network.public_subnet_ids
  drop_invalid_header_fields = true
}

# Traefik (the ingress of k3s) on port 80 of both instances
resource "aws_lb_target_group" "traefik" {
  name     = "${local.name}-traefik"
  port     = 80
  protocol = "HTTP"
  vpc_id   = module.network.vpc_id

  health_check {
    path = "/"
  }
}

resource "aws_lb_target_group_attachment" "k3s" {
  for_each         = { server = aws_instance.server.id, node = aws_instance.node.id }
  target_group_arn = aws_lb_target_group.traefik.arn
  target_id        = each.value
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.portal.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

# HTTPS: first the Cognito login, then to Traefik
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.portal.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate.alb.arn

  default_action {
    type  = "authenticate-cognito"
    order = 1

    authenticate_cognito {
      user_pool_arn       = data.terraform_remote_state.persistent.outputs.user_pool_arn
      user_pool_client_id = aws_cognito_user_pool_client.alb.id
      user_pool_domain    = data.terraform_remote_state.persistent.outputs.user_pool_domain
    }
  }

  default_action {
    type             = "forward"
    order            = 2
    target_group_arn = aws_lb_target_group.traefik.arn
  }
}

# Only the health check works without a login (for the smoke test)
resource "aws_lb_listener_rule" "health" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.traefik.arn
  }

  condition {
    path_pattern {
      values = ["/api/health"]
    }
  }
}
