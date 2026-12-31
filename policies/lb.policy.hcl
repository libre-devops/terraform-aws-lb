# The secure defaults of this module's load balancers and listeners. In an HCP Terraform or Terraform Enterprise policy
# set they check every aws_lb and aws_lb_listener in a plan, whichever module or resource block it comes from.
policy {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.61.0, < 7.0.0"
    }
  }
}

resource_policy "aws_lb" "load_balancer_is_internal" {
  enforcement_level = "advisory"

  # A Gateway Load Balancer has no scheme: it is always inside the VPC.
  filter = attrs.load_balancer_type != "gateway"

  enforce {
    condition     = attrs.internal == true
    error_message = "Set internal to true, so that the load balancer has private addresses only. Ignore this for a service that is meant to be public."
  }
}

resource_policy "aws_lb" "invalid_header_fields_dropped" {
  enforcement_level = "advisory"

  # Only an Application Load Balancer reads headers.
  filter = attrs.load_balancer_type == "application"

  enforce {
    condition     = attrs.drop_invalid_header_fields == true
    error_message = "Set drop_invalid_header_fields to true, so that a header that is not valid HTTP never reaches a target that could read it another way."
  }
}

resource_policy "aws_lb_listener" "http_only_redirects_to_https" {
  enforcement_level = "advisory"

  filter = attrs.protocol == "HTTP"

  enforce {
    condition     = core::anytrue([for action in attrs.default_action : core::anytrue([for redirect in action.redirect : redirect.protocol == "HTTPS"])])
    error_message = "Set protocol to HTTPS, or give default_action a redirect whose protocol is HTTPS, so that nothing is sent on over plain HTTP."
  }
}

resource_policy "aws_lb_listener" "tls_1_2_or_later" {
  enforcement_level = "advisory"

  filter = attrs.protocol == "HTTPS" || attrs.protocol == "TLS"

  enforce {
    # The name of a policy has the oldest version it takes. The oldest policies have none in their names.
    condition     = attrs.ssl_policy != null ? core::anytrue([for prefix in ["TLS13-1-3-", "TLS13-1-2-", "TLS-1-2-", "FS-1-2-"] : core::startswith(attrs.ssl_policy, "ELBSecurityPolicy-${prefix}")]) : false
    error_message = "Set ssl_policy to one with 1-2 or 1-3 in its name, such as ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09, so that the listener refuses TLS 1.0 and 1.1."
  }
}
