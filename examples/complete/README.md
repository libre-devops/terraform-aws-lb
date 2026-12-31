<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

**Billed by the hour while it exists**: two load balancers. Destroy it when you have finished with it.

An application load balancer and a network load balancer in one VPC, both internal:

- The first answers HTTPS and forwards to an application. One rule answers `/status` itself, one sends an old
  host name to the new one, and one sends `/api/*` to a second target group with a health check of its own.
- The second passes TCP on port 5432 to a database.

The three target groups are empty, as they are before an Auto Scaling group or an Amazon ECS service fills
them, so a forward answers with a 503. The certificate is self-signed, so the example needs no domain. The
environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e complete`, which applies the stack then always destroys it.

**To make the first one public**, change one line in `main.tf`: `internal = true` to `internal = false`. It
then needs public subnets as well, and a security group that takes 80 and 443 from the internet.

**Access logs are off**, because the bucket needs a policy that lets AWS write to it. For an application load
balancer that is `s3:PutObject` for `logdelivery.elasticloadbalancing.amazonaws.com` on
`<bucket>/<prefix>/AWSLogs/<account id>/*`, on a bucket encrypted with Amazon S3 managed keys:
[access logs of an Application Load Balancer](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html).
A network load balancer needs
[another policy](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-access-logs.html).

The plan warns about the logs, about deletion protection, about the TCP listener, about the VPC, which has no
flow log, and about the imported certificate, which AWS does not renew. A test stack can do without them.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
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
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.61.0, < 7.0.0 |
| <a name="requirement_tls"></a> [tls](#requirement\_tls) | >= 4.0.0, < 5.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.61.0, < 7.0.0 |
| <a name="provider_tls"></a> [tls](#provider\_tls) | >= 4.0.0, < 5.0.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_acm"></a> [acm](#module\_acm) | libre-devops/acm-certificate/aws | ~> 6.0 |
| <a name="module_lb"></a> [lb](#module\_lb) | ../../ | n/a |
| <a name="module_security_group"></a> [security\_group](#module\_security\_group) | libre-devops/security-group/aws | ~> 6.0 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/aws | ~> 6.0 |
| <a name="module_vpc"></a> [vpc](#module\_vpc) | libre-devops/vpc/aws | ~> 6.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [tls_private_key.this](https://registry.terraform.io/providers/hashicorp/tls/latest/docs/resources/private_key) | resource |
| [tls_self_signed_cert.this](https://registry.terraform.io/providers/hashicorp/tls/latest/docs/resources/self_signed_cert) | resource |
| [aws_availability_zones.available](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/availability_zones) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_cidr_block"></a> [cidr\_block](#input\_cidr\_block) | IPv4 range of the VPC. | `string` | `"10.0.0.0/16"` | no |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Git branch the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_branch. | `string` | `""` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository URL the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_repo. | `string` | `""` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short AWS region code used in resource names (for example euw2). | `string` | `"euw2"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to AWS region names. | `map(string)` | <pre>{<br/>  "eun1": "eu-north-1",<br/>  "euw1": "eu-west-1",<br/>  "euw2": "eu-west-2",<br/>  "use1": "us-east-1"<br/>}</pre> | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_arn_suffixes"></a> [arn\_suffixes](#output\_arn\_suffixes) | Map of load balancer name to the end of its ARN, which has no account id in it. |
| <a name="output_dns_names"></a> [dns\_names](#output\_dns\_names) | Map of load balancer name to DNS name. |
| <a name="output_target_group_names"></a> [target\_group\_names](#output\_target\_group\_names) | Map of target group name to the name AWS has for it. |
| <a name="output_zone_ids"></a> [zone\_ids](#output\_zone\_ids) | Map of load balancer name to the id of the hosted zone that its DNS name is in. |
<!-- END_TF_DOCS -->
