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

**Billed by the hour while it exists**: three load balancers, at $0.02646 an hour each in
[Europe (London)](https://aws.amazon.com/elasticloadbalancing/pricing/). Destroy it when you have finished with
it.

Three internal load balancers in the two private subnets of one VPC that has no way out:

| Load balancer | What it does |
|---------------|--------------|
| `alb-...-001`, application | Answers HTTPS and sends what it gets to a Lambda function. One rule answers `/status` itself, one sends an old host name to the new one, and one sends `/api/*` to a second target group with a health check of its own. |
| `nlb-...-001`, network | Passes TCP on port 443 to the first one. It is a second call of the module, because its target is an output of the first. |
| `nlb-...-cache-001`, network | Takes TLS off on port 6379 in front of a cache. |

The target groups of the API and the cache are empty, as they are before an Auto Scaling group or an Amazon ECS
service fills them. So `/api/*` answers with a 503, and nothing answers on port 6379.

**Logs** go to one bucket: the access and the connection logs of the application load balancer, and the access
logs of the one that takes TLS off. The bucket's policy is an output of the module. The network load balancer
on port 443 has none, because [AWS logs TLS listeners only](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/enable-access-logs.html),
and its requests are in the logs of the application one.

**To ask from inside the VPC** there is a second function, which may reach the two load balancers on port 443, and
the first on port 80, and nothing else. It is called through the Lambda API, so this works from anywhere that
you are signed in to the account:

```sh
aws lambda invoke --function-name "$(terraform output -raw ask_function_name)" \
  --cli-binary-format raw-in-base64-out \
  --payload '{"url": "<the https address in the output urls>", "host": "app.example.com", "path": "/status"}' \
  /dev/stdout
```

**The destroy can take 20 minutes or more.** A function in a VPC
[keeps its network interfaces for up to 20 minutes](https://docs.aws.amazon.com/lambda/latest/dg/configuration-vpc.html)
after it is deleted, and its security group and the subnets wait for them. The load balancers go first, so they
are not billed for that time.

The certificate is self-signed, so the example needs no domain. The environment comes from the Terraform
workspace (`terraform.workspace`), not a variable. Run it with `just e2e complete`, which applies the stack
then always destroys it.

The plan warns about deletion protection, about the log bucket, which a destroy empties, about the VPC, which
has no flow log, and about the imported certificate, which AWS does not renew. A test stack can do without them.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
data "aws_caller_identity" "current" {}

locals {
  region = lookup(var.regions, var.loc, "eu-west-2")

  # The name of a load balancer or a target group is up to 32 characters.
  alb_name   = "alb-${var.short}-${var.loc}-${terraform.workspace}-001"
  nlb_name   = "nlb-${var.short}-${var.loc}-${terraform.workspace}-001"
  cache_name = "nlb-${var.short}-${var.loc}-${terraform.workspace}-cache-001"

  app_target_group   = "tg-${var.short}-${var.loc}-${terraform.workspace}-app-001"
  api_target_group   = "tg-${var.short}-${var.loc}-${terraform.workspace}-api-001"
  alb_target_group   = "tg-${var.short}-${var.loc}-${terraform.workspace}-alb-001"
  cache_target_group = "tg-${var.short}-${var.loc}-${terraform.workspace}-cache-001"

  # AWS refuses a security group whose name begins sg-, so these begin secgrp-.
  alb_group   = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-lb-alb"
  nlb_group   = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-lb-nlb"
  cache_group = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-lb-cache"
  ask_group   = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-lb-ask"

  app_function = "lambda-${var.short}-${var.loc}-${terraform.workspace}-lb-app"
  ask_function = "lambda-${var.short}-${var.loc}-${terraform.workspace}-lb-ask"
  app_logs     = "/${var.short}/${terraform.workspace}/lambda/lb-app"
  ask_logs     = "/${var.short}/${terraform.workspace}/lambda/lb-ask"

  vpc_name         = "vpc-${var.short}-${var.loc}-${terraform.workspace}-lb"
  certificate_name = "acm-${var.short}-${var.loc}-${terraform.workspace}-001"

  # A bucket's name is shared by every AWS account, so the name ends in six characters worked out from
  # this account's id.
  log_bucket = "s3-${var.short}-${var.loc}-${terraform.workspace}-lb-logs-${substr(sha256(data.aws_caller_identity.current.account_id), 0, 6)}"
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

# Who may reach whom. The function that asks may reach both load balancers and nothing else, and the
# application load balancer takes traffic from that function and from the network one in front of it. A load
# balancer invokes a Lambda target through the Lambda service, so that needs no rule.
module "security_group" {
  source  = "libre-devops/security-group/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  security_groups = {
    (local.alb_group) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Application load balancer"

      ingress = {
        https-from-ask = { security_group = local.ask_group, port = 443, description = "HTTPS from the function that asks" }
        http-from-ask  = { security_group = local.ask_group, port = 80, description = "HTTP from the function that asks, for the redirect" }
        https-from-nlb = { security_group = local.nlb_group, port = 443, description = "HTTPS from the network load balancer" }
      }

      egress = {
        api = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 8081, description = "HTTP to the API" }
      }
    }

    (local.nlb_group) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Network load balancer in front of the application one"

      ingress = {
        https-from-ask = { security_group = local.ask_group, port = 443, description = "HTTPS from the function that asks" }
      }

      egress = {
        alb = { security_group = local.alb_group, port = 443, description = "HTTPS to the application load balancer" }
      }
    }

    (local.cache_group) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Network load balancer in front of a cache"

      ingress = {
        cache = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 6379, description = "Redis protocol over TLS from the VPC" }
      }

      egress = {
        cache = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 6379, description = "Redis protocol to the cache" }
      }
    }

    (local.ask_group) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "The function that asks the load balancers"

      egress = {
        alb-https = { security_group = local.alb_group, port = 443, description = "HTTPS to the application load balancer" }
        alb-http  = { security_group = local.alb_group, port = 80, description = "HTTP to the application load balancer, for the redirect" }
        nlb-https = { security_group = local.nlb_group, port = 443, description = "HTTPS to the network load balancer" }
      }
    }
  }
}

