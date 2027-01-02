# A caller of the module whose references are not known until apply: the VPC, its subnets, the
# security group, the certificates, the target, the user pool and the log buckets are made in the same run.
# The aws provider is declared here so that the mocked one is passed down.
terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.61.0, < 7.0.0"
    }
  }
}

resource "aws_vpc" "this" {
  cidr_block = "10.0.0.0/16"
}

resource "aws_subnet" "this" {
  for_each = { a = "10.0.0.0/24", b = "10.0.1.0/24" }

  vpc_id            = aws_vpc.this.id
  cidr_block        = each.value
  availability_zone = "eu-west-2${each.key}"
}

resource "aws_security_group" "this" {
  name        = "secgrp-ldo-euw2-tst-001"
  description = "A group made outside the module"
  vpc_id      = aws_vpc.this.id
}

resource "aws_acm_certificate" "this" {
  for_each = toset(["app.example.com", "www.example.com"])

  domain_name       = each.key
  validation_method = "DNS"
}

resource "aws_cognito_user_pool" "this" {
  name = "users"
}

resource "aws_cognito_user_pool_client" "this" {
  name         = "app"
  user_pool_id = aws_cognito_user_pool.this.id
}

resource "aws_network_interface" "this" {
  subnet_id = aws_subnet.this["a"].id
}

# The names of two log buckets, made up at apply so that neither is known at plan. The statements need
# the names and nothing else of a bucket, so no bucket is made here.
resource "terraform_data" "logs" {
  for_each = toset(["access", "connection"])
}

resource "aws_lb_target_group" "elsewhere" {
  name     = "elsewhere"
  protocol = "HTTP"
  port     = 80
  vpc_id   = aws_vpc.this.id
}

module "lb" {
  source = "../../"

  target_groups = {
    "tg-ldo-euw2-tst-001" = {
      target_type = "ip"
      port        = 8080
      vpc_id      = aws_vpc.this.id
      targets     = { first = { target_id = aws_network_interface.this.private_ip } }
    }
  }

  load_balancers = {
    "alb-ldo-euw2-tst-001" = {
      subnets         = [for subnet in aws_subnet.this : subnet.id]
      security_groups = [aws_security_group.this.id]

      enable_deletion_protection = true
      access_logs                = { bucket = terraform_data.logs["access"].id }
      connection_logs            = { bucket = terraform_data.logs["connection"].id }

      listeners = {
        https = {
          certificate_arn             = aws_acm_certificate.this["app.example.com"].arn
          additional_certificate_arns = { www = aws_acm_certificate.this["www.example.com"].arn }

          authenticate_cognito = {
            user_pool_arn       = aws_cognito_user_pool.this.arn
            user_pool_client_id = aws_cognito_user_pool_client.this.id
            user_pool_domain    = "users"
          }
          forward = { target_group = "tg-ldo-euw2-tst-001" }

          rules = {
            old = {
              priority   = 10
              conditions = [{ path_pattern = { values = ["/old/*"] } }]
              forward    = { target_group_arn = aws_lb_target_group.elsewhere.arn }
            }
          }
        }
      }
    }
  }
}

output "listener_arns" {
  description = "The module's listener_arns output."
  value       = module.lb.listener_arns
}

output "listener_rule_arns" {
  description = "The module's listener_rule_arns output."
  value       = module.lb.listener_rule_arns
}

output "log_bucket_policy_statements" {
  description = "The module's log_bucket_policy_statements output."
  value       = module.lb.log_bucket_policy_statements
}

output "log_buckets" {
  description = "Names of the two log buckets."
  value       = [for name in terraform_data.logs : name.id]
}

output "target_groups" {
  description = "The module's target_groups output."
  value       = module.lb.target_groups
}

output "vpc_id" {
  description = "Id of the VPC."
  value       = aws_vpc.this.id
}
