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
| `access_logs` | none | They need a bucket of yours. |
| `target_type`, `protocol` of a target group | `instance`, `HTTP` | `ip` is for addresses, `lambda` for a function, `alb` for a load balancer behind a load balancer. |
| `deregistration_delay` | 300 | Seconds for a target that is taken out to finish what it is doing. |
| `health_check` | every 30 seconds | Well after 5 checks that pass, unwell after 2 that fail: `/` and a 200, over the group's own protocol. |

Each default can be changed for a load balancer, a listener or a group. The module warns at plan when a
load balancer is public, takes plain HTTP, TCP or UDP, has an old TLS policy, keeps headers that are not
valid, or has no access logs, no deletion protection, or (a network one) no security group.

The outputs are maps. Those about a load balancer are keyed by its name (`arns`, `dns_names`, `zone_ids`,
`arn_suffixes`), as are those about a target group (`target_group_arns`). `listener_arns` is keyed
`"<load balancer>/<listener>"` and `listener_rule_arns` `"<load balancer>/<listener>/<rule>"`.
`load_balancers` and `target_groups` hold the full resources.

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

### Subnets and security groups

An application load balancer needs
[subnets in two Availability Zones](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/application-load-balancers.html#subnets-load-balancer)
and a security group. The other types take one subnet or more. A public one, with `internal = false`,
needs public subnets.

Give a network load balancer a security group when you create it. One that was created without any
[cannot be given one later](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html),
and lets every client through to its targets.

### Access logs

`access_logs = { bucket = "<name>", prefix = "<prefix>" }` turns them on. The bucket is yours, in the same
Region, and so is the policy that lets AWS write to it. The two types ask for different policies:

- [Application](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html):
  `logdelivery.elasticloadbalancing.amazonaws.com` may do `s3:PutObject`. The bucket has to be encrypted
  with Amazon S3 managed keys (SSE-S3): a KMS key does not work.
- [Network](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-access-logs.html):
  `delivery.logs.amazonaws.com` may do `s3:GetBucketAcl` and `s3:PutObject`. Only TLS listeners are logged.

To turn logs off again, keep the block and set `enabled = false`. Taking the block out leaves them on.

### Changing and deleting

The port, protocol, type and VPC of a target group are fixed, so a change to one makes a new group. The
new one is made first, the listeners move to it, and the old one goes last. Two groups cannot share a
name, so give the group a new key at the same time.

A load balancer with `enable_deletion_protection = true`
[cannot be deleted](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-load-balancer-attributes.html#deletion-protection)
until an apply has set it back to false.

### Cost

A load balancer is billed [for every hour that it exists](https://aws.amazon.com/elasticloadbalancing/pricing/),
with no traffic as well, and for the capacity units that the traffic uses.

### Not in this module

- [Subnets](https://github.com/libre-devops/terraform-aws-vpc),
  [security groups](https://github.com/libre-devops/terraform-aws-security-group),
  [certificates](https://github.com/libre-devops/terraform-aws-acm-certificate) and the
  [log bucket](https://github.com/libre-devops/terraform-aws-s3-bucket) with its policy.
- AWS WAF associations, trust stores for mutual TLS, and the permission that lets a load balancer call a
  Lambda function.
- An application load balancer behind a network one takes two calls of this module, because the target is
  an output of the first.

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
  version = "~> 6.0"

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
      subnets         = module.vpc.subnet_ids_by_route_table["${local.vpc_name}/private"]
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

`module.lb.target_group_arns[local.app_name]` is what an Auto Scaling group or an Amazon ECS service takes,
and `dns_names` with `zone_ids` is what an alias record in Route 53 takes.

## Examples

Both are billed by the hour while they exist, and both are internal.

- [`examples/minimal`](./examples/minimal) - an application load balancer that answers HTTPS itself, with the
  redirect the module adds.
- [`examples/complete`](./examples/complete) - an application load balancer that routes by path and host name to
  two target groups, and a network load balancer that passes TCP to a third.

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
`minimal`, so nothing is left running). Releasing is also `just`:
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
