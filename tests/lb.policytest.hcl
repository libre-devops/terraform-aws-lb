policytest {
  targets = ["lb.policy.hcl"]
}

# What the module builds when only the required inputs are given.
resource "aws_lb" "module_defaults" {
  attrs = {
    load_balancer_type         = "application"
    internal                   = true
    drop_invalid_header_fields = true
  }
}

resource "aws_lb" "public" {
  expect_failure = true
  attrs = {
    load_balancer_type         = "application"
    internal                   = false
    drop_invalid_header_fields = true
  }
}

resource "aws_lb" "scheme_left_out" {
  expect_failure = true
  attrs = {
    load_balancer_type         = "application"
    internal                   = null
    drop_invalid_header_fields = true
  }
}

resource "aws_lb" "public_network" {
  expect_failure = true
  attrs = {
    load_balancer_type         = "network"
    internal                   = false
    drop_invalid_header_fields = null
  }
}

resource "aws_lb" "keeps_invalid_header_fields" {
  expect_failure = true
  attrs = {
    load_balancer_type         = "application"
    internal                   = true
    drop_invalid_header_fields = false
  }
}

resource "aws_lb" "header_setting_left_out" {
  expect_failure = true
  attrs = {
    load_balancer_type         = "application"
    internal                   = true
    drop_invalid_header_fields = null
  }
}

# A Network Load Balancer does not read headers.
resource "aws_lb" "internal_network" {
  attrs = {
    load_balancer_type         = "network"
    internal                   = true
    drop_invalid_header_fields = false
  }
}

# A Gateway Load Balancer has neither a scheme nor headers.
resource "aws_lb" "gateway" {
  attrs = {
    load_balancer_type         = "gateway"
    internal                   = null
    drop_invalid_header_fields = null
  }
}

# What the module builds when only the required inputs are given.
resource "aws_lb_listener" "module_defaults" {
  attrs = {
    protocol       = "HTTPS"
    ssl_policy     = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    default_action = [{ type = "forward", redirect = [] }]
  }
}

# The second listener of the module.
resource "aws_lb_listener" "http_redirect" {
  attrs = {
    protocol       = "HTTP"
    ssl_policy     = null
    default_action = [{ type = "redirect", redirect = [{ protocol = "HTTPS" }] }]
  }
}

resource "aws_lb_listener" "http_forwards" {
  expect_failure = true
  attrs = {
    protocol       = "HTTP"
    ssl_policy     = null
    default_action = [{ type = "forward", redirect = [] }]
  }
}

resource "aws_lb_listener" "http_redirects_to_the_same_protocol" {
  expect_failure = true
  attrs = {
    protocol       = "HTTP"
    ssl_policy     = null
    default_action = [{ type = "redirect", redirect = [{ protocol = "#{protocol}" }] }]
  }
}

resource "aws_lb_listener" "tls_1_3_only" {
  attrs = {
    protocol       = "TLS"
    ssl_policy     = "ELBSecurityPolicy-TLS13-1-3-2021-06"
    default_action = [{ type = "forward", redirect = [] }]
  }
}

resource "aws_lb_listener" "older_policy_of_tls_1_2" {
  attrs = {
    protocol       = "HTTPS"
    ssl_policy     = "ELBSecurityPolicy-TLS-1-2-Ext-2018-06"
    default_action = [{ type = "forward", redirect = [] }]
  }
}

resource "aws_lb_listener" "forward_secrecy_policy_of_tls_1_2" {
  attrs = {
    protocol       = "HTTPS"
    ssl_policy     = "ELBSecurityPolicy-FS-1-2-Res-2020-10"
    default_action = [{ type = "forward", redirect = [] }]
  }
}

resource "aws_lb_listener" "takes_tls_1_1" {
  expect_failure = true
  attrs = {
    protocol       = "HTTPS"
    ssl_policy     = "ELBSecurityPolicy-TLS13-1-1-2021-06"
    default_action = [{ type = "forward", redirect = [] }]
  }
}

resource "aws_lb_listener" "tls_listener_that_takes_tls_1_0" {
  expect_failure = true
  attrs = {
    protocol       = "TLS"
    ssl_policy     = "ELBSecurityPolicy-2016-08"
    default_action = [{ type = "forward", redirect = [] }]
  }
}

resource "aws_lb_listener" "policy_left_out" {
  expect_failure = true
  attrs = {
    protocol       = "HTTPS"
    ssl_policy     = null
    default_action = [{ type = "forward", redirect = [] }]
  }
}

# Neither HTTP nor TLS ends at a TCP listener.
resource "aws_lb_listener" "tcp" {
  attrs = {
    protocol       = "TCP"
    ssl_policy     = null
    default_action = [{ type = "forward", redirect = [] }]
  }
}

# The listener of a Gateway Load Balancer has no protocol.
resource "aws_lb_listener" "gateway" {
  attrs = {
    protocol       = null
    ssl_policy     = null
    default_action = [{ type = "forward", redirect = [] }]
  }
}
