<!--
  Header for the minimal example README. Edit this file, then run `just docs`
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

# Minimal example

**Billed by the hour while it exists**: one load balancer, at $0.02646 an hour in
[Europe (London)](https://aws.amazon.com/elasticloadbalancing/pricing/). Destroy it when you have finished with
it.

The smallest call that sends traffic on: one internal application load balancer with one listener, which
forwards to one target group, and the redirect from port 80 that the module adds. The target group is empty,
as it is before an Auto Scaling group or an Amazon ECS service fills it, so a request gets a 503.

The security group takes 443 and 80 from the range of the VPC, and lets 8080 out to it. The certificate is
self-signed, so the example needs no domain, and nothing outside the VPC can reach it. The environment comes
from the Terraform workspace (`terraform.workspace`), not a variable. Run it with `just e2e minimal`, which
applies the stack then always destroys it.

The plan warns that the load balancer has no access logs and no deletion protection, that the VPC has no
flow log, and that AWS does not renew an imported certificate. A test stack can do without all four.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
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
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short AWS region code used in resource names (for example euw2). | `string` | `"euw2"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to AWS region names. | `map(string)` | <pre>{<br/>  "eun1": "eu-north-1",<br/>  "euw1": "eu-west-1",<br/>  "euw2": "eu-west-2",<br/>  "use1": "us-east-1"<br/>}</pre> | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_arn_suffixes"></a> [arn\_suffixes](#output\_arn\_suffixes) | Map of load balancer name to the end of its ARN, which has no account id in it. |
| <a name="output_dns_names"></a> [dns\_names](#output\_dns\_names) | Map of load balancer name to DNS name. |
| <a name="output_target_group_names"></a> [target\_group\_names](#output\_target\_group\_names) | Map of target group name to the name AWS has for it. |
| <a name="output_urls"></a> [urls](#output\_urls) | Map of `<load balancer>/<listener>` to where it answers, from inside the VPC. |
<!-- END_TF_DOCS -->
