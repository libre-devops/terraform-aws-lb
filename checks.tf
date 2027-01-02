# check blocks run after every plan and apply and emit a warning (without blocking) when an
# invariant is violated. They are the place to enforce module-wide consistency.

# The module does nothing without at least one load balancer.
check "has_load_balancers" {
  assert {
    condition     = length(var.load_balancers) > 0
    error_message = "No load_balancers were supplied, so nothing sends traffic to anything."
  }
}

# Whoever has its address can reach it, and what is behind it.
check "load_balancers_are_internal" {
  assert {
    condition     = alltrue([for lb in values(var.load_balancers) : lb.internal || lb.load_balancer_type == "gateway"])
    error_message = "A load balancer has internal = false, so it has public addresses. Fine for a service that is meant to be public."
  }
}

# A redirect to HTTPS is the one use of plain HTTP that sends nothing on. UDP and TCP go through as
# they came. TCP is all that AWS takes in front of an application load balancer, whose own listener says
# whether it is TLS, so that is left out.
# https://docs.aws.amazon.com/elasticloadbalancing/latest/network/application-load-balancer-target.html
check "listeners_use_tls" {
  assert {
    condition = alltrue([
      for l in values(local.listeners) : l.protocol == null ? true : !contains(["TCP", "UDP", "TCP_UDP"], l.protocol) && (l.protocol != "HTTP" || try(l.redirect.protocol, "") == "HTTPS")
      if try(var.target_groups[l.forward.target_group].target_type, "") != "alb"
    ])
    error_message = "A listener takes plain HTTP and does not redirect to HTTPS, or takes TCP or UDP and does not know whether the traffic is encrypted. Fine for a protocol that has TLS of its own, or none."
  }
}

# The name of a policy has the oldest TLS it takes: TLS13-1-2 is 1.3 down to 1.2. The three with no
# version in the name (2015-05, 2016-08 and FS-2018-06) go down to 1.0.
check "tls_policies_are_current" {
  assert {
    condition = alltrue([
      for l in values(local.listeners) : l.ssl_policy == null ? true : can(regex("^ELBSecurityPolicy-(TLS13|TLS|FS)-1-[23]-", l.ssl_policy))
    ])
    error_message = "The ssl_policy of a listener takes TLS 1.0 or 1.1, which are no longer safe. Leave it out for the module's default, or take one with 1-2 or 1-3 in its name."
  }
}

# A header with a name that is not valid HTTP can be read one way here and another way by the target.
check "invalid_headers_are_dropped" {
  assert {
    condition     = alltrue([for lb in values(var.load_balancers) : lb.drop_invalid_header_fields if lb.load_balancer_type == "application"])
    error_message = "An application load balancer has drop_invalid_header_fields = false, so headers that are not valid HTTP reach the targets."
  }
}

# Without them nobody can say who called, or what for. AWS logs only the TLS listeners of a network load
# balancer, so one that has none has nothing to log.
# https://docs.aws.amazon.com/elasticloadbalancing/latest/network/enable-access-logs.html
check "access_logs_are_on" {
  assert {
    condition = alltrue([
      for lb in values(var.load_balancers) : try(lb.access_logs.enabled, false)
      if lb.load_balancer_type == "application" || lb.load_balancer_type == "network" && anytrue([for l in values(lb.listeners) : coalesce(l.protocol, "TLS") == "TLS"])
    ])
    error_message = "A load balancer has no access_logs, so there is no record of its requests. Give it a bucket whose policy has the statements of the output log_bucket_policy_statements."
  }
}

# The only setting that stops a delete.
check "deletion_protection_is_on" {
  assert {
    condition     = alltrue([for lb in values(var.load_balancers) : lb.enable_deletion_protection])
    error_message = "A load balancer has enable_deletion_protection = false, so one call deletes it and its DNS name. Fine for something that is built to be destroyed."
  }
}

# It has to be there from the start: one cannot be added to a network load balancer that was created
# without any.
check "network_load_balancers_have_security_groups" {
  assert {
    condition     = alltrue([for lb in values(var.load_balancers) : length(lb.security_groups) > 0 if lb.load_balancer_type == "network"])
    error_message = "A network load balancer has no security_groups, so it lets every client through, and one cannot be added later without a new load balancer."
  }
}

# AWS does not register a function that the group may not invoke, which stops an apply halfway. Terraform
# cannot see a permission that was made elsewhere.
check "lambda_targets_may_be_invoked" {
  assert {
    condition     = length(local.lambda_groups_without_permission) == 0
    error_message = "The target of these groups is a Lambda function that the module gives no permission for: ${join(", ", local.lambda_groups_without_permission)}. Set lambda_permission = true on each. Fine when the permission is made elsewhere."
  }
}

locals {
  lambda_groups_without_permission = [
    for name, group in var.target_groups : name if group.target_type == "lambda" && length(group.targets) > 0 && !group.lambda_permission
  ]
}
