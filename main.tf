# Load balancers and target groups keyed by name, with the listeners and the rules of each load
# balancer and the targets of each group nested in them. A load balancer is internal, a listener
# takes TLS 1.2 and 1.3 only, and plain HTTP is a redirect to HTTPS, unless you say otherwise. The
# module also makes the permission that a target group needs on a Lambda function, and writes the
# statements that a log bucket's policy needs.

# The partition and the Region are in the provider already. The account id is asked of AWS.
data "aws_partition" "current" {}

data "aws_region" "current" {
  region = var.region
}

data "aws_caller_identity" "current" {}

locals {
  # TLS 1.3 and 1.2 only, with post-quantum key exchange for the clients that offer it.
  default_ssl_policy = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"

  # The application load balancers that answer HTTPS on 443, which is where the redirect points.
  redirecting = [
    for name, lb in var.load_balancers : name if lb.redirect_http_to_https && lb.load_balancer_type == "application" &&
    anytrue([for l in values(lb.listeners) : coalesce(l.protocol, "HTTPS") == "HTTPS" && coalesce(l.port, 443) == 443])
  ]

  # The redirect in the shape of any other listener, so that one resource makes them all.
  http_redirect = {
    port                        = 80
    protocol                    = "HTTP"
    ssl_policy                  = null
    certificate_arn             = null
    additional_certificate_arns = {}
    alpn_policy                 = null
    tcp_idle_timeout_seconds    = null
    mutual_authentication       = null
    request_header_names        = {}
    response_headers            = {}
    server_header_enabled       = null
    authenticate_cognito        = null
    authenticate_oidc           = null
    jwt_validation              = null
    forward                     = null
    fixed_response              = null
    redirect                    = { protocol = "HTTPS", port = "443", host = "#{host}", path = "/#{path}", query = "#{query}", status_code = "HTTP_301" }
    rules                       = {}
    tags                        = {}
    timeouts                    = { create = null, update = null }
  }

  # Every listener, keyed "<load balancer>/<listener>". A Gateway Load Balancer takes every port and
  # protocol, so its listener has neither.
  listeners = merge(
    merge([
      for lb_name, lb in var.load_balancers : {
        for name, l in lb.listeners : "${lb_name}/${name}" => merge(l, {
          load_balancer = lb_name
          name          = name
          port          = lb.load_balancer_type == "gateway" ? null : coalesce(l.port, 443)
          protocol      = lb.load_balancer_type == "gateway" ? null : coalesce(l.protocol, lb.load_balancer_type == "network" ? "TLS" : "HTTPS")
        })
      }
    ]...),
    { for lb_name in local.redirecting : "${lb_name}/http-redirect" => merge(local.http_redirect, { load_balancer = lb_name, name = "http-redirect" }) }
  )

  # Every rule, keyed "<load balancer>/<listener>/<rule>".
  rules = merge([
    for listener_key, l in local.listeners : {
      for name, rule in l.rules : "${listener_key}/${name}" => merge(rule, { listener = listener_key, name = name })
    }
  ]...)

  # Where each listener answers. A client knows the port of HTTPS and HTTP, and has to be told any other.
  # An underscore cannot be in the scheme of a URL, so TCP_UDP is tcp+udp.
  urls = {
    for key, l in local.listeners : key => join("", [
      replace(lower(l.protocol), "_", "+"), "://", aws_lb.this[l.load_balancer].dns_name,
      contains(["HTTPS:443", "HTTP:80"], "${l.protocol}:${l.port}") ? "" : ":${l.port}",
    ]) if var.load_balancers[l.load_balancer].load_balancer_type != "gateway"
  }

  # The actions of each listener and rule in the order they run: at most one that checks who is
  # calling, then the one that answers. The test on authenticate_oidc reads an argument that always
  # has a value and is never secret, because a test on the whole object would be as secret as its
  # client_secret.
  actions = {
    for key, x in merge(local.listeners, local.rules) : key => concat(
      x.authenticate_cognito != null ? ["authenticate-cognito"] : [],
      try(x.authenticate_oidc.on_unauthenticated_request, null) != null ? ["authenticate-oidc"] : [],
      x.jwt_validation != null ? ["jwt-validation"] : [],
      x.forward != null ? ["forward"] : [],
      x.redirect != null ? ["redirect"] : [],
      x.fixed_response != null ? ["fixed-response"] : [],
    )
  }

  # Where each forward goes. One target group with nothing else said is the short form of the action,
  # target_group_arn. Several, or stickiness, take the forward block.
  forward_targets = {
    for key, x in merge(local.listeners, local.rules) : key => [
      for t in length(x.forward.target_groups) > 0 ? x.forward.target_groups : [{ target_group = x.forward.target_group, target_group_arn = x.forward.target_group_arn, weight = 1 }] : {
        arn    = t.target_group != null ? aws_lb_target_group.this[t.target_group].arn : t.target_group_arn
        weight = t.weight
      }
    ] if x.forward != null
  }

  forwards = {
    for key, x in merge(local.listeners, local.rules) : key => {
      target_group_arn = length(x.forward.target_groups) > 0 || x.forward.stickiness != null ? null : local.forward_targets[key][0].arn
      blocks           = length(x.forward.target_groups) > 0 || x.forward.stickiness != null ? [{ target_groups = local.forward_targets[key], stickiness = x.forward.stickiness }] : []
    } if x.forward != null
  }

  # Every extra certificate, keyed "<load balancer>/<listener>/<certificate>".
  additional_certificates = merge([
    for listener_key, l in local.listeners : {
      for name, arn in l.additional_certificate_arns : "${listener_key}/${name}" => { listener = listener_key, certificate_arn = arn }
    }
  ]...)

  # Every target, keyed "<target group>/<target>".
  targets = merge([
    for group_name, group in var.target_groups : {
      for name, target in group.targets : "${group_name}/${name}" => merge(target, { target_group = group_name })
    }
  ]...)

  # What each group's health check asks for, with the defaults that depend on the kind of group. TCP
  # has no path and no codes, and a check over gRPC has a path of its own.
  health_checks = {
    for name, group in var.target_groups : name => {
      enabled             = coalesce(group.health_check.enabled, group.target_type != "lambda")
      healthy_threshold   = group.health_check.healthy_threshold
      unhealthy_threshold = coalesce(group.health_check.unhealthy_threshold, group.target_type == "lambda" ? 5 : 2)
      interval            = coalesce(group.health_check.interval, group.target_type == "lambda" ? 35 : group.protocol == "GENEVE" ? 10 : 30)
      timeout             = group.health_check.timeout
      port                = group.target_type == "lambda" ? null : coalesce(group.health_check.port, group.protocol == "GENEVE" ? "80" : "traffic-port")
      protocol            = local.health_check_protocols[name]
      path                = group.health_check.path != null || local.health_check_protocols[name] == "TCP" || group.protocol_version == "GRPC" ? group.health_check.path : "/"
      matcher = group.health_check.matcher != null || local.health_check_protocols[name] == "TCP" ? group.health_check.matcher : (
        group.protocol_version == "GRPC" ? "12" : group.target_type == "lambda" || contains(["HTTP", "HTTPS"], group.protocol) ? "200" : "200-399"
      )
    }
  }

  # An HTTP or HTTPS group is checked over its own protocol, and any other over TCP. An Application
  # Load Balancer as the target is checked over HTTP or HTTPS only.
  health_check_protocols = {
    for name, group in var.target_groups : name => group.target_type == "lambda" ? null : coalesce(
      group.health_check.protocol,
      contains(["HTTP", "HTTPS"], group.protocol) ? group.protocol : group.target_type != "alb" ? "TCP" : group.port == 443 ? "HTTPS" : "HTTP"
    )
  }
}

