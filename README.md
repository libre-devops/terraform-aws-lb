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

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.61.0, < 7.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.61.0, < 7.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_lambda_permission.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_lb.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb) | resource |
| [aws_lb_listener.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb_listener) | resource |
| [aws_lb_listener_certificate.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb_listener_certificate) | resource |
| [aws_lb_listener_rule.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb_listener_rule) | resource |
| [aws_lb_target_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb_target_group) | resource |
| [aws_lb_target_group_attachment.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lb_target_group_attachment) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_load_balancers"></a> [load\_balancers](#input\_load\_balancers) | Load balancers to create, keyed by name. A name is 1 to 32 letters, digits and hyphens, does not<br/>begin or end with a hyphen, and does not begin with internal-. It is unique in an account and<br/>Region. listeners is a map keyed by a name of your own, which is the listener's Name tag, and so<br/>are the rules in each listener. The outputs about them are keyed `<load balancer>/<listener>` and<br/>`<load balancer>/<listener>/<rule>`.<br/><br/>Secure defaults, each of which can be changed for a load balancer:<br/>- internal = true, so it has private addresses only. False gives it public ones.<br/>- A listener takes HTTPS on port 443 (TLS on a network load balancer), and ssl\_policy is one that<br/>  takes TLS 1.3 and 1.2 and nothing older.<br/>- redirect\_http\_to\_https = true: an application load balancer with an HTTPS listener on 443 also<br/>  gets a listener on port 80, http-redirect, that only sends the client to HTTPS with a 301.<br/>  False leaves port 80 closed, or free for a listener of your own.<br/>- drop\_invalid\_header\_fields = true: a header whose name is not made of letters, digits and<br/>  hyphens is taken out before the request goes on.<br/>- desync\_mitigation\_mode = defensive, which refuses the requests most likely to be read one way<br/>  here and another way by the target. strictest refuses every request that breaks the HTTP rules.<br/><br/>load\_balancer\_type is application (the default), network or gateway. An application load balancer<br/>needs subnets in two Availability Zones (or one on an Outpost, with customer\_owned\_ipv4\_pool) and<br/>at least one security group. The other two take one subnet or more. Give a network load balancer a<br/>security group as well: one that was created without any cannot be given one later, and lets every<br/>client through. A gateway load balancer takes no security groups, and internal does nothing on it.<br/><br/>subnets is a list of subnet ids, by reference. subnet\_mappings, a map keyed by a name of your own,<br/>is for a subnet with an address of its own: allocation\_id (the Elastic IP address of a public<br/>network load balancer), private\_ipv4\_address or ipv6\_address. Give one or the other.<br/><br/>LISTENERS: port and protocol have the defaults above. A listener on HTTPS or TLS needs<br/>certificate\_arn, and additional\_certificate\_arns, a map keyed by a name of your own, adds<br/>certificates for other host names. A gateway listener takes neither a port nor a protocol.<br/>mutual\_authentication asks clients for a certificate. response\_headers sets headers of the<br/>response, such as { "Strict-Transport-Security" = "max-age=31536000" }, server\_header\_enabled =<br/>false takes the Server header out, and request\_header\_names renames the X-Amzn-Mtls- and<br/>X-Amzn-Tls- headers that go to the target. The provider can change a header but not take it away<br/>again: one that is taken out of the map stays on the listener.<br/><br/>ACTIONS: a listener (for what no rule matches) and a rule have exactly one of:<br/>- forward: target\_group is the key of one of target\_groups, and target\_group\_arn is a group made<br/>  elsewhere. target\_groups is a list of up to five of them, each with a weight (1), and stickiness<br/>  keeps a client on the group it was sent to for duration seconds.<br/>- redirect: to HTTPS on 443 with the host, path and query of the request, unless you change one.<br/>  A redirect to the address the request came to is a loop, which AWS refuses.<br/>- fixed\_response: status\_code, content\_type (text/plain) and message\_body.<br/>On an HTTPS listener one of authenticate\_cognito, authenticate\_oidc and jwt\_validation can stand<br/>beside it, and runs first. The client\_secret of authenticate\_oidc is kept in Terraform state.<br/><br/>RULES: priority is 1 to 50000, and the lowest is tried first. conditions is a list, and all of<br/>them have to match. Each has exactly one of host\_header, path\_pattern, http\_header (these three<br/>with values or regex\_values), http\_request\_method, query\_string (a list of key and value) and<br/>source\_ip. host\_header\_rewrite and url\_rewrite change the request with a regex and a replace. On a<br/>network load balancer a rule takes only a source\_ip condition with an ip\_address\_type and a<br/>forward action, and the load balancer has to be dualstack.<br/><br/>LOGS: access\_logs, connection\_logs and health\_check\_logs each take the name of an S3 bucket and a<br/>prefix. A network load balancer has the first only. The bucket is yours, and the output<br/>log\_bucket\_policy\_statements is what its policy needs. For a bucket made in the same apply give its<br/>plain name here, and its policy in wait\_for. To turn logs off again set enabled = false: taking the<br/>block out leaves them on.<br/><br/>enable\_cross\_zone\_load\_balancing is true for an application load balancer, where it cannot be<br/>turned off, and false for the other two. enable\_deletion\_protection = true stops a delete until it<br/>is set back to false. The other arguments have AWS's own defaults. tags are added to the module's<br/>tags, and a listener or a rule does not take its load balancer's. timeouts sets the timeouts of a<br/>load balancer or a listener; each key left unset uses the provider's default. | <pre>map(object({<br/>    load_balancer_type = optional(string, "application")<br/>    internal           = optional(bool, true)<br/><br/>    subnets = optional(list(string), [])<br/>    subnet_mappings = optional(map(object({<br/>      subnet_id            = string<br/>      allocation_id        = optional(string)<br/>      private_ipv4_address = optional(string)<br/>      ipv6_address         = optional(string)<br/>    })), {})<br/>    security_groups = optional(list(string), [])<br/><br/>    ip_address_type                        = optional(string, "ipv4")<br/>    customer_owned_ipv4_pool               = optional(string)<br/>    secondary_ips_auto_assigned_per_subnet = optional(number)<br/>    enable_prefix_for_ipv6_source_nat      = optional(string)<br/>    ipam_pools = optional(object({<br/>      ipv4_ipam_pool_id = string<br/>    }))<br/><br/>    enable_deletion_protection       = optional(bool, false)<br/>    enable_cross_zone_load_balancing = optional(bool)<br/>    enable_zonal_shift               = optional(bool, false)<br/>    minimum_load_balancer_capacity = optional(object({<br/>      capacity_units = number<br/>    }))<br/><br/>    # Application load balancers only.<br/>    redirect_http_to_https                      = optional(bool, true)<br/>    drop_invalid_header_fields                  = optional(bool, true)<br/>    desync_mitigation_mode                      = optional(string, "defensive")<br/>    enable_http2                                = optional(bool, true)<br/>    idle_timeout                                = optional(number, 60)<br/>    client_keep_alive                           = optional(number, 3600)<br/>    preserve_host_header                        = optional(bool, false)<br/>    xff_header_processing_mode                  = optional(string, "append")<br/>    enable_xff_client_port                      = optional(bool, false)<br/>    enable_tls_version_and_cipher_suite_headers = optional(bool, false)<br/>    enable_waf_fail_open                        = optional(bool, false)<br/><br/>    # Network load balancers only.<br/>    dns_record_client_routing_policy                             = optional(string, "any_availability_zone")<br/>    enforce_security_group_inbound_rules_on_private_link_traffic = optional(string)<br/><br/>    access_logs = optional(object({<br/>      bucket  = string<br/>      prefix  = optional(string)<br/>      enabled = optional(bool, true)<br/>    }))<br/>    connection_logs = optional(object({<br/>      bucket  = string<br/>      prefix  = optional(string)<br/>      enabled = optional(bool, true)<br/>    }))<br/>    health_check_logs = optional(object({<br/>      bucket  = string<br/>      prefix  = optional(string)<br/>      enabled = optional(bool, true)<br/>    }))<br/><br/>    listeners = optional(map(object({<br/>      port     = optional(number)<br/>      protocol = optional(string)<br/><br/>      ssl_policy                  = optional(string)<br/>      certificate_arn             = optional(string)<br/>      additional_certificate_arns = optional(map(string), {})<br/>      alpn_policy                 = optional(string)<br/>      tcp_idle_timeout_seconds    = optional(number)<br/>      mutual_authentication = optional(object({<br/>        mode                             = string<br/>        trust_store_arn                  = optional(string)<br/>        ignore_client_certificate_expiry = optional(bool)<br/>        advertise_trust_store_ca_names   = optional(string)<br/>      }))<br/><br/>      request_header_names  = optional(map(string), {})<br/>      response_headers      = optional(map(string), {})<br/>      server_header_enabled = optional(bool)<br/><br/>      forward = optional(object({<br/>        target_group     = optional(string)<br/>        target_group_arn = optional(string)<br/>        target_groups = optional(list(object({<br/>          target_group     = optional(string)<br/>          target_group_arn = optional(string)<br/>          weight           = optional(number, 1)<br/>        })), [])<br/>        stickiness = optional(object({<br/>          duration = number<br/>          enabled  = optional(bool, true)<br/>        }))<br/>      }))<br/>      redirect = optional(object({<br/>        protocol    = optional(string, "HTTPS")<br/>        host        = optional(string, "#{host}")<br/>        port        = optional(string, "443")<br/>        path        = optional(string, "/#{path}")<br/>        query       = optional(string, "#{query}")<br/>        status_code = optional(string, "HTTP_301")<br/>      }))<br/>      fixed_response = optional(object({<br/>        status_code  = string<br/>        content_type = optional(string, "text/plain")<br/>        message_body = optional(string)<br/>      }))<br/><br/>      authenticate_cognito = optional(object({<br/>        user_pool_arn                       = string<br/>        user_pool_client_id                 = string<br/>        user_pool_domain                    = string<br/>        on_unauthenticated_request          = optional(string, "authenticate")<br/>        scope                               = optional(string, "openid")<br/>        session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")<br/>        session_timeout                     = optional(number, 604800)<br/>        authentication_request_extra_params = optional(map(string), {})<br/>      }))<br/>      authenticate_oidc = optional(object({<br/>        issuer                              = string<br/>        authorization_endpoint              = string<br/>        token_endpoint                      = string<br/>        user_info_endpoint                  = string<br/>        client_id                           = string<br/>        client_secret                       = string<br/>        on_unauthenticated_request          = optional(string, "authenticate")<br/>        scope                               = optional(string, "openid")<br/>        session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")<br/>        session_timeout                     = optional(number, 604800)<br/>        authentication_request_extra_params = optional(map(string), {})<br/>      }))<br/>      # additional_claims is keyed by the name of the claim.<br/>      jwt_validation = optional(object({<br/>        issuer        = string<br/>        jwks_endpoint = string<br/>        additional_claims = optional(map(object({<br/>          format = string<br/>          values = list(string)<br/>        })), {})<br/>      }))<br/><br/>      rules = optional(map(object({<br/>        priority = number<br/><br/>        conditions = list(object({<br/>          host_header = optional(object({<br/>            values       = optional(list(string))<br/>            regex_values = optional(list(string))<br/>          }))<br/>          path_pattern = optional(object({<br/>            values       = optional(list(string))<br/>            regex_values = optional(list(string))<br/>          }))<br/>          http_header = optional(object({<br/>            http_header_name = string<br/>            values           = optional(list(string))<br/>            regex_values     = optional(list(string))<br/>          }))<br/>          http_request_method = optional(object({<br/>            values = list(string)<br/>          }))<br/>          query_string = optional(list(object({<br/>            key   = optional(string)<br/>            value = string<br/>          })))<br/>          source_ip = optional(object({<br/>            values          = optional(list(string))<br/>            ip_address_type = optional(string)<br/>          }))<br/>        }))<br/><br/>        # The same actions as a listener.<br/>        forward = optional(object({<br/>          target_group     = optional(string)<br/>          target_group_arn = optional(string)<br/>          target_groups = optional(list(object({<br/>            target_group     = optional(string)<br/>            target_group_arn = optional(string)<br/>            weight           = optional(number, 1)<br/>          })), [])<br/>          stickiness = optional(object({<br/>            duration = number<br/>            enabled  = optional(bool, true)<br/>          }))<br/>        }))<br/>        redirect = optional(object({<br/>          protocol    = optional(string, "HTTPS")<br/>          host        = optional(string, "#{host}")<br/>          port        = optional(string, "443")<br/>          path        = optional(string, "/#{path}")<br/>          query       = optional(string, "#{query}")<br/>          status_code = optional(string, "HTTP_301")<br/>        }))<br/>        fixed_response = optional(object({<br/>          status_code  = string<br/>          content_type = optional(string, "text/plain")<br/>          message_body = optional(string)<br/>        }))<br/><br/>        authenticate_cognito = optional(object({<br/>          user_pool_arn                       = string<br/>          user_pool_client_id                 = string<br/>          user_pool_domain                    = string<br/>          on_unauthenticated_request          = optional(string, "authenticate")<br/>          scope                               = optional(string, "openid")<br/>          session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")<br/>          session_timeout                     = optional(number, 604800)<br/>          authentication_request_extra_params = optional(map(string), {})<br/>        }))<br/>        authenticate_oidc = optional(object({<br/>          issuer                              = string<br/>          authorization_endpoint              = string<br/>          token_endpoint                      = string<br/>          user_info_endpoint                  = string<br/>          client_id                           = string<br/>          client_secret                       = string<br/>          on_unauthenticated_request          = optional(string, "authenticate")<br/>          scope                               = optional(string, "openid")<br/>          session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")<br/>          session_timeout                     = optional(number, 604800)<br/>          authentication_request_extra_params = optional(map(string), {})<br/>        }))<br/>        jwt_validation = optional(object({<br/>          issuer        = string<br/>          jwks_endpoint = string<br/>          additional_claims = optional(map(object({<br/>            format = string<br/>            values = list(string)<br/>          })), {})<br/>        }))<br/><br/>        host_header_rewrite = optional(object({<br/>          regex   = string<br/>          replace = string<br/>        }))<br/>        url_rewrite = optional(object({<br/>          regex   = string<br/>          replace = string<br/>        }))<br/><br/>        tags = optional(map(string), {})<br/>      })), {})<br/><br/>      tags = optional(map(string), {})<br/><br/>      timeouts = optional(object({<br/>        create = optional(string)<br/>        update = optional(string)<br/>      }), {})<br/>    })), {})<br/><br/>    tags = optional(map(string), {})<br/><br/>    timeouts = optional(object({<br/>      create = optional(string)<br/>      update = optional(string)<br/>      delete = optional(string)<br/>    }), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_region"></a> [region](#input\_region) | Region to create the load balancers and target groups in. Unset means the provider's region. It has to be the Region of the VPC. | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags to apply to the load balancers, their listeners and rules, and the target groups. A listener and a rule also get a Name tag, which is their key. | `map(string)` | `{}` | no |
| <a name="input_target_groups"></a> [target\_groups](#input\_target\_groups) | Target groups to create, keyed by name: what a load balancer sends to, and how it checks that it<br/>is well. A name is 1 to 32 letters, digits and hyphens, does not begin or end with a hyphen, and is<br/>unique in an account and Region. A listener or a rule names a group by its key.<br/><br/>The defaults, each of which can be changed for a group:<br/>- target\_type = instance: the targets are EC2 instances. ip is for addresses, which is what<br/>  containers on Fargate have, lambda for a function and alb for an application load balancer<br/>  behind a network load balancer.<br/>- protocol = HTTP, and protocol\_version = HTTP1. For a network load balancer set TCP, TLS, UDP,<br/>  TCP\_UDP, QUIC or TCP\_QUIC, and for a gateway load balancer GENEVE, which takes port 6081.<br/>- deregistration\_delay = 300: how many seconds a target that is taken out has to finish.<br/><br/>vpc\_id, by reference, and port are required, except for lambda, which takes neither. Name, port,<br/>protocol, type and VPC cannot be changed: a new group replaces the old one, and it needs a name of<br/>its own.<br/><br/>HEALTH CHECK: every 30 seconds, on the port that takes the traffic. A target is well after 5<br/>checks that pass and unwell after 2 that fail. A group on HTTP or HTTPS is checked over its own<br/>protocol at / and expects a 200. Any other group is checked with a TCP connection, or, with<br/>health\_check = { protocol = "HTTP" }, over HTTP for a code from 200 to 399. A group with<br/>protocol\_version = GRPC expects the gRPC code 12. timeout is left to AWS, which picks it by<br/>protocol. The checks of a Lambda function are off until health\_check has enabled = true.<br/><br/>TARGETS: targets is a map keyed by a name of your own, and target\_id is an instance id, an<br/>address, or the ARN of a function or an application load balancer. port is the group's unless<br/>given. availability\_zone = all is for an address outside the VPC. Leave targets empty for a group<br/>that an Auto Scaling group or an Amazon ECS service fills.<br/><br/>lambda\_permission = true is for target\_type = lambda: it adds the permission that lets this group, and<br/>nothing else, invoke the function in targets. An ARN that ends in a version or an alias gets the<br/>permission on that version or alias. lambda\_permission\_timeouts sets the timeouts of that permission.<br/><br/>stickiness keeps a client on one target: type is lb\_cookie or app\_cookie for HTTP and HTTPS, and<br/>source\_ip for the others. It and target\_group\_health, target\_health\_state and target\_failover stay<br/>as they were when the block is taken out, so set stickiness = { enabled = false } to turn it off.<br/>The other arguments have AWS's own defaults. tags are added to the module's tags. | <pre>map(object({<br/>    target_type      = optional(string, "instance")<br/>    protocol         = optional(string, "HTTP")<br/>    protocol_version = optional(string)<br/>    port             = optional(number)<br/>    vpc_id           = optional(string)<br/>    ip_address_type  = optional(string)<br/><br/>    deregistration_delay               = optional(number, 300)<br/>    connection_termination             = optional(bool)<br/>    slow_start                         = optional(number, 0)<br/>    preserve_client_ip                 = optional(bool)<br/>    proxy_protocol_v2                  = optional(bool, false)<br/>    lambda_multi_value_headers_enabled = optional(bool, false)<br/>    target_control_port                = optional(number)<br/><br/>    load_balancing_algorithm_type     = optional(string)<br/>    load_balancing_anomaly_mitigation = optional(string)<br/>    load_balancing_cross_zone_enabled = optional(string)<br/><br/>    health_check = optional(object({<br/>      enabled             = optional(bool)<br/>      healthy_threshold   = optional(number, 5)<br/>      unhealthy_threshold = optional(number)<br/>      interval            = optional(number)<br/>      timeout             = optional(number)<br/>      port                = optional(string)<br/>      protocol            = optional(string)<br/>      path                = optional(string)<br/>      matcher             = optional(string)<br/>    }), {})<br/><br/>    stickiness = optional(object({<br/>      enabled         = optional(bool, true)<br/>      type            = optional(string)<br/>      cookie_name     = optional(string)<br/>      cookie_duration = optional(number, 86400)<br/>    }))<br/>    target_failover = optional(object({<br/>      on_deregistration = string<br/>      on_unhealthy      = string<br/>    }))<br/>    target_group_health = optional(object({<br/>      dns_failover = optional(object({<br/>        minimum_healthy_targets_count      = optional(string, "1")<br/>        minimum_healthy_targets_percentage = optional(string, "off")<br/>      }))<br/>      unhealthy_state_routing = optional(object({<br/>        minimum_healthy_targets_count      = optional(number, 1)<br/>        minimum_healthy_targets_percentage = optional(string, "off")<br/>      }))<br/>    }))<br/>    target_health_state = optional(object({<br/>      enable_unhealthy_connection_termination = bool<br/>      unhealthy_draining_interval             = optional(number, 0)<br/>    }))<br/><br/>    targets = optional(map(object({<br/>      target_id         = string<br/>      port              = optional(number)<br/>      availability_zone = optional(string)<br/>      quic_server_id    = optional(string)<br/>    })), {})<br/><br/>    lambda_permission = optional(bool, false)<br/>    lambda_permission_timeouts = optional(object({<br/>      create = optional(string)<br/>      read   = optional(string)<br/>      delete = optional(string)<br/>    }), {})<br/><br/>    tags = optional(map(string), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_wait_for"></a> [wait\_for](#input\_wait\_for) | Anything that has to be there before the load balancers are made. AWS refuses access logs to a bucket<br/>whose policy does not let it write, so this is the policies output of the bucket module. The value<br/>itself is not used. | `any` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_arn_suffixes"></a> [arn\_suffixes](#output\_arn\_suffixes) | Map of load balancer name to the end of its ARN: what CloudWatch metrics take as the LoadBalancer dimension. |
| <a name="output_arns"></a> [arns](#output\_arns) | Map of load balancer name to ARN: what a WAF association or an alarm takes. |
| <a name="output_dns_names"></a> [dns\_names](#output\_dns\_names) | Map of load balancer name to DNS name: what an alias record points at, with zone\_ids. |
| <a name="output_ids"></a> [ids](#output\_ids) | Map of load balancer name to id, which is the ARN. |
| <a name="output_listener_arns"></a> [listener\_arns](#output\_listener\_arns) | Map of `<load balancer>/<listener>` to the ARN of the listener. The one that redirect\_http\_to\_https adds is `<load balancer>/http-redirect`. |
| <a name="output_listener_rule_arns"></a> [listener\_rule\_arns](#output\_listener\_rule\_arns) | Map of `<load balancer>/<listener>/<rule>` to the ARN of the rule. |
| <a name="output_listeners"></a> [listeners](#output\_listeners) | Map of `<load balancer>/<listener>` to what the listener is: arn, load\_balancer\_arn, port and protocol. load\_balancer\_arn waits for the listener, which an application load balancer needs before it can be the target of a network one. |
| <a name="output_load_balancers"></a> [load\_balancers](#output\_load\_balancers) | Map of load balancer name to the full load balancer resource. |
| <a name="output_log_bucket_policy_statements"></a> [log\_bucket\_policy\_statements](#output\_log\_bucket\_policy\_statements) | Map of bucket name to the statements that the bucket's policy needs for the logs of these load balancers, in the shape of policy\_statements in libre-devops/s3-bucket/aws. Logs that are off are not in it. For one bucket and several calls, put the lists together: the Sids of each call are its own. |
| <a name="output_target_group_arn_suffixes"></a> [target\_group\_arn\_suffixes](#output\_target\_group\_arn\_suffixes) | Map of target group name to the end of its ARN: what CloudWatch metrics take as the TargetGroup dimension. |
| <a name="output_target_group_arns"></a> [target\_group\_arns](#output\_target\_group\_arns) | Map of target group name to ARN: what an Auto Scaling group or an Amazon ECS service takes. |
| <a name="output_target_group_names"></a> [target\_group\_names](#output\_target\_group\_names) | Map of target group name to the name AWS has for it. |
| <a name="output_target_groups"></a> [target\_groups](#output\_target\_groups) | Map of target group name to the full target group resource. |
| <a name="output_urls"></a> [urls](#output\_urls) | Map of `<load balancer>/<listener>` to where the listener answers: https:// or http:// and the DNS name on an application load balancer, with the port when it is not 443 or 80, and on a network load balancer the protocol, the DNS name and the port, such as tcp://<name>:5432. A gateway load balancer has none. |
| <a name="output_zone_ids"></a> [zone\_ids](#output\_zone\_ids) | Map of load balancer name to the id of the Route 53 hosted zone that its DNS name is in: what an alias record takes. |
<!-- END_TF_DOCS -->
