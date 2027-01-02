locals {
  region = lookup(var.regions, var.loc, "eu-west-2")

  app_name         = "tg-${var.short}-${var.loc}-${terraform.workspace}-min-001"
  vpc_name         = "vpc-${var.short}-${var.loc}-${terraform.workspace}-lb-min"
  group_name       = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-lb-min"
  certificate_name = "acm-${var.short}-${var.loc}-${terraform.workspace}-min-001"
}

# The zones of the region that every account has: Local Zones, which are opted in to, are left out.
data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

# A self-signed certificate, only so that the example needs no domain. Its key is in this state,
# because tls_private_key keeps it there: a real certificate is requested from ACM, not made here.
resource "tls_private_key" "this" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "this" {
  private_key_pem = tls_private_key.this.private_key_pem

  subject {
    common_name = "app.example.com"
  }

  dns_names             = ["app.example.com"]
  validity_period_hours = 720
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]
}

module "acm" {
  source  = "libre-devops/acm-certificate/aws"
  version = "~> 6.0"

  certificates = {
    (local.certificate_name) = { certificate_body = tls_self_signed_cert.this.cert_pem }
  }

  private_keys = {
    (local.certificate_name) = tls_private_key.this.private_key_pem
  }
}

module "vpc" {
  source  = "libre-devops/vpc/aws"
  version = "~> 6.0"

  vpcs = {
    (local.vpc_name) = {
      cidr_block = var.cidr_block

      subnets = {
        "private-a" = {
          cidr_block        = cidrsubnet(var.cidr_block, 8, 0)
          availability_zone = data.aws_availability_zones.available.names[0]
        }
        "private-b" = {
          cidr_block        = cidrsubnet(var.cidr_block, 8, 1)
          availability_zone = data.aws_availability_zones.available.names[1]
        }
      }
    }
  }
}

# Port 80 is open so that the redirect to HTTPS can be reached. The one way out is to the application.
module "security_group" {
  source  = "libre-devops/security-group/aws"
  version = "~> 6.0"

  security_groups = {
    (local.group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Load balancer"

      ingress = {
        https = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 443, description = "HTTPS from the VPC" }
        http  = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 80, description = "HTTP from the VPC, for the redirect" }
      }

      egress = {
        application = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 8080, description = "HTTP to the application" }
      }
    }
  }
}

# Minimal call: an internal load balancer that sends what it gets to an application. The module adds the
# listener on port 80 that redirects to HTTPS. The environment comes from the Terraform workspace
# (terraform.workspace), not a variable.
module "lb" {
  source = "../../"

  # No targets here: an Auto Scaling group or an Amazon ECS service registers its own.
  target_groups = {
    (local.app_name) = {
      target_type = "ip"
      port        = 8080
      vpc_id      = module.vpc.ids[local.vpc_name]
    }
  }

  load_balancers = {
    "alb-${var.short}-${var.loc}-${terraform.workspace}-min-001" = {
      subnets         = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
      security_groups = [module.security_group.ids[local.group_name]]

      listeners = {
        https = {
          certificate_arn = module.acm.arns[local.certificate_name]
          forward         = { target_group = local.app_name }
        }
      }
    }
  }
}
