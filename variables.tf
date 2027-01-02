variable "load_balancers" {
  description = <<-EOT
    Load balancers to create, keyed by name. A name is 1 to 32 letters, digits and hyphens, does not
    begin or end with a hyphen, and does not begin with internal-. It is unique in an account and
    Region. listeners is a map keyed by a name of your own, which is the listener's Name tag, and so
    are the rules in each listener. The outputs about them are keyed `<load balancer>/<listener>` and
    `<load balancer>/<listener>/<rule>`.

    Secure defaults, each of which can be changed for a load balancer:
    - internal = true, so it has private addresses only. False gives it public ones.
    - A listener takes HTTPS on port 443 (TLS on a network load balancer), and ssl_policy is one that
      takes TLS 1.3 and 1.2 and nothing older.
    - redirect_http_to_https = true: an application load balancer with an HTTPS listener on 443 also
      gets a listener on port 80, http-redirect, that only sends the client to HTTPS with a 301.
      False leaves port 80 closed, or free for a listener of your own.
    - drop_invalid_header_fields = true: a header whose name is not made of letters, digits and
      hyphens is taken out before the request goes on.
    - desync_mitigation_mode = defensive, which refuses the requests most likely to be read one way
      here and another way by the target. strictest refuses every request that breaks the HTTP rules.

    load_balancer_type is application (the default), network or gateway. An application load balancer
    needs subnets in two Availability Zones (or one on an Outpost, with customer_owned_ipv4_pool) and
    at least one security group. The other two take one subnet or more. Give a network load balancer a
    security group as well: one that was created without any cannot be given one later, and lets every
    client through. A gateway load balancer takes no security groups, and internal does nothing on it.

    subnets is a list of subnet ids, by reference. subnet_mappings, a map keyed by a name of your own,
    is for a subnet with an address of its own: allocation_id (the Elastic IP address of a public
    network load balancer), private_ipv4_address or ipv6_address. Give one or the other.

    LISTENERS: port and protocol have the defaults above. A listener on HTTPS or TLS needs
    certificate_arn, and additional_certificate_arns, a map keyed by a name of your own, adds
    certificates for other host names. A gateway listener takes neither a port nor a protocol.
    mutual_authentication asks clients for a certificate. response_headers sets headers of the
    response, such as { "Strict-Transport-Security" = "max-age=31536000" }, server_header_enabled =
    false takes the Server header out, and request_header_names renames the X-Amzn-Mtls- and
    X-Amzn-Tls- headers that go to the target. The provider can change a header but not take it away
    again: one that is taken out of the map stays on the listener.

    ACTIONS: a listener (for what no rule matches) and a rule have exactly one of:
    - forward: target_group is the key of one of target_groups, and target_group_arn is a group made
      elsewhere. target_groups is a list of up to five of them, each with a weight (1), and stickiness
      keeps a client on the group it was sent to for duration seconds.
    - redirect: to HTTPS on 443 with the host, path and query of the request, unless you change one.
      A redirect to the address the request came to is a loop, which AWS refuses.
    - fixed_response: status_code, content_type (text/plain) and message_body.
    On an HTTPS listener one of authenticate_cognito, authenticate_oidc and jwt_validation can stand
    beside it, and runs first. The client_secret of authenticate_oidc is kept in Terraform state.

    RULES: priority is 1 to 50000, and the lowest is tried first. conditions is a list, and all of
    them have to match. Each has exactly one of host_header, path_pattern, http_header (these three
    with values or regex_values), http_request_method, query_string (a list of key and value) and
    source_ip. host_header_rewrite and url_rewrite change the request with a regex and a replace. On a
    network load balancer a rule takes only a source_ip condition with an ip_address_type and a
    forward action, and the load balancer has to be dualstack.

    LOGS: access_logs, connection_logs and health_check_logs each take the name of an S3 bucket and a
    prefix. A network load balancer has the first only. The bucket is yours, and the output
    log_bucket_policy_statements is what its policy needs. For a bucket made in the same apply give its
    plain name here, and its policy in wait_for. To turn logs off again set enabled = false: taking the
    block out leaves them on.

    enable_cross_zone_load_balancing is true for an application load balancer, where it cannot be
    turned off, and false for the other two. enable_deletion_protection = true stops a delete until it
    is set back to false. The other arguments have AWS's own defaults. tags are added to the module's
    tags, and a listener or a rule does not take its load balancer's. timeouts sets the timeouts of a
    load balancer or a listener; each key left unset uses the provider's default.
  EOT
  type = map(object({
    load_balancer_type = optional(string, "application")
    internal           = optional(bool, true)

    subnets = optional(list(string), [])
    subnet_mappings = optional(map(object({
      subnet_id            = string
      allocation_id        = optional(string)
      private_ipv4_address = optional(string)
      ipv6_address         = optional(string)
    })), {})
    security_groups = optional(list(string), [])

    ip_address_type                        = optional(string, "ipv4")
    customer_owned_ipv4_pool               = optional(string)
    secondary_ips_auto_assigned_per_subnet = optional(number)
    enable_prefix_for_ipv6_source_nat      = optional(string)
    ipam_pools = optional(object({
      ipv4_ipam_pool_id = string
    }))

    enable_deletion_protection       = optional(bool, false)
    enable_cross_zone_load_balancing = optional(bool)
    enable_zonal_shift               = optional(bool, false)
    minimum_load_balancer_capacity = optional(object({
      capacity_units = number
    }))

    # Application load balancers only.
    redirect_http_to_https                      = optional(bool, true)
    drop_invalid_header_fields                  = optional(bool, true)
    desync_mitigation_mode                      = optional(string, "defensive")
    enable_http2                                = optional(bool, true)
    idle_timeout                                = optional(number, 60)
    client_keep_alive                           = optional(number, 3600)
    preserve_host_header                        = optional(bool, false)
    xff_header_processing_mode                  = optional(string, "append")
    enable_xff_client_port                      = optional(bool, false)
    enable_tls_version_and_cipher_suite_headers = optional(bool, false)
    enable_waf_fail_open                        = optional(bool, false)

    # Network load balancers only.
    dns_record_client_routing_policy                             = optional(string, "any_availability_zone")
    enforce_security_group_inbound_rules_on_private_link_traffic = optional(string)

    access_logs = optional(object({
      bucket  = string
      prefix  = optional(string)
      enabled = optional(bool, true)
    }))
    connection_logs = optional(object({
      bucket  = string
      prefix  = optional(string)
      enabled = optional(bool, true)
    }))
    health_check_logs = optional(object({
      bucket  = string
      prefix  = optional(string)
      enabled = optional(bool, true)
    }))

    listeners = optional(map(object({
      port     = optional(number)
      protocol = optional(string)

      ssl_policy                  = optional(string)
      certificate_arn             = optional(string)
      additional_certificate_arns = optional(map(string), {})
      alpn_policy                 = optional(string)
      tcp_idle_timeout_seconds    = optional(number)
      mutual_authentication = optional(object({
        mode                             = string
        trust_store_arn                  = optional(string)
        ignore_client_certificate_expiry = optional(bool)
        advertise_trust_store_ca_names   = optional(string)
      }))

      request_header_names  = optional(map(string), {})
      response_headers      = optional(map(string), {})
      server_header_enabled = optional(bool)

      forward = optional(object({
        target_group     = optional(string)
        target_group_arn = optional(string)
        target_groups = optional(list(object({
          target_group     = optional(string)
          target_group_arn = optional(string)
          weight           = optional(number, 1)
        })), [])
        stickiness = optional(object({
          duration = number
          enabled  = optional(bool, true)
        }))
      }))
      redirect = optional(object({
        protocol    = optional(string, "HTTPS")
        host        = optional(string, "#{host}")
        port        = optional(string, "443")
        path        = optional(string, "/#{path}")
        query       = optional(string, "#{query}")
        status_code = optional(string, "HTTP_301")
      }))
      fixed_response = optional(object({
        status_code  = string
        content_type = optional(string, "text/plain")
        message_body = optional(string)
      }))

      authenticate_cognito = optional(object({
        user_pool_arn                       = string
        user_pool_client_id                 = string
        user_pool_domain                    = string
        on_unauthenticated_request          = optional(string, "authenticate")
        scope                               = optional(string, "openid")
        session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")
        session_timeout                     = optional(number, 604800)
        authentication_request_extra_params = optional(map(string), {})
      }))
      authenticate_oidc = optional(object({
        issuer                              = string
        authorization_endpoint              = string
        token_endpoint                      = string
        user_info_endpoint                  = string
        client_id                           = string
        client_secret                       = string
        on_unauthenticated_request          = optional(string, "authenticate")
        scope                               = optional(string, "openid")
        session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")
        session_timeout                     = optional(number, 604800)
        authentication_request_extra_params = optional(map(string), {})
      }))
      # additional_claims is keyed by the name of the claim.
      jwt_validation = optional(object({
        issuer        = string
        jwks_endpoint = string
        additional_claims = optional(map(object({
          format = string
          values = list(string)
        })), {})
      }))

      rules = optional(map(object({
        priority = number

        conditions = list(object({
          host_header = optional(object({
            values       = optional(list(string))
            regex_values = optional(list(string))
          }))
          path_pattern = optional(object({
            values       = optional(list(string))
            regex_values = optional(list(string))
          }))
          http_header = optional(object({
            http_header_name = string
            values           = optional(list(string))
            regex_values     = optional(list(string))
          }))
          http_request_method = optional(object({
            values = list(string)
          }))
          query_string = optional(list(object({
            key   = optional(string)
            value = string
          })))
          source_ip = optional(object({
            values          = optional(list(string))
            ip_address_type = optional(string)
          }))
        }))

        # The same actions as a listener.
        forward = optional(object({
          target_group     = optional(string)
          target_group_arn = optional(string)
          target_groups = optional(list(object({
            target_group     = optional(string)
            target_group_arn = optional(string)
            weight           = optional(number, 1)
          })), [])
          stickiness = optional(object({
            duration = number
            enabled  = optional(bool, true)
          }))
        }))
        redirect = optional(object({
          protocol    = optional(string, "HTTPS")
          host        = optional(string, "#{host}")
          port        = optional(string, "443")
          path        = optional(string, "/#{path}")
          query       = optional(string, "#{query}")
          status_code = optional(string, "HTTP_301")
        }))
        fixed_response = optional(object({
          status_code  = string
          content_type = optional(string, "text/plain")
          message_body = optional(string)
        }))

        authenticate_cognito = optional(object({
          user_pool_arn                       = string
          user_pool_client_id                 = string
          user_pool_domain                    = string
          on_unauthenticated_request          = optional(string, "authenticate")
          scope                               = optional(string, "openid")
          session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")
          session_timeout                     = optional(number, 604800)
          authentication_request_extra_params = optional(map(string), {})
        }))
        authenticate_oidc = optional(object({
          issuer                              = string
          authorization_endpoint              = string
          token_endpoint                      = string
          user_info_endpoint                  = string
          client_id                           = string
          client_secret                       = string
          on_unauthenticated_request          = optional(string, "authenticate")
          scope                               = optional(string, "openid")
          session_cookie_name                 = optional(string, "AWSELBAuthSessionCookie")
          session_timeout                     = optional(number, 604800)
          authentication_request_extra_params = optional(map(string), {})
        }))
        jwt_validation = optional(object({
          issuer        = string
          jwks_endpoint = string
          additional_claims = optional(map(object({
            format = string
            values = list(string)
          })), {})
        }))

        host_header_rewrite = optional(object({
          regex   = string
          replace = string
        }))
        url_rewrite = optional(object({
          regex   = string
          replace = string
        }))

        tags = optional(map(string), {})
      })), {})

      tags = optional(map(string), {})

      timeouts = optional(object({
        create = optional(string)
        update = optional(string)
      }), {})
    })), {})

    tags = optional(map(string), {})

    timeouts = optional(object({
      create = optional(string)
      update = optional(string)
      delete = optional(string)
    }), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for name in keys(var.load_balancers) : can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,30}[a-zA-Z0-9])?$", name)) && !startswith(name, "internal-")])
    error_message = "A load balancer's name must be 1 to 32 letters, digits and hyphens, must not begin or end with a hyphen, and must not begin with internal-."
  }

  validation {
    condition     = alltrue([for lb in values(var.load_balancers) : contains(["application", "network", "gateway"], lb.load_balancer_type)])
    error_message = "load_balancer_type must be application, network or gateway."
  }

  validation {
    condition     = alltrue([for lb in values(var.load_balancers) : (length(lb.subnets) > 0) != (length(lb.subnet_mappings) > 0)])
    error_message = "A load balancer needs subnets or subnet_mappings, and not both."
  }

  # On an Outpost, where the addresses come from a customer-owned pool, there is only one subnet.
  validation {
    condition = alltrue([
      for lb in values(var.load_balancers) : lb.load_balancer_type != "application" || lb.customer_owned_ipv4_pool != null || length(lb.subnets) + length(lb.subnet_mappings) >= 2
    ])
    error_message = "An application load balancer needs at least two subnets, each in an Availability Zone of its own."
  }

  validation {
    condition     = alltrue([for lb in values(var.load_balancers) : lb.load_balancer_type != "application" || length(lb.security_groups) > 0])
    error_message = "An application load balancer needs security_groups. They decide who reaches it."
  }

  validation {
    condition     = alltrue([for lb in values(var.load_balancers) : lb.load_balancer_type != "gateway" || length(lb.security_groups) == 0])
    error_message = "A gateway load balancer takes no security_groups."
  }

  validation {
    condition     = alltrue([for lb in values(var.load_balancers) : lb.load_balancer_type != "application" || lb.enable_cross_zone_load_balancing != false])
    error_message = "Cross-zone load balancing cannot be turned off for an application load balancer. Set load_balancing_cross_zone_enabled = \"false\" on the target group instead."
  }

  validation {
    condition     = alltrue([for lb in values(var.load_balancers) : lb.idle_timeout >= 1 && lb.idle_timeout <= 4000 && lb.client_keep_alive >= 60 && lb.client_keep_alive <= 604800])
    error_message = "idle_timeout must be 1 to 4000 seconds, and client_keep_alive 60 to 604800 seconds."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [for logs in [lb.access_logs, lb.connection_logs, lb.health_check_logs] : !strcontains(logs.prefix, "AWSLogs") if try(logs.prefix, null) != null]
    ]))
    error_message = "The prefix of a log must not have AWSLogs in it: AWS adds that part of the path itself."
  }

  # Listeners.
  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for listener, l in lb.listeners : [for name in concat([listener], keys(l.rules), keys(l.additional_certificate_arns)) : name != "" && !strcontains(name, "/")]
      ]
    ]))
    error_message = "The name of a listener, a rule or an additional certificate must not be empty or have a slash in it: the outputs are keyed \"<load balancer>/<listener>/<rule>\"."
  }

  validation {
    condition     = alltrue([for lb in values(var.load_balancers) : !contains(keys(lb.listeners), "http-redirect")])
    error_message = "http-redirect is the name of the listener that redirect_http_to_https = true adds, so a listener of your own cannot have it."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : l.protocol == null ? true : contains({
          application = ["HTTP", "HTTPS"]
          network     = ["TCP", "TLS", "UDP", "TCP_UDP", "QUIC", "TCP_QUIC"]
        }[lb.load_balancer_type], l.protocol) if contains(["application", "network"], lb.load_balancer_type)
      ]
    ]))
    error_message = "A listener's protocol must be HTTP or HTTPS on an application load balancer, and TCP, TLS, UDP, TCP_UDP, QUIC or TCP_QUIC on a network load balancer."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [for l in values(lb.listeners) : l.port == null && l.protocol == null] if lb.load_balancer_type == "gateway"
    ]))
    error_message = "A listener on a gateway load balancer takes no port and no protocol: it answers on every one."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [for l in values(lb.listeners) : l.port == null ? true : l.port >= 1 && l.port <= 65535 && floor(l.port) == l.port]
    ]))
    error_message = "A listener's port must be a whole number from 1 to 65535."
  }

  validation {
    condition = alltrue([
      for lb in values(var.load_balancers) : length(distinct([for l in values(lb.listeners) : coalesce(l.port, 443)])) == length(lb.listeners) if lb.load_balancer_type != "gateway"
    ])
    error_message = "Two listeners of a load balancer have the same port. A listener without a port is on 443."
  }

  validation {
    condition = alltrue([
      for lb in values(var.load_balancers) : !(
        lb.load_balancer_type == "application" && lb.redirect_http_to_https &&
        anytrue([for l in values(lb.listeners) : coalesce(l.protocol, "HTTPS") == "HTTPS" && coalesce(l.port, 443) == 443]) &&
        anytrue([for l in values(lb.listeners) : l.port == 80])
      )
    ])
    error_message = "Port 80 is taken by the listener that redirects to HTTPS. Set redirect_http_to_https = false to have a listener of your own on it."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : l.certificate_arn != null if contains(["HTTPS", "TLS"], coalesce(l.protocol, "TLS")) && lb.load_balancer_type != "gateway"
      ]
    ]))
    error_message = "A listener on HTTPS or TLS needs a certificate_arn. HTTPS is the default on an application load balancer, and TLS on a network load balancer."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : l.mutual_authentication == null ? true : (
          contains(["off", "passthrough", "verify"], l.mutual_authentication.mode) && (l.mutual_authentication.mode == "verify") == (l.mutual_authentication.trust_store_arn != null)
        )
      ]
    ]))
    error_message = "The mode of mutual_authentication must be off, passthrough or verify. verify needs a trust_store_arn, and the other two take none."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for header in keys(l.response_headers) : contains([
            "Access-Control-Allow-Credentials", "Access-Control-Allow-Headers", "Access-Control-Allow-Methods", "Access-Control-Allow-Origin", "Access-Control-Expose-Headers",
            "Access-Control-Max-Age", "Content-Security-Policy", "Strict-Transport-Security", "X-Content-Type-Options", "X-Frame-Options",
          ], header)
        ]
      ]
    ]))
    error_message = "response_headers takes Strict-Transport-Security, Content-Security-Policy, X-Content-Type-Options, X-Frame-Options and the Access-Control-Allow-Credentials, -Allow-Headers, -Allow-Methods, -Allow-Origin, -Expose-Headers and -Max-Age headers, written like that."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for header in keys(l.request_header_names) : contains([
            "X-Amzn-Mtls-Clientcert", "X-Amzn-Mtls-Clientcert-Issuer", "X-Amzn-Mtls-Clientcert-Leaf", "X-Amzn-Mtls-Clientcert-Serial-Number",
            "X-Amzn-Mtls-Clientcert-Subject", "X-Amzn-Mtls-Clientcert-Validity", "X-Amzn-Tls-Cipher-Suite", "X-Amzn-Tls-Version",
          ], header)
        ]
      ]
    ]))
    error_message = "request_header_names takes X-Amzn-Mtls-Clientcert, the same with -Issuer, -Leaf, -Serial-Number, -Subject or -Validity after it, X-Amzn-Tls-Cipher-Suite and X-Amzn-Tls-Version, written like that."
  }

  # Actions, of listeners and of rules.
  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [for x in concat([l], values(l.rules)) : length([for given in [x.forward != null, x.redirect != null, x.fixed_response != null] : given if given]) == 1]
      ]
    ]))
    error_message = "Each listener and each rule needs exactly one of forward, redirect and fixed_response."
  }

  # The argument of authenticate_oidc that is read always has a value and is never secret.
  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for x in concat([l], values(l.rules)) : length([
            for given in [x.authenticate_cognito != null, try(x.authenticate_oidc.on_unauthenticated_request, null) != null, x.jwt_validation != null] : given if given
          ]) <= (lb.load_balancer_type == "application" && coalesce(l.protocol, "HTTPS") == "HTTPS" ? 1 : 0)
        ]
      ]
    ]))
    error_message = "A listener or a rule takes one of authenticate_cognito, authenticate_oidc and jwt_validation at most, and only on an HTTPS listener."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [for x in concat([l], values(l.rules)) : x.redirect == null && x.fixed_response == null] if lb.load_balancer_type != "application"
      ]
    ]))
    error_message = "Only an application load balancer takes redirect and fixed_response. The other types only forward."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for f in [for x in concat([l], values(l.rules)) : x.forward if x.forward != null] : concat(
            [length([for given in [f.target_group != null, f.target_group_arn != null, length(f.target_groups) > 0] : given if given]) == 1, length(f.target_groups) <= 5],
            [for t in f.target_groups : (t.target_group != null) != (t.target_group_arn != null) && t.weight >= 0 && t.weight <= 999]
          )
        ]
      ]
    ]))
    error_message = "forward needs exactly one of target_group, target_group_arn and target_groups. target_groups has up to five entries, each with a target_group or a target_group_arn, and a weight from 0 to 999."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for f in [for x in concat([l], values(l.rules)) : x.forward if x.forward != null] : [for key in compact(concat([f.target_group], f.target_groups[*].target_group)) : contains(keys(var.target_groups), key)]
        ]
      ]
    ]))
    error_message = "The target_group of a forward must be the key of one of target_groups. For a group made elsewhere, give its ARN in target_group_arn."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for f in [for x in concat([l], values(l.rules)) : x.forward if x.forward != null] : [
            for key in compact(concat([f.target_group], f.target_groups[*].target_group)) : (
              var.target_groups[key].target_type == "lambda" ? lb.load_balancer_type == "application" : contains(lookup({
                application = ["HTTP", "HTTPS"]
                network     = ["TCP", "TLS", "UDP", "TCP_UDP", "QUIC", "TCP_QUIC"]
                gateway     = ["GENEVE"]
              }, lb.load_balancer_type, []), var.target_groups[key].protocol)
            ) if contains(keys(var.target_groups), key)
          ]
        ]
      ]
    ]))
    error_message = "A forward goes to a target group of the wrong kind. An application load balancer takes groups with protocol HTTP or HTTPS and Lambda functions, a network load balancer TCP, TLS, UDP, TCP_UDP, QUIC and TCP_QUIC, and a gateway load balancer GENEVE."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [for r in [for x in concat([l], values(l.rules)) : x.redirect if x.redirect != null] : contains(["HTTP_301", "HTTP_302"], r.status_code) && contains(["HTTP", "HTTPS", "#{protocol}"], r.protocol)]
      ]
    ]))
    error_message = "A redirect's status_code must be HTTP_301 (permanent) or HTTP_302 (temporary), and its protocol HTTP, HTTPS or #{protocol}."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for r in [for x in concat([l], values(l.rules)) : x.fixed_response if x.fixed_response != null] : concat(
            [can(regex("^[245][0-9][0-9]$", r.status_code)), contains(["text/plain", "text/css", "text/html", "application/javascript", "application/json"], r.content_type)],
            [r.message_body == null ? true : length(r.message_body) <= 1024]
          )
        ]
      ]
    ]))
    error_message = "A fixed_response needs a status_code of 2xx, 4xx or 5xx. Its content_type is text/plain, text/css, text/html, application/javascript or application/json, and its message_body is up to 1024 characters."
  }

  # Rules.
  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [for l in values(lb.listeners) : [for rule in values(l.rules) : rule.priority >= 1 && rule.priority <= 50000 && floor(rule.priority) == rule.priority]]
    ]))
    error_message = "A rule's priority must be a whole number from 1 to 50000."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [for l in values(lb.listeners) : length(distinct(values(l.rules)[*].priority)) == length(l.rules)]
    ]))
    error_message = "Two rules of a listener have the same priority."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for rule in values(l.rules) : concat([length(rule.conditions) > 0], [
            for c in rule.conditions : length([
              for given in [
                c.host_header != null, c.path_pattern != null, c.http_header != null, c.http_request_method != null, try(length(c.query_string) > 0, false), c.source_ip != null
              ] : given if given
            ]) == 1
          ])
        ]
      ]
    ]))
    error_message = "A rule needs at least one entry in conditions, and each entry exactly one of host_header, path_pattern, http_header, http_request_method, query_string and source_ip."
  }

  validation {
    condition = alltrue(flatten([
      for lb in values(var.load_balancers) : [
        for l in values(lb.listeners) : [
          for rule in values(l.rules) : [
            for c in rule.conditions : [
              for test in [c.host_header, c.path_pattern, c.http_header] : (try(length(test.values), 0) > 0) != (try(length(test.regex_values), 0) > 0) if test != null
            ]
          ]
        ]
      ]
    ]))
    error_message = "A host_header, path_pattern or http_header condition needs values or regex_values, and not both."
  }
}

