locals {
  region = lookup(var.regions, var.loc, "eu-west-2")

  # The name of a load balancer or a target group is up to 32 characters.
  vpc_name         = "vpc-${var.short}-${var.loc}-${terraform.workspace}-001"
  certificate_name = "acm-${var.short}-${var.loc}-${terraform.workspace}-001"

  alb_name       = "alb-${var.short}-${var.loc}-${terraform.workspace}-001"
  alb_group_name = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-alb"
  nlb_name       = "nlb-${var.short}-${var.loc}-${terraform.workspace}-001"
  nlb_group_name = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-nlb"

  app_name      = "tg-${var.short}-${var.loc}-${terraform.workspace}-app-001"
  api_name      = "tg-${var.short}-${var.loc}-${terraform.workspace}-api-001"
  database_name = "tg-${var.short}-${var.loc}-${terraform.workspace}-db-001"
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

  dns_names             = ["app.example.com", "www.example.com"]
  validity_period_hours = 720
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]
}

module "acm" {
  source  = "libre-devops/acm-certificate/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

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

  region = local.region
  tags   = module.tags.tags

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

# Each load balancer takes traffic from the VPC and sends it to the ports of its targets.
module "security_group" {
  source  = "libre-devops/security-group/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  security_groups = {
    (local.alb_group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Application load balancer"

      ingress = {
        https = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 443, description = "HTTPS from the VPC" }
        http  = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 80, description = "HTTP from the VPC, for the redirect" }
      }

      egress = {
        targets = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], from_port = 8080, to_port = 8081, description = "HTTP to the application and the API" }
      }
    }

    (local.nlb_group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Network load balancer"

      ingress = {
        database = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 5432, description = "PostgreSQL from the VPC" }
      }

      egress = {
        database = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 5432, description = "PostgreSQL to the database" }
      }
    }
  }
}

# Complete call: an application load balancer that routes by path and by host name, and a network load
# balancer that passes TCP through to a database.
module "lb" {
  source = "../../"

  region = local.region
  tags   = module.tags.tags

  # No targets here: an Auto Scaling group or an Amazon ECS service registers its own.
  target_groups = {
    (local.app_name) = {
      target_type = "ip"
      port        = 8080
      vpc_id      = module.vpc.ids[local.vpc_name]
    }

    (local.api_name) = {
      target_type          = "ip"
      port                 = 8081
      vpc_id               = module.vpc.ids[local.vpc_name]
      deregistration_delay = 60

      health_check = {
        path                = "/health"
        matcher             = "200-299"
        interval            = 15
        timeout             = 5
        healthy_threshold   = 2
        unhealthy_threshold = 3
      }
    }

    (local.database_name) = {
      target_type = "ip"
      protocol    = "TCP"
      port        = 5432
      vpc_id      = module.vpc.ids[local.vpc_name]
    }
  }

  load_balancers = {
    (local.alb_name) = {
      # internal = false makes it public. It then needs public subnets, and a security group that
      # takes 80 and 443 from the internet.
      internal        = true
      subnets         = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
      security_groups = [module.security_group.ids[local.alb_group_name]]

      listeners = {
        https = {
          certificate_arn  = module.acm.arns[local.certificate_name]
          response_headers = { "Strict-Transport-Security" = "max-age=31536000" }

          # Where a request goes that no rule matches.
          forward = { target_group = local.app_name }

          rules = {
            status = {
              priority       = 10
              conditions     = [{ path_pattern = { values = ["/status"] } }]
              fixed_response = { status_code = "200", message_body = "OK" }
            }
            old-host = {
              priority   = 20
              conditions = [{ host_header = { values = ["www.example.com"] } }]
              redirect   = { host = "app.example.com" }
            }
            api = {
              priority   = 30
              conditions = [{ path_pattern = { values = ["/api/*"] } }]
              forward    = { target_group = local.api_name }
            }
          }
        }
      }
    }

    (local.nlb_name) = {
      load_balancer_type = "network"
      subnets            = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
      security_groups    = [module.security_group.ids[local.nlb_group_name]]

      listeners = {
        database = {
          port     = 5432
          protocol = "TCP"
          forward  = { target_group = local.database_name }
        }
      }
    }
  }
}