# --- The policy of a log bucket -----------------------------------------------------------------------

# Nothing here may use aws_lb.this or wait_for: a bucket has to have its policy before a load balancer
# can be told to log to it.
locals {
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region
  account_id = data.aws_caller_identity.current.account_id

  # Every log that is on, with who writes it. A network load balancer's logs come from CloudWatch Logs
  # and not from Elastic Load Balancing, and it has access logs only. A customer-owned address pool
  # means that an application load balancer is on an Outpost, which has a log delivery service of its own.
  logs = flatten([
    for name, lb in var.load_balancers : [
      for kind, log in { access = lb.access_logs, connection = lb.connection_logs, health-check = lb.health_check_logs } : {
        load_balancer           = name
        bucket                  = log.bucket
        folder                  = "${log.prefix == null ? "" : "${log.prefix}/"}AWSLogs/${local.account_id}/*"
        writer                  = lb.load_balancer_type == "network" ? "network" : lb.customer_owned_ipv4_pool != null ? "outpost" : kind == "access" ? "access" : "other"
      } if try(log.enabled, false) && (lb.load_balancer_type == "application" || lb.load_balancer_type == "network" && kind == "access")
    ]
  ])

  # Who may write each kind of log, and on what condition. Each condition is the documented one:
  # aws:SourceArn is for access logs only, and the others are held to this account by the folder.
  # https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html
  # https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-connection-logging.html
  # https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-health-check-logging.html
  # https://docs.aws.amazon.com/elasticloadbalancing/latest/network/enable-access-logs.html
  log_delivery_source = [
    { test = "StringEquals", variable = "aws:SourceAccount", values = [local.account_id] },
    { test = "ArnLike", variable = "aws:SourceArn", values = ["arn:${local.partition}:logs:${local.region}:${local.account_id}:*"] },
  ]
  log_writers = [
    {
      writer     = "access"
      sid        = "LoadBalancerAccessLogs"
      action     = "s3:PutObject"
      service    = "logdelivery.elasticloadbalancing.amazonaws.com"
      conditions = [{ test = "ArnLike", variable = "aws:SourceArn", values = ["arn:${local.partition}:elasticloadbalancing:${local.region}:${local.account_id}:loadbalancer/*"] }]
    },
    {
      writer     = "other"
      sid        = "LoadBalancerOtherLogs"
      action     = "s3:PutObject"
      service    = "logdelivery.elasticloadbalancing.amazonaws.com"
      conditions = []
    },
    {
      writer     = "outpost"
      sid        = "LoadBalancerOutpostLogs"
      action     = "s3:PutObject"
      service    = "logdelivery.elb.amazonaws.com"
      conditions = [{ test = "StringEquals", variable = "s3:x-amz-acl", values = ["bucket-owner-full-control"] }]
    },
    {
      writer     = "network"
      sid        = "NetworkLoadBalancerLogs"
      action     = "s3:PutObject"
      service    = "delivery.logs.amazonaws.com"
      conditions = concat(local.log_delivery_source, [{ test = "StringEquals", variable = "s3:x-amz-acl", values = ["bucket-owner-full-control"] }])
    },
    {
      writer     = "network"
      sid        = "NetworkLoadBalancerAclCheck"
      action     = "s3:GetBucketAcl"
      service    = "delivery.logs.amazonaws.com"
      conditions = local.log_delivery_source
    },
  ]

  # One statement for each kind of writer, whatever the number of load balancers, because a bucket policy
  # has a size limit. The end of each Sid comes from the names of the load balancers, so that the
  # statements of two calls fit in one policy.
  log_bucket_policy_statements = {
    for bucket in distinct(local.logs[*].bucket) : bucket => [
      for w in local.log_writers : {
        sid        = "${w.sid}${substr(sha256(join("/", [for log in local.logs : log.load_balancer if log.bucket == bucket && log.writer == w.writer])), 0, 8)}"
        effect     = "Allow"
        actions    = [w.action]
        principals = [{ type = "Service", identifiers = [w.service] }]
        conditions = w.conditions
        resources = w.action == "s3:GetBucketAcl" ? ["arn:${local.partition}:s3:::${bucket}"] : distinct([
          for log in local.logs : "arn:${local.partition}:s3:::${bucket}/${log.folder}" if log.bucket == bucket && log.writer == w.writer
        ])
      } if contains([for log in local.logs : log.writer if log.bucket == bucket], w.writer)
    ]
  }
}