# The bucket for the logs, with the statements that let these load balancers write to it. It is encrypted
# with Amazon S3 managed keys, which is the module's default and all that an application load balancer
# writes to.
module "s3" {
  source  = "libre-devops/s3-bucket/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  buckets = {
    (local.log_bucket) = {
      # Only so that the example can be destroyed with logs in the bucket.
      force_destroy = true

      policy_statements = module.lb.log_bucket_policy_statements[local.log_bucket]
    }
  }
}

# --- The functions ------------------------------------------------------------------------------------

module "logs" {
  source  = "libre-devops/cloudwatch-log-group/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  log_groups = {
    (local.app_logs) = { retention_in_days = 7 }
    (local.ask_logs) = { retention_in_days = 7 }
  }
}

# One function is the target of the load balancer. The other is in the VPC, and is how the self-test asks
# the load balancers: no address here can be reached from anywhere else.
module "lambda_function" {
  source  = "libre-devops/lambda-function/aws"
  version = "~> 6.1"

  region = local.region
  tags   = module.tags.tags

  functions = {
    (local.app_function) = {
      description    = "The target of ${local.alb_name}."
      source_file    = "${path.module}/src/app.py"
      runtime        = "python3.14"
      handler        = "app.handler"
      logging_config = { log_group = module.logs.names[local.app_logs] }
    }

    (local.ask_function) = {
      description    = "Asks the load balancers from inside the VPC."
      source_file    = "${path.module}/src/ask.py"
      runtime        = "python3.14"
      handler        = "ask.handler"
      timeout        = 20
      logging_config = { log_group = module.logs.names[local.ask_logs] }

      # The listeners' certificate is self-signed, so the function has to be told to trust it.
      environment = { variables = { CERTIFICATE = tls_self_signed_cert.this.cert_pem } }

      vpc_config = {
        subnet_ids         = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
        security_group_ids = [module.security_group.ids[local.ask_group]]
      }
    }
  }
}

# --- The load balancers -------------------------------------------------------------------------------

# Complete call: an application load balancer that routes by path and by host name, with a Lambda function
# as its target, and a network load balancer that takes TLS off in front of a cache. Both log to the
# bucket.
module "lb" {
  source = "../../"

  region = local.region
  tags   = module.tags.tags

