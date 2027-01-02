<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform AWS Load Balancer

Application, network and gateway load balancers keyed by name, with their listeners, rules, target groups
and targets: internal, on TLS 1.2 and 1.3, and plain HTTP only as a redirect, unless you say otherwise.

[![CI](https://github.com/libre-devops/terraform-aws-lb/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-aws-lb/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-aws-lb?sort=semver&label=release)](https://github.com/libre-devops/terraform-aws-lb/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-aws-lb)](./LICENSE)

---

## Overview

A load balancer is one address in front of many targets. `load_balancers` is a map keyed by name, each
with a map of `listeners`, and each listener can have a map of `rules`. `target_groups` is a second map:
what the traffic goes to, and how its health is checked. A listener or a rule names a group by its key.

| Setting | Default | Why |
|---------|---------|-----|
| `internal` | true | Private addresses only. AWS makes a load balancer public unless told otherwise. |
| `load_balancer_type` | `application` | HTTP and HTTPS. `network` is for TCP, TLS and UDP, `gateway` for firewall appliances. |
| `port` and `protocol` of a listener | 443, `HTTPS` | `TLS` on a network load balancer. Both need a `certificate_arn`. |
| `ssl_policy` | `ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09` | [TLS 1.3 and 1.2, and nothing older](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/describe-ssl-policies.html). |
| `redirect_http_to_https` | true | Adds a listener on port 80 that only answers with a 301 to HTTPS. False leaves port 80 closed. |
| `drop_invalid_header_fields` | true | A header whose name is [not valid HTTP](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/application-load-balancers.html#load-balancer-attributes) is taken out, so the target never has to guess what it means. AWS keeps it. |
| `desync_mitigation_mode` | `defensive` | Requests with a [high security risk](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html#desync-mitigation-mode) are blocked. `strictest` blocks more. |
| `enable_cross_zone_load_balancing` | by type | On for `application`, where it cannot be turned off. Off for the other two, as in AWS. |
| `enable_deletion_protection` | false | So that a stack can be destroyed. Turn it on for one that matters. |
| `access_logs` | none | They need a bucket of yours. The module writes the [statements for its policy](#logs). |
| `target_type`, `protocol` of a target group | `instance`, `HTTP` | `ip` is for addresses, `lambda` for a function, `alb` for a load balancer behind a load balancer. |
| `lambda_permission` of a target group | false | True lets the group, and nothing else, [invoke the function](#a-lambda-function-as-the-target) that is its target. |
| `deregistration_delay` | 300 | Seconds for a target that is taken out to finish what it is doing. |
| `health_check` | every 30 seconds | Well after 5 checks that pass, unwell after 2 that fail: `/` and a 200, over the group's own protocol. |

Each default can be changed for a load balancer, a listener or a group. The module warns at plan when a
load balancer is public, takes plain HTTP, TCP or UDP, has an old TLS policy, keeps headers that are not
valid, or has no access logs, no deletion protection, or (a network one) no security group, and when a
Lambda function is a target without a permission from the module.

The outputs are maps. Those about a load balancer are keyed by its name (`arns`, `dns_names`, `zone_ids`,
`arn_suffixes`), as are those about a target group (`target_group_arns`). `urls`, `listeners` and
`listener_arns` are keyed `"<load balancer>/<listener>"` and `listener_rule_arns`
`"<load balancer>/<listener>/<rule>"`. `load_balancers` and `target_groups` hold the full resources.

### Upgrading from 6.0.0

Nothing has to change. A plan of the same call has the same resources, and no change to any of them. Two
warnings are different:

- A target group with `target_type = "lambda"` and a target now warns until it has `lambda_permission = true`.
  The warning can stay when you make the permission yourself. To hand it over, add the line, apply, and take
  your own permission out.
- A network load balancer without a TLS listener no longer warns that its access logs are off, because
  [AWS logs TLS requests only](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/enable-access-logs.html).
  One that passes TCP to an application load balancer no longer warns about TLS either.

The module now asks AWS for the account id, with `sts:GetCallerIdentity`, which
[needs no permission](https://docs.aws.amazon.com/STS/latest/APIReference/API_GetCallerIdentity.html).

### Where it answers

`urls` has the address of each listener, from its protocol and its port:

```hcl
module.lb.urls = {
  "alb-ldo-euw2-prd-001/https"         = "https://internal-alb-ldo-euw2-prd-001-1234567890.eu-west-2.elb.amazonaws.com"
  "alb-ldo-euw2-prd-001/http-redirect" = "http://internal-alb-ldo-euw2-prd-001-1234567890.eu-west-2.elb.amazonaws.com"
  "nlb-ldo-euw2-prd-001/database"      = "tcp://nlb-ldo-euw2-prd-001-0123456789abcdef.elb.eu-west-2.amazonaws.com:5432"
}
```

An internal one answers inside the VPC, and in the networks that are connected to it. An HTTPS listener shows
the certificate of your domain and not one for this name, so callers use an alias record in Route 53, which
takes `dns_names` and `zone_ids`.

### Actions

A listener has a default action, for what no rule matches, and so does each rule. Give exactly one:

| Input | What it does |
|-------|--------------|
| `forward` | Sends the request to `target_group`, a key of `target_groups`, or to `target_group_arn`. `target_groups` is a list with weights, and `stickiness` keeps a client on the group it was sent to. |
| `redirect` | Sends the client to HTTPS on 443, with the host, path and query it asked for unless you change one. |
| `fixed_response` | Answers itself, with a `status_code` and a `message_body`. |

On an HTTPS listener, `authenticate_oidc`, `authenticate_cognito` or `jwt_validation` can stand beside it
and [runs first](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/rule-action-types.html).
The `client_secret` of `authenticate_oidc` is kept in Terraform state: the provider has no write-only
argument for it.

A network or gateway load balancer only forwards, to a target group with a `protocol` such as `TCP` or
`GENEVE`: the default, `HTTP`, is for an application load balancer.

### Port 80

The security group decides who reaches the redirect. A group that takes only 443 leaves port 80 closed
however the load balancer is set, so open both, as the examples do. The module adds the redirect when a
listener answers HTTPS on 443. To have a listener of your own on port 80, set
`redirect_http_to_https = false`.

### The certificate

`certificate_arn` comes from
[`libre-devops/acm-certificate/aws`](https://github.com/libre-devops/terraform-aws-acm-certificate), which asks
AWS Certificate Manager for a certificate of your domain and proves that the domain is yours. The examples have
no domain, so they import a self-signed one, which no client trusts unless it is told to.

### Subnets and security groups

An application load balancer needs
[subnets in two Availability Zones](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/application-load-balancers.html#subnets-load-balancer)
and a security group. The other types take one subnet or more.

Give a network load balancer a security group when you create it. One that was created without any
[cannot be given one later](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html),
and lets every client through to its targets.

The security group is yours, from
[`libre-devops/security-group/aws`](https://github.com/libre-devops/terraform-aws-security-group). Let in the
ports of the listeners from the range of the VPC or from the group of the callers, and let out the ports of
the targets and of their health checks. A Lambda target needs no rule: the load balancer
[invokes it](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/lambda-functions.html) and
does not connect to it.

### A load balancer for the internet

The examples are all internal. One that the internet can reach needs four things instead:

- `internal = false`.
- Subnets in two zones with a route to an internet gateway: `internet_gateway = true` on the VPC of
  `libre-devops/vpc/aws`, a table from `libre-devops/route-table/aws` with a route to that gateway, and the two
  subnets in that table's `subnet_associations`. The targets stay in the private subnets.
- A security group rule that takes 443, and 80 for the redirect, from the clients' addresses. For a service
  that is open to everyone that is `0.0.0.0/0`.
- A certificate for your domain that clients trust, and an alias record to the load balancer.

The plan then warns that the load balancer is public. Put an
[AWS WAF web ACL](https://docs.aws.amazon.com/waf/latest/developerguide/waf-chapter.html) on it, which is not
in this module.

### A Lambda function as the target

One target group takes one function, and needs the permission to invoke it. `lambda_permission = true` makes
that permission:

```hcl
  target_groups = {
    (local.app_name) = {
      target_type       = "lambda"
      lambda_permission = true
      targets           = { app = { target_id = module.lambda_function.arns[local.function_name] } }
    }
  }
```

It lets `elasticloadbalancing.amazonaws.com` invoke the function
[for this target group of this account](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/lambda-functions.html),
and is there before the function is registered, because AWS refuses a function that the group may not invoke.
An ARN that ends in a version or an alias gets the permission on that version or alias. The function is in the
same account and Region as the target group, and answers with `statusCode`, `headers`, `body` and
`isBase64Encoded`. Health checks are off for a function unless you turn them on, and each one is an
invocation that you pay for.

### A network load balancer in front of an application one

This takes two calls of the module, because the target of the second is an output of the first. Use the output
`listeners`, which waits for the listener that AWS
[wants to be there first](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/application-load-balancer-target.html):

```hcl
      targets = { alb = { target_id = module.lb.listeners["${local.alb_name}/https"].load_balancer_arn } }
```

The target group has `target_type = "alb"` and `protocol = "TCP"`, and the port of that listener.
`examples/complete` has one.

### Logs

`access_logs = { bucket = "<name>", prefix = "<prefix>" }` turns them on. The bucket is yours, in the same
Region. `log_bucket_policy_statements` is a map of the bucket's name to what its policy needs, in the shape of
`policy_statements` in
[`libre-devops/s3-bucket/aws`](https://github.com/libre-devops/terraform-aws-s3-bucket), so the bucket and the
load balancer can be made in one apply:

```hcl
module "s3" {
  source  = "libre-devops/s3-bucket/aws"
  version = "~> 6.0"

  buckets = {
    (local.log_bucket) = { policy_statements = module.lb.log_bucket_policy_statements[local.log_bucket] }
  }
}

module "lb" {
  # ...
  load_balancers = {
    (local.alb_name) = {
      access_logs     = { bucket = local.log_bucket, prefix = "access" }
      connection_logs = { bucket = local.log_bucket, prefix = "connection" }
      # ...
    }
  }

  wait_for = module.s3.policies
}
```

Give `access_logs` the bucket's plain name and not an output of its module: the bucket needs this module first.
`wait_for` is what makes the load balancer wait for the policy, because AWS refuses a bucket that it cannot
write to. For a bucket that several calls share, put the statements of each together with `concat`.

| Log | Who writes it | What the statements allow | Encryption of the bucket |
|-----|---------------|---------------------------|--------------------------|
| [`access_logs`](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html) of an application load balancer | `logdelivery.elasticloadbalancing.amazonaws.com` | `s3:PutObject` under `<prefix>/AWSLogs/<account id>/`, for the load balancers of this account and Region | Amazon S3 managed keys only |
| Its [`connection_logs`](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-connection-logging.html) and [`health_check_logs`](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-health-check-logging.html) | The same | The same folder, without the condition on the load balancer, which is documented for access logs only | Amazon S3 managed keys only |
| [`access_logs`](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/enable-access-logs.html) of a network load balancer | `delivery.logs.amazonaws.com` | `s3:PutObject` under the same folder and `s3:GetBucketAcl` on the bucket, for this account and Region | Amazon S3 managed keys, or a KMS key of yours whose policy lets the service use it |

- The first principal is the same
  [in every Region](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html#attach-bucket-policy).
  The older policy, which names an account of Elastic Load Balancing for each Region, still works and is not
  needed.
- An application load balancer on an Outpost, which here is one with a `customer_owned_ipv4_pool`, has
  `logdelivery.elb.amazonaws.com` instead.
- A network load balancer logs the requests of its TLS listeners and no others. A gateway load balancer has no
  logs.
- A log file [comes every 5 minutes](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-access-logs.html)
  from each node of the load balancer. AWS writes an `ELBAccessLogTestFile` as soon as the log is turned on.

To turn a log off again, keep the block and set `enabled = false`. Taking the block out leaves it on.

### Changing and deleting

The port, protocol, type and VPC of a target group are fixed, so a change to one makes a new group. The
new one is made first, the listeners move to it, and the old one goes last. Two groups cannot share a
name, so give the group a new key at the same time.

A load balancer with `enable_deletion_protection = true`
[cannot be deleted](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html#deletion-protection)
until an apply has set it back to false.

### Cost

A load balancer is billed [for every hour or part of an hour that it exists](https://aws.amazon.com/elasticloadbalancing/pricing/),
with no traffic as well, and for the capacity units that the traffic uses. In Europe (London) an application or
a network one is $0.02646 an hour, which is about $19 for a month, with $0.0084 or $0.006 for each capacity unit
in an hour. The logs are billed as [storage in Amazon S3](https://aws.amazon.com/s3/pricing/).

### Not in this module

- [Subnets](https://github.com/libre-devops/terraform-aws-vpc),
  [security groups](https://github.com/libre-devops/terraform-aws-security-group),
  [certificates](https://github.com/libre-devops/terraform-aws-acm-certificate),
  [functions](https://github.com/libre-devops/terraform-aws-lambda-function) and the
  [log bucket](https://github.com/libre-devops/terraform-aws-s3-bucket).
- AWS WAF associations and trust stores for mutual TLS.

## Azure equivalent

| Azure | AWS | Notes |
|-------|-----|-------|
| Application Gateway | Application Load Balancer | None. There is no Libre DevOps module for Application Gateway. |
| Azure Load Balancer (Standard) | Network Load Balancer | [terraform-azurerm-lb](https://github.com/libre-devops/terraform-azurerm-lb), [terraform-azurerm-public-lb](https://github.com/libre-devops/terraform-azurerm-public-lb) and [terraform-azurerm-private-lb](https://github.com/libre-devops/terraform-azurerm-private-lb). |
| Gateway Load Balancer | Gateway Load Balancer | `load_balancer_type = "gateway"`. Not in the examples. |
| Application Gateway listener and routing rule | Listener and listener rule | `listeners`, and `rules` in each. |
| Backend pool and backend settings | Target group | The protocol, the port and the health check are all settings of the group. |
| Health probe | Target group health check | `health_check`. |
| Application Gateway TLS policy | Listener security policy | `ssl_policy`. |
| Key Vault certificate on the listener | AWS Certificate Manager certificate | `certificate_arn`, from [terraform-aws-acm-certificate](https://github.com/libre-devops/terraform-aws-acm-certificate). |
| Web Application Firewall policy | AWS WAF web ACL association | Not in this module. |
| Application Gateway subnet | None | A load balancer shares its subnets with other things, and has security groups of its own. |
| Front Door, Traffic Manager | Amazon CloudFront, AWS Global Accelerator, Amazon Route 53 | Not in this module. |

Libre DevOps Azure module: [terraform-azurerm-lb](https://github.com/libre-devops/terraform-azurerm-lb).

## Usage

```hcl
module "lb" {
  source  = "libre-devops/lb/aws"
  version = "~> 6.1"

  tags = module.tags.tags

  target_groups = {
    (local.app_name) = {
      target_type  = "ip"
      port         = 8080
      vpc_id       = module.vpc.ids[local.vpc_name]
      health_check = { path = "/health" }
    }
  }

  load_balancers = {
    (local.alb_name) = {
      subnets         = module.vpc.subnet_ids_by_vpc[local.vpc_name]
      security_groups = [module.security_group.ids[local.alb_group_name]]

      listeners = {
        https = {
          certificate_arn = module.acm.arns[local.certificate_name]
          forward         = { target_group = local.app_name }

          rules = {
            old-host = {
              priority   = 10
              conditions = [{ host_header = { values = ["www.example.com"] } }]
              redirect   = { host = "app.example.com" }
            }
          }
        }
      }
    }
  }
}
```

`module.lb.target_group_arns[local.app_name]` is what an Auto Scaling group or an Amazon ECS service takes.

## Examples

All three are internal, in private subnets with no way out, and are billed by the hour while they exist. Each
makes a VPC of its own.

- [`examples/easy`](./examples/easy) - tags, a VPC, a security group and one call with one listener, which
  answers HTTPS itself. The module adds the redirect from port 80.
- [`examples/minimal`](./examples/minimal) - one listener that forwards to one target group.
- [`examples/complete`](./examples/complete) - an application load balancer that routes by path and host name,
  with a Lambda function as its target, a network load balancer in front of it, a second one that takes TLS off
  in front of a cache, and the bucket for their logs.

The self-test applies all three and then runs [`tests/answer_live.sh`](./tests/answer_live.sh): a function in
the VPC of the complete example asks the load balancers at the addresses in `urls`, and the request has to turn
up in the log bucket.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `load_balancer_is_internal` | `aws_lb` | Set `internal` to true. Ignore it for a service that is meant to be public. |
| `invalid_header_fields_dropped` | `aws_lb` | Set `drop_invalid_header_fields` to true on an application load balancer. |
| `http_only_redirects_to_https` | `aws_lb_listener` | Set `protocol` to `HTTPS`, or give `default_action` a redirect to it. |
| `tls_1_2_or_later` | `aws_lb_listener` | Set `ssl_policy` to one with 1-2 or 1-3 in its name. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-aws` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just schema-coverage` (every provider argument and block exposed; needs uv), `just plan`,
`just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform policies and
their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy
recipes mirror the action; `just e2e` applies an example then always destroys it, defaulting to
`easy`, so nothing is left running). Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in the table
below so the reason is auditable.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| _None_   |          |         |               |

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here. Both the file and this table are reviewed
in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.