# --- Target groups ------------------------------------------------------------------------------------

resource "aws_lb_target_group" "this" {
  for_each = var.target_groups

  region = var.region
  tags   = merge(var.tags, each.value.tags)

  name        = each.key
  target_type = each.value.target_type

  # A Lambda function has no address, so its group has no protocol either.
  protocol = each.value.target_type == "lambda" ? null : each.value.protocol
  port     = each.value.port
  vpc_id   = each.value.vpc_id
  protocol_version = (
    each.value.target_type != "lambda" && contains(["HTTP", "HTTPS"], each.value.protocol) ? coalesce(each.value.protocol_version, "HTTP1") : each.value.protocol_version
  )

  ip_address_type                    = each.value.ip_address_type
  target_control_port                = each.value.target_control_port
  deregistration_delay               = each.value.deregistration_delay
  connection_termination             = each.value.connection_termination
  slow_start                         = each.value.slow_start
  preserve_client_ip                 = each.value.preserve_client_ip
  proxy_protocol_v2                  = each.value.proxy_protocol_v2
  lambda_multi_value_headers_enabled = each.value.lambda_multi_value_headers_enabled

  load_balancing_algorithm_type     = each.value.load_balancing_algorithm_type
  load_balancing_anomaly_mitigation = each.value.load_balancing_anomaly_mitigation
  load_balancing_cross_zone_enabled = each.value.load_balancing_cross_zone_enabled

  # The checks of a Lambda function are requests that are paid for, so they are off until asked for.
  dynamic "health_check" {
    for_each = each.value.target_type == "lambda" && each.value.health_check.enabled == null ? [] : [local.health_checks[each.key]]

    content {
      enabled             = health_check.value.enabled
      healthy_threshold   = health_check.value.healthy_threshold
      unhealthy_threshold = health_check.value.unhealthy_threshold
      interval            = health_check.value.interval
      timeout             = health_check.value.timeout
      port                = health_check.value.port
      protocol            = health_check.value.protocol
      path                = health_check.value.path
      matcher             = health_check.value.matcher
    }
  }

  dynamic "stickiness" {
    for_each = each.value.stickiness == null ? [] : [each.value.stickiness]

    content {
      enabled         = stickiness.value.enabled
      type            = coalesce(stickiness.value.type, contains(["HTTP", "HTTPS"], each.value.protocol) ? "lb_cookie" : each.value.protocol == "GENEVE" ? "source_ip_dest_ip" : "source_ip")
      cookie_name     = stickiness.value.cookie_name
      cookie_duration = stickiness.value.cookie_duration
    }
  }

  dynamic "target_failover" {
    for_each = each.value.target_failover == null ? [] : [each.value.target_failover]

    content {
      on_deregistration = target_failover.value.on_deregistration
      on_unhealthy      = target_failover.value.on_unhealthy
    }
  }

  dynamic "target_group_health" {
    for_each = each.value.target_group_health == null ? [] : [each.value.target_group_health]

    content {
      dynamic "dns_failover" {
        for_each = target_group_health.value.dns_failover == null ? [] : [target_group_health.value.dns_failover]

        content {
          minimum_healthy_targets_count      = dns_failover.value.minimum_healthy_targets_count
          minimum_healthy_targets_percentage = dns_failover.value.minimum_healthy_targets_percentage
        }
      }

      dynamic "unhealthy_state_routing" {
        for_each = target_group_health.value.unhealthy_state_routing == null ? [] : [target_group_health.value.unhealthy_state_routing]

        content {
          minimum_healthy_targets_count      = unhealthy_state_routing.value.minimum_healthy_targets_count
          minimum_healthy_targets_percentage = unhealthy_state_routing.value.minimum_healthy_targets_percentage
        }
      }
    }
  }

  dynamic "target_health_state" {
    for_each = each.value.target_health_state == null ? [] : [each.value.target_health_state]

    content {
      enable_unhealthy_connection_termination = target_health_state.value.enable_unhealthy_connection_termination
      unhealthy_draining_interval             = target_health_state.value.unhealthy_draining_interval
    }
  }

  # AWS does not delete a group that a listener or a rule still uses. The new one comes first, so
  # that they can move to it before the old one goes.
  lifecycle {
    create_before_destroy = true
  }
}