variable "region" {
  description = "Region to create the load balancers and target groups in. Unset means the provider's region. It has to be the Region of the VPC."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags to apply to the load balancers, their listeners and rules, and the target groups. A listener and a rule also get a Name tag, which is their key."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "target_groups" {
  description = <<-EOT
    Target groups to create, keyed by name: what a load balancer sends to, and how it checks that it
    is well. A name is 1 to 32 letters, digits and hyphens, does not begin or end with a hyphen, and is
    unique in an account and Region. A listener or a rule names a group by its key.

    The defaults, each of which can be changed for a group:
    - target_type = instance: the targets are EC2 instances. ip is for addresses, which is what
      containers on Fargate have, lambda for a function and alb for an application load balancer
      behind a network load balancer.
    - protocol = HTTP, and protocol_version = HTTP1. For a network load balancer set TCP, TLS, UDP,
      TCP_UDP, QUIC or TCP_QUIC, and for a gateway load balancer GENEVE, which takes port 6081.
    - deregistration_delay = 300: how many seconds a target that is taken out has to finish.

    vpc_id, by reference, and port are required, except for lambda, which takes neither. Name, port,
    protocol, type and VPC cannot be changed: a new group replaces the old one, and it needs a name of
    its own.

    HEALTH CHECK: every 30 seconds, on the port that takes the traffic. A target is well after 5
    checks that pass and unwell after 2 that fail. A group on HTTP or HTTPS is checked over its own
    protocol at / and expects a 200. Any other group is checked with a TCP connection, or, with
    health_check = { protocol = "HTTP" }, over HTTP for a code from 200 to 399. A group with
    protocol_version = GRPC expects the gRPC code 12. timeout is left to AWS, which picks it by
    protocol. The checks of a Lambda function are off until health_check has enabled = true.

    TARGETS: targets is a map keyed by a name of your own, and target_id is an instance id, an
    address, or the ARN of a function or an application load balancer. port is the group's unless
    given. availability_zone = all is for an address outside the VPC. Leave targets empty for a group
    that an Auto Scaling group or an Amazon ECS service fills.

    lambda_permission = true is for target_type = lambda: it adds the permission that lets this group, and
    nothing else, invoke the function in targets. An ARN that ends in a version or an alias gets the
    permission on that version or alias. lambda_permission_timeouts sets the timeouts of that permission.

    stickiness keeps a client on one target: type is lb_cookie or app_cookie for HTTP and HTTPS, and
    source_ip for the others. It and target_group_health, target_health_state and target_failover stay
    as they were when the block is taken out, so set stickiness = { enabled = false } to turn it off.
    The other arguments have AWS's own defaults. tags are added to the module's tags.
  EOT
  type = map(object({
    target_type      = optional(string, "instance")
    protocol         = optional(string, "HTTP")
    protocol_version = optional(string)
    port             = optional(number)
    vpc_id           = optional(string)
    ip_address_type  = optional(string)

    deregistration_delay               = optional(number, 300)
    connection_termination             = optional(bool)
    slow_start                         = optional(number, 0)
    preserve_client_ip                 = optional(bool)
    proxy_protocol_v2                  = optional(bool, false)
    lambda_multi_value_headers_enabled = optional(bool, false)
    target_control_port                = optional(number)

    load_balancing_algorithm_type     = optional(string)
    load_balancing_anomaly_mitigation = optional(string)
    load_balancing_cross_zone_enabled = optional(string)

    health_check = optional(object({
      enabled             = optional(bool)
      healthy_threshold   = optional(number, 5)
      unhealthy_threshold = optional(number)
      interval            = optional(number)
      timeout             = optional(number)
      port                = optional(string)
      protocol            = optional(string)
      path                = optional(string)
      matcher             = optional(string)
    }), {})

    stickiness = optional(object({
      enabled         = optional(bool, true)
      type            = optional(string)
      cookie_name     = optional(string)
      cookie_duration = optional(number, 86400)
    }))
    target_failover = optional(object({
      on_deregistration = string
      on_unhealthy      = string
    }))
    target_group_health = optional(object({
      dns_failover = optional(object({
        minimum_healthy_targets_count      = optional(string, "1")
        minimum_healthy_targets_percentage = optional(string, "off")
      }))
      unhealthy_state_routing = optional(object({
        minimum_healthy_targets_count      = optional(number, 1)
        minimum_healthy_targets_percentage = optional(string, "off")
      }))
    }))
    target_health_state = optional(object({
      enable_unhealthy_connection_termination = bool
      unhealthy_draining_interval             = optional(number, 0)
    }))

    targets = optional(map(object({
      target_id         = string
      port              = optional(number)
      availability_zone = optional(string)
      quic_server_id    = optional(string)
    })), {})

    lambda_permission = optional(bool, false)
    lambda_permission_timeouts = optional(object({
      create = optional(string)
      read   = optional(string)
      delete = optional(string)
    }), {})

    tags = optional(map(string), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for name in keys(var.target_groups) : can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,30}[a-zA-Z0-9])?$", name))])
    error_message = "A target group's name must be 1 to 32 letters, digits and hyphens, and must not begin or end with a hyphen."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : contains(["instance", "ip", "lambda", "alb"], group.target_type)])
    error_message = "target_type must be instance, ip, lambda or alb."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : contains(["HTTP", "HTTPS", "TCP", "TLS", "UDP", "TCP_UDP", "QUIC", "TCP_QUIC", "GENEVE"], group.protocol)])
    error_message = "A target group's protocol must be HTTP, HTTPS, TCP, TLS, UDP, TCP_UDP, QUIC, TCP_QUIC or GENEVE."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : group.target_type != "alb" || group.protocol == "TCP"])
    error_message = "A target group with target_type alb takes only protocol TCP."
  }

  validation {
    condition = alltrue([
      for group in values(var.target_groups) : group.protocol_version == null ? true : contains(["GRPC", "HTTP1", "HTTP2"], group.protocol_version) && contains(["HTTP", "HTTPS"], group.protocol)
    ])
    error_message = "protocol_version must be HTTP1, HTTP2 or GRPC, and only a target group on HTTP or HTTPS takes one."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : group.port == null ? group.target_type == "lambda" : group.port >= 1 && group.port <= 65535 && floor(group.port) == group.port])
    error_message = "A target group needs a port from 1 to 65535. Only one with target_type lambda has none."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : group.target_type == "lambda" || group.vpc_id != null])
    error_message = "A target group needs a vpc_id. Only one with target_type lambda has none."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : group.deregistration_delay >= 0 && group.deregistration_delay <= 3600])
    error_message = "deregistration_delay must be 0 to 3600 seconds."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : group.slow_start == 0 || (group.slow_start >= 30 && group.slow_start <= 900)])
    error_message = "slow_start must be 0, which is off, or 30 to 900 seconds."
  }

  validation {
    condition = alltrue([
      for group in values(var.target_groups) : group.health_check.healthy_threshold >= 2 && group.health_check.healthy_threshold <= 10 && (
        group.health_check.unhealthy_threshold == null ? true : group.health_check.unhealthy_threshold >= 2 && group.health_check.unhealthy_threshold <= 10
      )
    ])
    error_message = "healthy_threshold and unhealthy_threshold must be 2 to 10 checks."
  }

  validation {
    condition = alltrue([
      for group in values(var.target_groups) : (group.health_check.interval == null ? true : group.health_check.interval >= 5 && group.health_check.interval <= 300) && (
        group.health_check.timeout == null ? true : group.health_check.timeout >= 2 && group.health_check.timeout <= 120
      )
    ])
    error_message = "A health check's interval must be 5 to 300 seconds, and its timeout 2 to 120 seconds."
  }

  validation {
    condition = alltrue([
      for group in values(var.target_groups) : group.health_check.port == null || group.health_check.port == "traffic-port" ? true : try(tonumber(group.health_check.port) >= 1 && tonumber(group.health_check.port) <= 65535, false)
    ])
    error_message = "A health check's port must be traffic-port, which is the port that takes the traffic, or a port from 1 to 65535."
  }

  validation {
    condition = alltrue([
      for group in values(var.target_groups) : group.health_check.protocol == null ? true : contains(["HTTP", "HTTPS", "TCP"], group.health_check.protocol) && !(
        group.health_check.protocol == "TCP" && (contains(["HTTP", "HTTPS"], group.protocol) || group.target_type == "alb")
      )
    ])
    error_message = "A health check's protocol must be HTTP, HTTPS or TCP. A target group on HTTP or HTTPS, or with target_type alb, is not checked over TCP."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : group.health_check.path == null ? true : startswith(group.health_check.path, "/") && length(group.health_check.path) <= 1024])
    error_message = "A health check's path must begin with a slash and be up to 1024 characters."
  }

  validation {
    condition     = alltrue(flatten([for group in values(var.target_groups) : [for name in keys(group.targets) : name != "" && !strcontains(name, "/")]]))
    error_message = "The name of a target must not be empty or have a slash in it."
  }

  validation {
    condition     = alltrue(flatten([for group in values(var.target_groups) : [for target in values(group.targets) : target.port == null ? true : target.port >= 1 && target.port <= 65535 && floor(target.port) == target.port]]))
    error_message = "A target's port must be a whole number from 1 to 65535."
  }

  validation {
    condition     = alltrue([for group in values(var.target_groups) : !group.lambda_permission || group.target_type == "lambda"])
    error_message = "lambda_permission = true is for a target group whose target is a function: set target_type = \"lambda\" beside it, or take it out."
  }

  validation {
    condition = alltrue(flatten([
      for group in values(var.target_groups) : [for target in values(group.targets) : can(regex("^arn:aws[a-z-]*:lambda:[a-z0-9-]+:[0-9]{12}:function:[^:]+(:[^:]+)?$", target.target_id))] if group.lambda_permission
    ]))
    error_message = "With lambda_permission = true, the target_id of a target must be the ARN of a Lambda function, or of a version or an alias of one."
  }
}

variable "wait_for" {
  description = <<-EOT
    Anything that has to be there before the load balancers are made. AWS refuses access logs to a bucket
    whose policy does not let it write, so this is the policies output of the bucket module. The value
    itself is not used.
  EOT
  type        = any
  default     = null
}
