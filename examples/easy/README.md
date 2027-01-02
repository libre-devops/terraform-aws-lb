<!--
  Header for the easy example README. Edit this file, then run `just docs`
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

# Easy example

**Billed by the hour while it exists**: one load balancer, at $0.02646 an hour in
[Europe (London)](https://aws.amazon.com/elasticloadbalancing/pricing/). Destroy it when you have finished with
it.

Tags, a VPC, a security group and one call with one listener, which answers HTTPS with a fixed response. The
module makes the load balancer internal, takes TLS 1.2 and 1.3 only and adds the redirect from port 80.

| What | Value |
|------|-------|
| VPC | One, with two private subnets and no way out. |
| Security group | 443 and 80 in, from the range of the VPC. Nothing out. |
| Certificate | Self-signed, so that the example needs no domain and nothing public. With a domain, `certificate_arn` comes from [`libre-devops/acm-certificate/aws`](https://github.com/libre-devops/terraform-aws-acm-certificate). |

The output `urls` has the address, which answers inside the VPC only. From a machine in it:

```sh
curl --insecure "<the address>"
```

```text
Hello from the load balancer
```

`--insecure` is for the self-signed certificate. The environment comes from the Terraform workspace
(`terraform.workspace`), not a variable. Run it with `just e2e easy`, which applies the stack then always
destroys it.

The plan warns that the load balancer has no access logs and no deletion protection, that the VPC has no
flow log, and that AWS does not renew an imported certificate. A test stack can do without all four.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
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
| <a name="output_dns_names"></a> [dns\_names](#output\_dns\_names) | Map of load balancer name to DNS name. |
| <a name="output_urls"></a> [urls](#output\_urls) | Map of `<load balancer>/<listener>` to where it answers, from inside the VPC. |
<!-- END_TF_DOCS -->