# Lets this target group, and nothing else, invoke the function that is its target. The provider splits
# the ARN of a version or an alias when it reads the permission back, and would replace the permission at
# every plan. So it is split here: the function's own ARN is the first seven parts, and the version or the
# alias is the eighth. A function and its target group are always in one account.
# https://docs.aws.amazon.com/elasticloadbalancing/latest/application/lambda-functions.html
resource "aws_lambda_permission" "this" {
  for_each = { for key, target in local.targets : key => target if var.target_groups[target.target_group].lambda_permission }

  region = var.region

  # The names are cut to fit in 100 characters, and the end of a hash keeps the id unique.
  statement_id = join("-", [
    substr(replace(each.key, "/[^0-9A-Za-z_-]/", "-"), 0, 91),
    substr(sha256(each.key), 0, 8)
  ])

  action         = "lambda:InvokeFunction"
  function_name  = join(":", slice(split(":", each.value.target_id), 0, 7))
  qualifier      = try(split(":", each.value.target_id)[7], null)
  principal      = "elasticloadbalancing.amazonaws.com"
  source_arn     = aws_lb_target_group.this[each.value.target_group].arn
  source_account = split(":", each.value.target_id)[4]

  timeouts {
    create = var.target_groups[each.value.target_group].lambda_permission_timeouts.create
    read   = var.target_groups[each.value.target_group].lambda_permission_timeouts.read
    delete = var.target_groups[each.value.target_group].lambda_permission_timeouts.delete
  }
}

resource "aws_lb_target_group_attachment" "this" {
  for_each = local.targets

  region = var.region

  target_group_arn  = aws_lb_target_group.this[each.value.target_group].arn
  target_id         = each.value.target_id
  port              = each.value.port
  availability_zone = each.value.availability_zone
  quic_server_id    = each.value.quic_server_id

  # AWS does not register a function that the group may not invoke yet.
  depends_on = [aws_lambda_permission.this]
}