  target_groups = {
    # The function, and the permission that lets this target group invoke it.
    (local.app_target_group) = {
      target_type       = "lambda"
      lambda_permission = true
      targets           = { app = { target_id = module.lambda_function.arns[local.app_function] } }
    }

    # No targets in these two: an Auto Scaling group or an Amazon ECS service registers its own.
    (local.api_target_group) = {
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

    (local.cache_target_group) = {
      target_type = "ip"
      protocol    = "TCP"
      port        = 6379
      vpc_id      = module.vpc.ids[local.vpc_name]
    }
  }

  load_balancers = {
    (local.alb_name) = {
      subnets         = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
      security_groups = [module.security_group.ids[local.alb_group]]

      # The bucket's name and not an output of its module: the bucket needs this module first.
      access_logs     = { bucket = local.log_bucket, prefix = "access" }
      connection_logs = { bucket = local.log_bucket, prefix = "connection" }

      listeners = {
        https = {
          certificate_arn  = module.acm.arns[local.certificate_name]
          response_headers = { "Strict-Transport-Security" = "max-age=31536000" }

          # Where a request goes that no rule matches.
          forward = { target_group = local.app_target_group }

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
              forward    = { target_group = local.api_target_group }
            }
          }
        }
      }
    }

    (local.cache_name) = {
      load_balancer_type = "network"
      subnets            = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
      security_groups    = [module.security_group.ids[local.cache_group]]
      access_logs        = { bucket = local.log_bucket, prefix = "cache" }

      listeners = {
        redis = {
          port            = 6379
          certificate_arn = module.acm.arns[local.certificate_name]
          forward         = { target_group = local.cache_target_group }
        }
      }
    }
  }

  # AWS refuses a log bucket whose policy does not let it write yet.
  wait_for = module.s3.policies
}

# A network load balancer in front of the application one. It is a second call, because its target is an
# output of the first. It passes TCP on as it comes, which AWS does not log: the application load balancer
# has the requests in its own logs.
module "nlb" {
  source = "../../"

  region = local.region
  tags   = module.tags.tags

  target_groups = {
    (local.alb_target_group) = {
      target_type  = "alb"
      protocol     = "TCP"
      port         = 443
      vpc_id       = module.vpc.ids[local.vpc_name]
      health_check = { protocol = "HTTPS", path = "/status" }

      # This output waits for the listener, which has to be there before the target is registered.
      targets = { alb = { target_id = module.lb.listeners["${local.alb_name}/https"].load_balancer_arn } }
    }
  }

  load_balancers = {
    (local.nlb_name) = {
      load_balancer_type = "network"
      subnets            = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
      security_groups    = [module.security_group.ids[local.nlb_group]]

      listeners = {
        https = {
          protocol = "TCP"
          forward  = { target_group = local.alb_target_group }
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
| <a name="module_lambda_function"></a> [lambda\_function](#module\_lambda\_function) | libre-devops/lambda-function/aws | ~> 6.1 |
| <a name="module_lb"></a> [lb](#module\_lb) | ../../ | n/a |
| <a name="module_logs"></a> [logs](#module\_logs) | libre-devops/cloudwatch-log-group/aws | ~> 6.0 |
| <a name="module_nlb"></a> [nlb](#module\_nlb) | ../../ | n/a |
| <a name="module_s3"></a> [s3](#module\_s3) | libre-devops/s3-bucket/aws | ~> 6.0 |
| <a name="module_security_group"></a> [security\_group](#module\_security\_group) | libre-devops/security-group/aws | ~> 6.0 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/aws | ~> 6.0 |
| <a name="module_vpc"></a> [vpc](#module\_vpc) | libre-devops/vpc/aws | ~> 6.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [tls_private_key.this](https://registry.terraform.io/providers/hashicorp/tls/latest/docs/resources/private_key) | resource |
| [tls_self_signed_cert.this](https://registry.terraform.io/providers/hashicorp/tls/latest/docs/resources/self_signed_cert) | resource |
| [aws_availability_zones.available](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/availability_zones) | data source |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |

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
| <a name="output_ask_function_name"></a> [ask\_function\_name](#output\_ask\_function\_name) | Name of the function that asks the load balancers from inside the VPC. |
| <a name="output_dns_names"></a> [dns\_names](#output\_dns\_names) | Map of load balancer name to DNS name. |
| <a name="output_lambda_target"></a> [lambda\_target](#output\_lambda\_target) | The function that a load balancer invokes, and the ARN of the target group that may. |
| <a name="output_log_bucket"></a> [log\_bucket](#output\_log\_bucket) | Name of the bucket that the logs go to. |
| <a name="output_target_group_names"></a> [target\_group\_names](#output\_target\_group\_names) | Map of target group name to the name AWS has for it. |
| <a name="output_urls"></a> [urls](#output\_urls) | Map of `<load balancer>/<listener>` to where it answers, from inside the VPC. |
| <a name="output_zone_ids"></a> [zone\_ids](#output\_zone\_ids) | Map of load balancer name to the id of the hosted zone that its DNS name is in. |
<!-- END_TF_DOCS -->
