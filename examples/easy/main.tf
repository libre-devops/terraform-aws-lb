locals {
  region = lookup(var.regions, var.loc, "eu-west-2")

  lb_name          = "alb-${var.short}-${var.loc}-${terraform.workspace}-easy-001"
  vpc_name         = "vpc-${var.short}-${var.loc}-${terraform.workspace}-lb-easy"
  group_name       = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-lb-easy"
  certificate_name = "acm-${var.short}-${var.loc}-${terraform.workspace}-easy-001"
}

# The zones of the region that every account has: Local Zones, which are opted in to, are left out.
data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

module "tags" {
  source  = "libre-devops/tags/aws"
  version = "~> 6.0"

  environment = "prd"
  cost_centre = "1888/67"
  owner       = "platform@example.com"

  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo

  additional_tags = {
    Application = "terraform-aws-lb"
    ManagedBy   = "Terraform"
  }
}

# Two private subnets with no way out: no internet gateway and no NAT gateway.
module "vpc" {
  source  = "libre-devops/vpc/aws"
  version = "~> 6.0"

  tags = module.tags.tags

  vpcs = {
    (local.vpc_name) = {
      cidr_block = var.cidr_block

      subnets = {
        "private-a" = { cidr_block = cidrsubnet(var.cidr_block, 8, 0), availability_zone = data.aws_availability_zones.available.names[0] }
        "private-b" = { cidr_block = cidrsubnet(var.cidr_block, 8, 1), availability_zone = data.aws_availability_zones.available.names[1] }
      }
    }
  }
}

# HTTPS from the VPC, and port 80 for the redirect to it. Nothing is let out, because the load balancer
# has nothing to send to.
module "security_group" {
  source  = "libre-devops/security-group/aws"
  version = "~> 6.0"

  tags = module.tags.tags

  security_groups = {
    (local.group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Load balancer"

      ingress = {
        https = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 443, description = "HTTPS from the VPC" }
        http  = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 80, description = "HTTP from the VPC, for the redirect" }
      }
    }
  }
}

# The easy call: one listener that answers by itself. The module makes the load balancer internal, takes
# TLS 1.2 and 1.3 only, and adds the redirect from port 80. The environment comes from the Terraform
# workspace (terraform.workspace), not a variable.
module "lb" {
  source = "../../"

  tags = module.tags.tags

  load_balancers = {
    (local.lb_name) = {
      subnets         = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
      security_groups = [module.security_group.ids[local.group_name]]

      listeners = {
        https = {
          certificate_arn = module.acm.arns[local.certificate_name]
          fixed_response  = { status_code = "200", message_body = "Hello from the load balancer" }
        }
      }
    }
  }
}

# --- Only because this example has no domain ------------------------------------------------------------

# A self-signed certificate. Its key is in this state, because tls_private_key keeps it there. With a
# domain, all of this is one call of libre-devops/acm-certificate/aws, which asks for a certificate.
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

  tags = module.tags.tags

  certificates = {
    (local.certificate_name) = { certificate_body = tls_self_signed_cert.this.cert_pem }
  }

  private_keys = {
    (local.certificate_name) = tls_private_key.this.private_key_pem
  }
}