# --- Load balancers -----------------------------------------------------------------------------------

resource "aws_lb" "this" {
  for_each = var.load_balancers

  region = var.region
  tags   = merge(var.tags, each.value.tags)

  name               = each.key
  load_balancer_type = each.value.load_balancer_type

  # A Gateway Load Balancer is always inside the VPC and has no scheme to choose.
  internal = each.value.load_balancer_type == "gateway" ? null : each.value.internal

  # The provider takes subnets or subnet_mapping, never both.
  subnets         = length(each.value.subnet_mappings) > 0 ? null : each.value.subnets
  security_groups = length(each.value.security_groups) > 0 ? each.value.security_groups : null

  ip_address_type                        = each.value.ip_address_type
  customer_owned_ipv4_pool               = each.value.customer_owned_ipv4_pool
  secondary_ips_auto_assigned_per_subnet = each.value.secondary_ips_auto_assigned_per_subnet
  enable_prefix_for_ipv6_source_nat      = each.value.enable_prefix_for_ipv6_source_nat

  enable_deletion_protection       = each.value.enable_deletion_protection
  enable_cross_zone_load_balancing = coalesce(each.value.enable_cross_zone_load_balancing, each.value.load_balancer_type == "application")
  enable_zonal_shift               = each.value.enable_zonal_shift

  drop_invalid_header_fields                  = each.value.drop_invalid_header_fields
  desync_mitigation_mode                      = each.value.desync_mitigation_mode
  enable_http2                                = each.value.enable_http2
  idle_timeout                                = each.value.idle_timeout
  client_keep_alive                           = each.value.client_keep_alive
  preserve_host_header                        = each.value.preserve_host_header
  xff_header_processing_mode                  = each.value.xff_header_processing_mode
  enable_xff_client_port                      = each.value.enable_xff_client_port
  enable_tls_version_and_cipher_suite_headers = each.value.enable_tls_version_and_cipher_suite_headers
  enable_waf_fail_open                        = each.value.enable_waf_fail_open

  dns_record_client_routing_policy                             = each.value.dns_record_client_routing_policy
  enforce_security_group_inbound_rules_on_private_link_traffic = each.value.enforce_security_group_inbound_rules_on_private_link_traffic

  dynamic "subnet_mapping" {
    for_each = each.value.subnet_mappings

    content {
      subnet_id            = subnet_mapping.value.subnet_id
      allocation_id        = subnet_mapping.value.allocation_id
      private_ipv4_address = subnet_mapping.value.private_ipv4_address
      ipv6_address         = subnet_mapping.value.ipv6_address
    }
  }

  dynamic "access_logs" {
    for_each = each.value.access_logs == null ? [] : [each.value.access_logs]

    content {
      bucket  = access_logs.value.bucket
      prefix  = access_logs.value.prefix
      enabled = access_logs.value.enabled
    }
  }

  dynamic "connection_logs" {
    for_each = each.value.connection_logs == null ? [] : [each.value.connection_logs]

    content {
      bucket  = connection_logs.value.bucket
      prefix  = connection_logs.value.prefix
      enabled = connection_logs.value.enabled
    }
  }

  dynamic "health_check_logs" {
    for_each = each.value.health_check_logs == null ? [] : [each.value.health_check_logs]

    content {
      bucket  = health_check_logs.value.bucket
      prefix  = health_check_logs.value.prefix
      enabled = health_check_logs.value.enabled
    }
  }

  dynamic "ipam_pools" {
    for_each = each.value.ipam_pools == null ? [] : [each.value.ipam_pools]

    content {
      ipv4_ipam_pool_id = ipam_pools.value.ipv4_ipam_pool_id
    }
  }

  dynamic "minimum_load_balancer_capacity" {
    for_each = each.value.minimum_load_balancer_capacity == null ? [] : [each.value.minimum_load_balancer_capacity]

    content {
      capacity_units = minimum_load_balancer_capacity.value.capacity_units
    }
  }

  timeouts {
    create = each.value.timeouts.create
    update = each.value.timeouts.update
    delete = each.value.timeouts.delete
  }

  # AWS refuses a log bucket whose policy does not let it write yet.
  depends_on = [var.wait_for]
}

# A listener and a rule have no name in AWS, so the key of each is its Name tag.
resource "aws_lb_listener" "this" {
  for_each = local.listeners

  region = var.region
  tags   = merge(var.tags, { Name = each.value.name }, each.value.tags)

  load_balancer_arn = aws_lb.this[each.value.load_balancer].arn
  port              = each.value.port
  protocol          = each.value.protocol

  # AWS falls back to a policy that takes TLS 1.0 when none is given.
  ssl_policy               = each.value.ssl_policy == null && try(contains(["HTTPS", "TLS"], each.value.protocol), false) ? local.default_ssl_policy : each.value.ssl_policy
  certificate_arn          = each.value.certificate_arn
  alpn_policy              = each.value.alpn_policy
  tcp_idle_timeout_seconds = each.value.tcp_idle_timeout_seconds

  routing_http_request_x_amzn_mtls_clientcert_header_name               = lookup(each.value.request_header_names, "X-Amzn-Mtls-Clientcert", null)
  routing_http_request_x_amzn_mtls_clientcert_issuer_header_name        = lookup(each.value.request_header_names, "X-Amzn-Mtls-Clientcert-Issuer", null)
  routing_http_request_x_amzn_mtls_clientcert_leaf_header_name          = lookup(each.value.request_header_names, "X-Amzn-Mtls-Clientcert-Leaf", null)
  routing_http_request_x_amzn_mtls_clientcert_serial_number_header_name = lookup(each.value.request_header_names, "X-Amzn-Mtls-Clientcert-Serial-Number", null)
  routing_http_request_x_amzn_mtls_clientcert_subject_header_name       = lookup(each.value.request_header_names, "X-Amzn-Mtls-Clientcert-Subject", null)
  routing_http_request_x_amzn_mtls_clientcert_validity_header_name      = lookup(each.value.request_header_names, "X-Amzn-Mtls-Clientcert-Validity", null)
  routing_http_request_x_amzn_tls_cipher_suite_header_name              = lookup(each.value.request_header_names, "X-Amzn-Tls-Cipher-Suite", null)
  routing_http_request_x_amzn_tls_version_header_name                   = lookup(each.value.request_header_names, "X-Amzn-Tls-Version", null)

  routing_http_response_server_enabled                                = each.value.server_header_enabled
  routing_http_response_strict_transport_security_header_value        = lookup(each.value.response_headers, "Strict-Transport-Security", null)
  routing_http_response_content_security_policy_header_value          = lookup(each.value.response_headers, "Content-Security-Policy", null)
  routing_http_response_x_content_type_options_header_value           = lookup(each.value.response_headers, "X-Content-Type-Options", null)
  routing_http_response_x_frame_options_header_value                  = lookup(each.value.response_headers, "X-Frame-Options", null)
  routing_http_response_access_control_allow_origin_header_value      = lookup(each.value.response_headers, "Access-Control-Allow-Origin", null)
  routing_http_response_access_control_allow_methods_header_value     = lookup(each.value.response_headers, "Access-Control-Allow-Methods", null)
  routing_http_response_access_control_allow_headers_header_value     = lookup(each.value.response_headers, "Access-Control-Allow-Headers", null)
  routing_http_response_access_control_allow_credentials_header_value = lookup(each.value.response_headers, "Access-Control-Allow-Credentials", null)
  routing_http_response_access_control_expose_headers_header_value    = lookup(each.value.response_headers, "Access-Control-Expose-Headers", null)
  routing_http_response_access_control_max_age_header_value           = lookup(each.value.response_headers, "Access-Control-Max-Age", null)

  # The provider refuses the other three unless the mode is verify.
  dynamic "mutual_authentication" {
    for_each = each.value.mutual_authentication == null ? [] : [each.value.mutual_authentication]

    content {
      mode                             = mutual_authentication.value.mode
      trust_store_arn                  = mutual_authentication.value.trust_store_arn
      ignore_client_certificate_expiry = mutual_authentication.value.ignore_client_certificate_expiry
      advertise_trust_store_ca_names   = mutual_authentication.value.advertise_trust_store_ca_names
    }
  }

  dynamic "default_action" {
    for_each = local.actions[each.key]

    content {
      type             = default_action.value
      order            = length(local.actions[each.key]) > 1 ? default_action.key + 1 : null
      target_group_arn = default_action.value == "forward" ? local.forwards[each.key].target_group_arn : null

      dynamic "forward" {
        for_each = default_action.value == "forward" ? local.forwards[each.key].blocks : []

        content {
          dynamic "target_group" {
            for_each = forward.value.target_groups

            content {
              arn    = target_group.value.arn
              weight = target_group.value.weight
            }
          }

          dynamic "stickiness" {
            for_each = forward.value.stickiness == null ? [] : [forward.value.stickiness]

            content {
              duration = stickiness.value.duration
              enabled  = stickiness.value.enabled
            }
          }
        }
      }

      dynamic "redirect" {
        for_each = default_action.value == "redirect" ? [each.value.redirect] : []

        content {
          protocol    = redirect.value.protocol
          host        = redirect.value.host
          port        = redirect.value.port
          path        = redirect.value.path
          query       = redirect.value.query
          status_code = redirect.value.status_code
        }
      }

      dynamic "fixed_response" {
        for_each = default_action.value == "fixed-response" ? [each.value.fixed_response] : []

        content {
          status_code  = fixed_response.value.status_code
          content_type = fixed_response.value.content_type
          message_body = fixed_response.value.message_body
        }
      }

      dynamic "authenticate_cognito" {
        for_each = default_action.value == "authenticate-cognito" ? [each.value.authenticate_cognito] : []

        content {
          user_pool_arn                       = authenticate_cognito.value.user_pool_arn
          user_pool_client_id                 = authenticate_cognito.value.user_pool_client_id
          user_pool_domain                    = authenticate_cognito.value.user_pool_domain
          on_unauthenticated_request          = authenticate_cognito.value.on_unauthenticated_request
          scope                               = authenticate_cognito.value.scope
          session_cookie_name                 = authenticate_cognito.value.session_cookie_name
          session_timeout                     = authenticate_cognito.value.session_timeout
          authentication_request_extra_params = authenticate_cognito.value.authentication_request_extra_params
        }
      }

      dynamic "authenticate_oidc" {
        for_each = default_action.value == "authenticate-oidc" ? [each.value.authenticate_oidc] : []

        content {
          issuer                              = authenticate_oidc.value.issuer
          authorization_endpoint              = authenticate_oidc.value.authorization_endpoint
          token_endpoint                      = authenticate_oidc.value.token_endpoint
          user_info_endpoint                  = authenticate_oidc.value.user_info_endpoint
          client_id                           = authenticate_oidc.value.client_id
          client_secret                       = authenticate_oidc.value.client_secret
          on_unauthenticated_request          = authenticate_oidc.value.on_unauthenticated_request
          scope                               = authenticate_oidc.value.scope
          session_cookie_name                 = authenticate_oidc.value.session_cookie_name
          session_timeout                     = authenticate_oidc.value.session_timeout
          authentication_request_extra_params = authenticate_oidc.value.authentication_request_extra_params
        }
      }

      dynamic "jwt_validation" {
        for_each = default_action.value == "jwt-validation" ? [each.value.jwt_validation] : []

        content {
          issuer        = jwt_validation.value.issuer
          jwks_endpoint = jwt_validation.value.jwks_endpoint

          dynamic "additional_claim" {
            for_each = jwt_validation.value.additional_claims

            content {
              name   = additional_claim.key
              format = additional_claim.value.format
              values = additional_claim.value.values
            }
          }
        }
      }
    }
  }

  timeouts {
    create = each.value.timeouts.create
    update = each.value.timeouts.update
  }
}

resource "aws_lb_listener_certificate" "this" {
  for_each = local.additional_certificates

  region = var.region

  listener_arn    = aws_lb_listener.this[each.value.listener].arn
  certificate_arn = each.value.certificate_arn
}

resource "aws_lb_listener_rule" "this" {
  for_each = local.rules

  region = var.region
  tags   = merge(var.tags, { Name = each.value.name }, each.value.tags)

  listener_arn = aws_lb_listener.this[each.value.listener].arn
  priority     = each.value.priority

  dynamic "condition" {
    for_each = each.value.conditions

    content {
      dynamic "host_header" {
        for_each = condition.value.host_header == null ? [] : [condition.value.host_header]

        content {
          values       = host_header.value.values
          regex_values = host_header.value.regex_values
        }
      }

      dynamic "path_pattern" {
        for_each = condition.value.path_pattern == null ? [] : [condition.value.path_pattern]

        content {
          values       = path_pattern.value.values
          regex_values = path_pattern.value.regex_values
        }
      }

      dynamic "http_header" {
        for_each = condition.value.http_header == null ? [] : [condition.value.http_header]

        content {
          http_header_name = http_header.value.http_header_name
          values           = http_header.value.values
          regex_values     = http_header.value.regex_values
        }
      }

      dynamic "http_request_method" {
        for_each = condition.value.http_request_method == null ? [] : [condition.value.http_request_method]

        content {
          values = http_request_method.value.values
        }
      }

      dynamic "query_string" {
        for_each = condition.value.query_string == null ? [] : condition.value.query_string

        content {
          key   = query_string.value.key
          value = query_string.value.value
        }
      }

      dynamic "source_ip" {
        for_each = condition.value.source_ip == null ? [] : [condition.value.source_ip]

        content {
          values          = source_ip.value.values
          ip_address_type = source_ip.value.ip_address_type
        }
      }
    }
  }

  dynamic "action" {
    for_each = local.actions[each.key]

    content {
      type             = action.value
      order            = length(local.actions[each.key]) > 1 ? action.key + 1 : null
      target_group_arn = action.value == "forward" ? local.forwards[each.key].target_group_arn : null

      dynamic "forward" {
        for_each = action.value == "forward" ? local.forwards[each.key].blocks : []

        content {
          dynamic "target_group" {
            for_each = forward.value.target_groups

            content {
              arn    = target_group.value.arn
              weight = target_group.value.weight
            }
          }

          dynamic "stickiness" {
            for_each = forward.value.stickiness == null ? [] : [forward.value.stickiness]

            content {
              duration = stickiness.value.duration
              enabled  = stickiness.value.enabled
            }
          }
        }
      }

      dynamic "redirect" {
        for_each = action.value == "redirect" ? [each.value.redirect] : []

        content {
          protocol    = redirect.value.protocol
          host        = redirect.value.host
          port        = redirect.value.port
          path        = redirect.value.path
          query       = redirect.value.query
          status_code = redirect.value.status_code
        }
      }

      dynamic "fixed_response" {
        for_each = action.value == "fixed-response" ? [each.value.fixed_response] : []

        content {
          status_code  = fixed_response.value.status_code
          content_type = fixed_response.value.content_type
          message_body = fixed_response.value.message_body
        }
      }

      dynamic "authenticate_cognito" {
        for_each = action.value == "authenticate-cognito" ? [each.value.authenticate_cognito] : []

        content {
          user_pool_arn                       = authenticate_cognito.value.user_pool_arn
          user_pool_client_id                 = authenticate_cognito.value.user_pool_client_id
          user_pool_domain                    = authenticate_cognito.value.user_pool_domain
          on_unauthenticated_request          = authenticate_cognito.value.on_unauthenticated_request
          scope                               = authenticate_cognito.value.scope
          session_cookie_name                 = authenticate_cognito.value.session_cookie_name
          session_timeout                     = authenticate_cognito.value.session_timeout
          authentication_request_extra_params = authenticate_cognito.value.authentication_request_extra_params
        }
      }

      dynamic "authenticate_oidc" {
        for_each = action.value == "authenticate-oidc" ? [each.value.authenticate_oidc] : []

        content {
          issuer                              = authenticate_oidc.value.issuer
          authorization_endpoint              = authenticate_oidc.value.authorization_endpoint
          token_endpoint                      = authenticate_oidc.value.token_endpoint
          user_info_endpoint                  = authenticate_oidc.value.user_info_endpoint
          client_id                           = authenticate_oidc.value.client_id
          client_secret                       = authenticate_oidc.value.client_secret
          on_unauthenticated_request          = authenticate_oidc.value.on_unauthenticated_request
          scope                               = authenticate_oidc.value.scope
          session_cookie_name                 = authenticate_oidc.value.session_cookie_name
          session_timeout                     = authenticate_oidc.value.session_timeout
          authentication_request_extra_params = authenticate_oidc.value.authentication_request_extra_params
        }
      }

      dynamic "jwt_validation" {
        for_each = action.value == "jwt-validation" ? [each.value.jwt_validation] : []

        content {
          issuer        = jwt_validation.value.issuer
          jwks_endpoint = jwt_validation.value.jwks_endpoint

          dynamic "additional_claim" {
            for_each = jwt_validation.value.additional_claims

            content {
              name   = additional_claim.key
              format = additional_claim.value.format
              values = additional_claim.value.values
            }
          }
        }
      }
    }
  }

  dynamic "transform" {
    for_each = {
      for type, rewrite in { "host-header-rewrite" = each.value.host_header_rewrite, "url-rewrite" = each.value.url_rewrite } : type => rewrite if rewrite != null
    }

    content {
      type = transform.key

      dynamic "host_header_rewrite_config" {
        for_each = transform.key == "host-header-rewrite" ? [transform.value] : []

        content {
          rewrite {
            regex   = host_header_rewrite_config.value.regex
            replace = host_header_rewrite_config.value.replace
          }
        }
      }

      dynamic "url_rewrite_config" {
        for_each = transform.key == "url-rewrite" ? [transform.value] : []

        content {
          rewrite {
            regex   = url_rewrite_config.value.regex
            replace = url_rewrite_config.value.replace
          }
        }
      }
    }
  }
}
