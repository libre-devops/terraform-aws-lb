# Plan-time tests for the module. The aws provider is mocked, so no credentials and no cloud calls
# are needed:
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }

  # The provider checks that an ARN looks like one, so what is passed on by reference has to.
  mock_resource "aws_lb" {
    defaults = {
      arn      = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:loadbalancer/app/alb-ldo-euw2-tst-001/0123456789abcdef"
      dns_name = "internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com"
    }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      arn = "arn:aws:lambda:eu-west-2:111122223333:function:lambda-ldo-euw2-tst-001"
    }
  }
  mock_resource "aws_lb_listener" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:listener/app/alb-ldo-euw2-tst-001/0123456789abcdef/0123456789abcdef"
    }
  }
  mock_resource "aws_lb_target_group" {
    defaults = {
      arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/tg-ldo-euw2-tst-001/0123456789abcdef"
    }
  }
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
    }
  }
  mock_resource "aws_cognito_user_pool" {
    defaults = {
      arn = "arn:aws:cognito-idp:eu-west-2:111122223333:userpool/eu-west-2_example01"
    }
  }
}

# Logs and deletion protection are on here because the module warns when they are not, and a warning
# that is not expected fails a run.
variables {
  target_groups = {
    "tg-ldo-euw2-tst-001" = {
      port   = 80
      vpc_id = "vpc-0123456789abcdef0"
    }
  }

  load_balancers = {
    "alb-ldo-euw2-tst-001" = {
      subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
      security_groups            = ["sg-0123456789abcdef0"]
      enable_deletion_protection = true
      access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }

      listeners = {
        https = {
          certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
          forward         = { target_group = "tg-ldo-euw2-tst-001" }
        }
      }
    }
  }
}

# What the module builds from the required inputs only. Two of its checks warn about them.
run "secure_defaults" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            forward         = { target_group = "tg-ldo-euw2-tst-001" }
          }
        }
      }
    }
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].name == "alb-ldo-euw2-tst-001" && aws_lb.this["alb-ldo-euw2-tst-001"].load_balancer_type == "application" && aws_lb.this["alb-ldo-euw2-tst-001"].internal == true
    error_message = "A load balancer should be an internal application load balancer with its key as its name."
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].drop_invalid_header_fields == true && aws_lb.this["alb-ldo-euw2-tst-001"].desync_mitigation_mode == "defensive"
    error_message = "Headers that are not valid HTTP should be dropped, and the desync mitigation mode should be defensive."
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].enable_http2 == true && aws_lb.this["alb-ldo-euw2-tst-001"].idle_timeout == 60 && aws_lb.this["alb-ldo-euw2-tst-001"].client_keep_alive == 3600 && aws_lb.this["alb-ldo-euw2-tst-001"].ip_address_type == "ipv4"
    error_message = "HTTP/2, the two timeouts and the address type should have the AWS defaults."
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].enable_deletion_protection == false && length(aws_lb.this["alb-ldo-euw2-tst-001"].access_logs) == 0
    error_message = "Deletion protection and access logs should be off until they are asked for."
  }

  assert {
    condition     = aws_lb_listener.this["alb-ldo-euw2-tst-001/https"].port == 443 && aws_lb_listener.this["alb-ldo-euw2-tst-001/https"].protocol == "HTTPS" && aws_lb_listener.this["alb-ldo-euw2-tst-001/https"].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    error_message = "A listener should take HTTPS on 443 with a policy of TLS 1.2 and 1.3 only."
  }

  assert {
    condition     = length(aws_lb_listener.this["alb-ldo-euw2-tst-001/https"].default_action) == 1 && aws_lb_listener.this["alb-ldo-euw2-tst-001/https"].default_action[0].type == "forward" && length(aws_lb_listener.this["alb-ldo-euw2-tst-001/https"].default_action[0].forward) == 0
    error_message = "The listener should have one action, the short form of a forward."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-001"].protocol == "HTTP" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].protocol_version == "HTTP1" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_type == "instance" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].deregistration_delay == "300"
    error_message = "A target group should take instances over HTTP/1.1 and give one that is taken out 300 seconds."
  }

  assert {
    condition = (
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].enabled == true &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].protocol == "HTTP" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].path == "/" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].port == "traffic-port" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].matcher == "200" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].interval == 30 &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].healthy_threshold == 5 &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].unhealthy_threshold == 2
    )
    error_message = "The health check should have the AWS defaults."
  }

  expect_failures = [check.access_logs_are_on, check.deletion_protection_is_on]
}

run "http_is_a_redirect_to_https" {
  command = plan

  assert {
    condition     = toset(keys(aws_lb_listener.this)) == toset(["alb-ldo-euw2-tst-001/https", "alb-ldo-euw2-tst-001/http-redirect"])
    error_message = "An application load balancer with an HTTPS listener should get a second listener, http-redirect."
  }

  assert {
    condition     = aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].port == 80 && aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].protocol == "HTTP" && length(aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action) == 1
    error_message = "The redirect should be the only action of a plain HTTP listener on port 80."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action[0].type == "redirect" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action[0].redirect[0].protocol == "HTTPS" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action[0].redirect[0].port == "443" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action[0].redirect[0].host == "#{host}" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action[0].redirect[0].path == "/#{path}" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action[0].redirect[0].query == "#{query}" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/http-redirect"].default_action[0].redirect[0].status_code == "HTTP_301"
    )
    error_message = "The redirect should be permanent, go to HTTPS on 443, and keep the host, the path and the query."
  }
}

run "http_redirect_can_be_left_out" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        redirect_http_to_https     = false
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
          }
        }
      }
      # HTTPS on another port: a redirect to 443 would go nowhere.
      "alb-ldo-euw2-tst-002" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          https = {
            port            = 8443
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
          }
        }
      }
    }
  }

  assert {
    condition     = toset(keys(aws_lb_listener.this)) == toset(["alb-ldo-euw2-tst-001/https", "alb-ldo-euw2-tst-002/https"])
    error_message = "Port 80 should stay closed with redirect_http_to_https = false, and where nothing answers HTTPS on 443."
  }
}

run "application_load_balancer_inputs_pass_through" {
  command = plan

  variables {
    region = "eu-west-1"
    tags   = { CostCentre = "1888/67", Owner = "platform" }
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnet_mappings = {
          a = { subnet_id = "subnet-0123456789abcdef0" }
          b = { subnet_id = "subnet-0123456789abcdef1" }
        }
        security_groups = ["sg-0123456789abcdef0", "sg-0123456789abcdef1"]
        ip_address_type = "dualstack"
        ipam_pools      = { ipv4_ipam_pool_id = "ipam-pool-0123456789abcdef0" }

        enable_deletion_protection     = true
        enable_zonal_shift             = true
        minimum_load_balancer_capacity = { capacity_units = 200 }

        desync_mitigation_mode                      = "strictest"
        enable_http2                                = false
        idle_timeout                                = 120
        client_keep_alive                           = 600
        preserve_host_header                        = true
        xff_header_processing_mode                  = "preserve"
        enable_xff_client_port                      = true
        enable_tls_version_and_cipher_suite_headers = true
        enable_waf_fail_open                        = true

        access_logs       = { bucket = "s3-ldo-euw2-tst-logs", prefix = "access" }
        connection_logs   = { bucket = "s3-ldo-euw2-tst-logs", prefix = "connection" }
        health_check_logs = { bucket = "s3-ldo-euw2-tst-logs", prefix = "health", enabled = false }

        tags     = { Owner = "web" }
        timeouts = { create = "15m", update = "16m", delete = "17m" }
      }
    }
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].region == "eu-west-1" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].region == "eu-west-1"
    error_message = "region should reach the load balancer and the target group."
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].tags == tomap({ CostCentre = "1888/67", Owner = "web" }) && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].tags == tomap({ CostCentre = "1888/67", Owner = "platform" })
    error_message = "A load balancer's own tags should win over the module's."
  }

  assert {
    condition     = toset(aws_lb.this["alb-ldo-euw2-tst-001"].subnet_mapping[*].subnet_id) == toset(["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]) && length(aws_lb.this["alb-ldo-euw2-tst-001"].security_groups) == 2
    error_message = "The subnet mappings and the security groups should pass through."
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].ip_address_type == "dualstack" && aws_lb.this["alb-ldo-euw2-tst-001"].ipam_pools[0].ipv4_ipam_pool_id == "ipam-pool-0123456789abcdef0" && aws_lb.this["alb-ldo-euw2-tst-001"].minimum_load_balancer_capacity[0].capacity_units == 200
    error_message = "The address type, the IPAM pool and the reserved capacity should pass through."
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].enable_deletion_protection == true && aws_lb.this["alb-ldo-euw2-tst-001"].enable_zonal_shift == true && aws_lb.this["alb-ldo-euw2-tst-001"].enable_waf_fail_open == true
    error_message = "Deletion protection, zonal shift and the WAF setting should pass through."
  }

  assert {
    condition = (
      aws_lb.this["alb-ldo-euw2-tst-001"].desync_mitigation_mode == "strictest" && aws_lb.this["alb-ldo-euw2-tst-001"].enable_http2 == false &&
      aws_lb.this["alb-ldo-euw2-tst-001"].idle_timeout == 120 && aws_lb.this["alb-ldo-euw2-tst-001"].client_keep_alive == 600 &&
      aws_lb.this["alb-ldo-euw2-tst-001"].preserve_host_header == true && aws_lb.this["alb-ldo-euw2-tst-001"].xff_header_processing_mode == "preserve" &&
      aws_lb.this["alb-ldo-euw2-tst-001"].enable_xff_client_port == true && aws_lb.this["alb-ldo-euw2-tst-001"].enable_tls_version_and_cipher_suite_headers == true
    )
    error_message = "The HTTP settings should pass through."
  }

  assert {
    condition = (
      aws_lb.this["alb-ldo-euw2-tst-001"].access_logs[0].bucket == "s3-ldo-euw2-tst-logs" && aws_lb.this["alb-ldo-euw2-tst-001"].access_logs[0].prefix == "access" && aws_lb.this["alb-ldo-euw2-tst-001"].access_logs[0].enabled == true &&
      aws_lb.this["alb-ldo-euw2-tst-001"].connection_logs[0].prefix == "connection" && aws_lb.this["alb-ldo-euw2-tst-001"].connection_logs[0].enabled == true &&
      aws_lb.this["alb-ldo-euw2-tst-001"].health_check_logs[0].prefix == "health" && aws_lb.this["alb-ldo-euw2-tst-001"].health_check_logs[0].enabled == false
    )
    error_message = "The three logs should pass through, on unless enabled = false."
  }

  assert {
    condition     = aws_lb.this["alb-ldo-euw2-tst-001"].timeouts.create == "15m" && aws_lb.this["alb-ldo-euw2-tst-001"].timeouts.update == "16m" && aws_lb.this["alb-ldo-euw2-tst-001"].timeouts.delete == "17m"
    error_message = "The timeouts should pass through."
  }
}

run "network_load_balancer" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = { protocol = "TCP", port = 5432, vpc_id = "vpc-0123456789abcdef0" }
    }
    load_balancers = {
      "nlb-ldo-euw2-tst-001" = {
        load_balancer_type         = "network"
        subnets                    = ["subnet-0123456789abcdef0"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          tls = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            alpn_policy     = "HTTP2Preferred"
            forward         = { target_group = "tg-ldo-euw2-tst-001" }
          }
        }
      }
      "nlb-ldo-euw2-tst-002" = {
        load_balancer_type = "network"
        internal           = false
        subnet_mappings = {
          a = { subnet_id = "subnet-0123456789abcdef0", allocation_id = "eipalloc-0123456789abcdef0", ipv6_address = "2001:db8::10" }
          b = { subnet_id = "subnet-0123456789abcdef1", private_ipv4_address = "10.0.1.10" }
        }
        security_groups                                              = ["sg-0123456789abcdef0"]
        ip_address_type                                              = "dualstack"
        enable_prefix_for_ipv6_source_nat                            = "on"
        secondary_ips_auto_assigned_per_subnet                       = 2
        enable_cross_zone_load_balancing                             = true
        enable_deletion_protection                                   = true
        dns_record_client_routing_policy                             = "availability_zone_affinity"
        enforce_security_group_inbound_rules_on_private_link_traffic = "off"
        access_logs                                                  = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          database = {
            port                     = 5432
            protocol                 = "TCP"
            tcp_idle_timeout_seconds = 600
            forward                  = { target_group = "tg-ldo-euw2-tst-001" }
            timeouts                 = { create = "6m", update = "7m" }
          }
        }
      }
    }
  }

  assert {
    condition     = aws_lb.this["nlb-ldo-euw2-tst-001"].load_balancer_type == "network" && aws_lb.this["nlb-ldo-euw2-tst-001"].internal == true && aws_lb.this["nlb-ldo-euw2-tst-001"].enable_cross_zone_load_balancing == false
    error_message = "A network load balancer should be internal and keep its traffic in the zone it came in by."
  }

  assert {
    condition     = toset(keys(aws_lb_listener.this)) == toset(["nlb-ldo-euw2-tst-001/tls", "nlb-ldo-euw2-tst-002/database"])
    error_message = "A network load balancer should have its own listeners and no redirect."
  }

  assert {
    condition     = aws_lb_listener.this["nlb-ldo-euw2-tst-001/tls"].port == 443 && aws_lb_listener.this["nlb-ldo-euw2-tst-001/tls"].protocol == "TLS" && aws_lb_listener.this["nlb-ldo-euw2-tst-001/tls"].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09" && aws_lb_listener.this["nlb-ldo-euw2-tst-001/tls"].alpn_policy == "HTTP2Preferred"
    error_message = "A network listener should take TLS on 443 with a policy of TLS 1.2 and 1.3 only."
  }

  assert {
    condition = (
      aws_lb.this["nlb-ldo-euw2-tst-002"].internal == false && aws_lb.this["nlb-ldo-euw2-tst-002"].enable_cross_zone_load_balancing == true &&
      aws_lb.this["nlb-ldo-euw2-tst-002"].enable_prefix_for_ipv6_source_nat == "on" && aws_lb.this["nlb-ldo-euw2-tst-002"].secondary_ips_auto_assigned_per_subnet == 2 &&
      aws_lb.this["nlb-ldo-euw2-tst-002"].dns_record_client_routing_policy == "availability_zone_affinity" && aws_lb.this["nlb-ldo-euw2-tst-002"].enforce_security_group_inbound_rules_on_private_link_traffic == "off"
    )
    error_message = "The settings of a network load balancer should pass through."
  }

  assert {
    condition = (
      one([for m in aws_lb.this["nlb-ldo-euw2-tst-002"].subnet_mapping : m.allocation_id if m.subnet_id == "subnet-0123456789abcdef0"]) == "eipalloc-0123456789abcdef0" &&
      one([for m in aws_lb.this["nlb-ldo-euw2-tst-002"].subnet_mapping : m.ipv6_address if m.subnet_id == "subnet-0123456789abcdef0"]) == "2001:db8::10" &&
      one([for m in aws_lb.this["nlb-ldo-euw2-tst-002"].subnet_mapping : m.private_ipv4_address if m.subnet_id == "subnet-0123456789abcdef1"]) == "10.0.1.10"
    )
    error_message = "The addresses of a subnet mapping should pass through."
  }

  assert {
    condition     = aws_lb_listener.this["nlb-ldo-euw2-tst-002/database"].port == 5432 && aws_lb_listener.this["nlb-ldo-euw2-tst-002/database"].protocol == "TCP" && aws_lb_listener.this["nlb-ldo-euw2-tst-002/database"].tcp_idle_timeout_seconds == 600
    error_message = "A TCP listener should have its port and its idle timeout."
  }

  assert {
    condition     = aws_lb_listener.this["nlb-ldo-euw2-tst-002/database"].timeouts.create == "6m" && aws_lb_listener.this["nlb-ldo-euw2-tst-002/database"].timeouts.update == "7m"
    error_message = "The timeouts of a listener should pass through."
  }

  # internal = false and the TCP listener are what these two warn about.
  expect_failures = [check.load_balancers_are_internal, check.listeners_use_tls]
}

run "gateway_load_balancer" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = {
        protocol        = "GENEVE"
        port            = 6081
        vpc_id          = "vpc-0123456789abcdef0"
        stickiness      = {}
        target_failover = { on_deregistration = "rebalance", on_unhealthy = "rebalance" }
      }
    }
    load_balancers = {
      "gwlb-ldo-euw2-tst-001" = {
        load_balancer_type         = "gateway"
        subnets                    = ["subnet-0123456789abcdef0"]
        enable_deletion_protection = true
        listeners                  = { all = { forward = { target_group = "tg-ldo-euw2-tst-001" } } }
      }
    }
  }

  assert {
    condition     = aws_lb.this["gwlb-ldo-euw2-tst-001"].load_balancer_type == "gateway" && toset(keys(aws_lb_listener.this)) == toset(["gwlb-ldo-euw2-tst-001/all"])
    error_message = "A gateway load balancer should have its one listener."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-001"].protocol == "GENEVE" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].stickiness[0].type == "source_ip_dest_ip" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_failover[0].on_unhealthy == "rebalance"
    error_message = "The target group should take GENEVE, its stickiness and its failover."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].protocol == "TCP" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].port == "80" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].interval == 10
    error_message = "A GENEVE group should be checked every 10 seconds with a TCP connection to port 80."
  }
}

run "listener_inputs_pass_through" {
  command = plan

  variables {
    region = "eu-west-1"
    tags   = { CostCentre = "1888/67" }
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          admin = {
            port            = 8443
            ssl_policy      = "ELBSecurityPolicy-TLS13-1-3-2021-06"
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            additional_certificate_arns = {
              www = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000001"
            }
            mutual_authentication = {
              mode                             = "verify"
              trust_store_arn                  = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:truststore/example/0123456789abcdef"
              ignore_client_certificate_expiry = false
              advertise_trust_store_ca_names   = "on"
            }
            request_header_names = {
              "X-Amzn-Mtls-Clientcert"               = "X-Cert"
              "X-Amzn-Mtls-Clientcert-Issuer"        = "X-Cert-Issuer"
              "X-Amzn-Mtls-Clientcert-Leaf"          = "X-Cert-Leaf"
              "X-Amzn-Mtls-Clientcert-Serial-Number" = "X-Cert-Serial-Number"
              "X-Amzn-Mtls-Clientcert-Subject"       = "X-Cert-Subject"
              "X-Amzn-Mtls-Clientcert-Validity"      = "X-Cert-Validity"
              "X-Amzn-Tls-Cipher-Suite"              = "X-Cipher-Suite"
              "X-Amzn-Tls-Version"                   = "X-Tls-Version"
            }
            response_headers = {
              "Strict-Transport-Security"        = "max-age=31536000"
              "Content-Security-Policy"          = "default-src 'self'"
              "X-Content-Type-Options"           = "nosniff"
              "X-Frame-Options"                  = "DENY"
              "Access-Control-Allow-Origin"      = "https://www.example.com"
              "Access-Control-Allow-Methods"     = "GET"
              "Access-Control-Allow-Headers"     = "X-Request"
              "Access-Control-Allow-Credentials" = "true"
              "Access-Control-Expose-Headers"    = "X-Response"
              "Access-Control-Max-Age"           = "600"
            }
            server_header_enabled = false
            fixed_response        = { status_code = "200", content_type = "text/html", message_body = "<p>Hello</p>" }
            tags                  = { Owner = "web" }
          }
          passthrough = {
            port                  = 9443
            certificate_arn       = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            mutual_authentication = { mode = "passthrough" }
            fixed_response        = { status_code = "404" }
          }
        }
      }
    }
  }

  assert {
    condition     = aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].region == "eu-west-1" && aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].tags == tomap({ CostCentre = "1888/67", Name = "admin", Owner = "web" })
    error_message = "A listener should have the region, the module's tags, its own, and its key as its Name tag."
  }

  assert {
    condition     = aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].port == 8443 && aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].protocol == "HTTPS" && aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].ssl_policy == "ELBSecurityPolicy-TLS13-1-3-2021-06"
    error_message = "The port and the TLS policy should pass through."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].mutual_authentication[0].mode == "verify" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].mutual_authentication[0].trust_store_arn == "arn:aws:elasticloadbalancing:eu-west-2:111122223333:truststore/example/0123456789abcdef" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].mutual_authentication[0].ignore_client_certificate_expiry == false &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].mutual_authentication[0].advertise_trust_store_ca_names == "on" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/passthrough"].mutual_authentication[0].mode == "passthrough"
    )
    error_message = "Mutual TLS should pass through, with and without a trust store."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_mtls_clientcert_header_name == "X-Cert" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_mtls_clientcert_issuer_header_name == "X-Cert-Issuer" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_mtls_clientcert_leaf_header_name == "X-Cert-Leaf" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_mtls_clientcert_serial_number_header_name == "X-Cert-Serial-Number" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_mtls_clientcert_subject_header_name == "X-Cert-Subject" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_mtls_clientcert_validity_header_name == "X-Cert-Validity" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_tls_cipher_suite_header_name == "X-Cipher-Suite" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_request_x_amzn_tls_version_header_name == "X-Tls-Version"
    )
    error_message = "Each new name of a request header should reach its own argument."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_strict_transport_security_header_value == "max-age=31536000" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_content_security_policy_header_value == "default-src 'self'" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_x_content_type_options_header_value == "nosniff" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_x_frame_options_header_value == "DENY" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_access_control_allow_origin_header_value == "https://www.example.com" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_access_control_allow_methods_header_value == "GET" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_access_control_allow_headers_header_value == "X-Request" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_access_control_allow_credentials_header_value == "true" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_access_control_expose_headers_header_value == "X-Response" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_access_control_max_age_header_value == "600" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].routing_http_response_server_enabled == false
    )
    error_message = "Each response header should reach its own argument, and the Server header should be off."
  }

  assert {
    condition     = toset(keys(aws_lb_listener_certificate.this)) == toset(["alb-ldo-euw2-tst-001/admin/www"]) && endswith(aws_lb_listener_certificate.this["alb-ldo-euw2-tst-001/admin/www"].certificate_arn, "000000000001") && aws_lb_listener_certificate.this["alb-ldo-euw2-tst-001/admin/www"].region == "eu-west-1"
    error_message = "An additional certificate should be keyed by its load balancer, its listener and its own name."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].default_action[0].type == "fixed-response" && aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].default_action[0].fixed_response[0].status_code == "200" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].default_action[0].fixed_response[0].content_type == "text/html" && aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].default_action[0].fixed_response[0].message_body == "<p>Hello</p>" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/passthrough"].default_action[0].fixed_response[0].content_type == "text/plain"
    )
    error_message = "A fixed response should pass through, as plain text unless it says otherwise."
  }
}

# One listener for each action that can stand in front, and each shape of a forward, all in one call.
run "listener_actions" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-002" = { port = 80, vpc_id = "vpc-0123456789abcdef0" }
    }
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          oidc = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            authenticate_oidc = {
              issuer                              = "https://login.example.com"
              authorization_endpoint              = "https://login.example.com/authorize"
              token_endpoint                      = "https://login.example.com/token"
              user_info_endpoint                  = "https://login.example.com/userinfo"
              client_id                           = "app"
              client_secret                       = sensitive("example-secret")
              on_unauthenticated_request          = "deny"
              scope                               = "openid email"
              session_cookie_name                 = "session"
              session_timeout                     = 3600
              authentication_request_extra_params = { prompt = "login" }
            }
            forward = {
              target_groups = [
                { target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef", weight = 90 },
                { target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/green/0123456789abcdef", weight = 10 },
              ]
              stickiness = { duration = 600 }
            }
          }
          cognito = {
            port            = 8443
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            authenticate_cognito = {
              user_pool_arn                       = "arn:aws:cognito-idp:eu-west-2:111122223333:userpool/eu-west-2_example01"
              user_pool_client_id                 = "example"
              user_pool_domain                    = "users"
              authentication_request_extra_params = { display = "page" }
            }
            forward = { target_groups = [{ target_group = "tg-ldo-euw2-tst-001" }, { target_group = "tg-ldo-euw2-tst-002" }] }
          }
          jwt = {
            port            = 9443
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            jwt_validation = {
              issuer            = "https://login.example.com"
              jwks_endpoint     = "https://login.example.com/keys"
              additional_claims = { scope = { format = "space-separated-values", values = ["read"] } }
            }
            forward = { target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef" }
          }
          moved = {
            port            = 10443
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            redirect        = { host = "www.example.com", path = "/new/#{path}", query = "", port = "8443", status_code = "HTTP_302" }
          }
        }
      }
    }
  }

  assert {
    condition = (
      tolist(aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[*].type) == tolist(["authenticate-oidc", "forward"]) && tolist(aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[*].order) == tolist([1, 2]) &&
      tolist(aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[*].type) == tolist(["authenticate-cognito", "forward"]) &&
      tolist(aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[*].type) == tolist(["jwt-validation", "forward"])
    )
    error_message = "What checks the caller should run first, and what answers last."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].issuer == "https://login.example.com" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].authorization_endpoint == "https://login.example.com/authorize" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].token_endpoint == "https://login.example.com/token" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].user_info_endpoint == "https://login.example.com/userinfo" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].client_id == "app" &&
      nonsensitive(aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].client_secret) == "example-secret" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].on_unauthenticated_request == "deny" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].scope == "openid email" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].session_cookie_name == "session" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].session_timeout == 3600 &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[0].authenticate_oidc[0].authentication_request_extra_params["prompt"] == "login"
    )
    error_message = "Every argument of authenticate_oidc should pass through, with a client secret that is marked sensitive."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].user_pool_arn == "arn:aws:cognito-idp:eu-west-2:111122223333:userpool/eu-west-2_example01" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].user_pool_client_id == "example" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].user_pool_domain == "users" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].on_unauthenticated_request == "authenticate" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].scope == "openid" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].session_cookie_name == "AWSELBAuthSessionCookie" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].session_timeout == 604800 &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[0].authenticate_cognito[0].authentication_request_extra_params["display"] == "page"
    )
    error_message = "authenticate_cognito should pass through and send a caller who is not signed in to sign in."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[0].jwt_validation[0].issuer == "https://login.example.com" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[0].jwt_validation[0].jwks_endpoint == "https://login.example.com/keys" &&
      one(aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[0].jwt_validation[0].additional_claim).name == "scope" &&
      one(aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[0].jwt_validation[0].additional_claim).format == "space-separated-values" &&
      one(one(aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[0].jwt_validation[0].additional_claim).values) == "read"
    )
    error_message = "jwt_validation should pass through, with the key of a claim as its name."
  }

  assert {
    condition = (
      one([for t in aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[1].forward[0].target_group : t.weight if strcontains(t.arn, "blue")]) == 90 &&
      one([for t in aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[1].forward[0].target_group : t.weight if strcontains(t.arn, "green")]) == 10 &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[1].forward[0].stickiness[0].duration == 600 &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/oidc"].default_action[1].forward[0].stickiness[0].enabled == true
    )
    error_message = "A weighted forward should have its groups, their weights and its stickiness."
  }

  assert {
    condition     = length(aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[1].forward) == 1 && length(aws_lb_listener.this["alb-ldo-euw2-tst-001/cognito"].default_action[1].forward[0].stickiness) == 0
    error_message = "A forward to two groups of this call should take the block, without stickiness."
  }

  assert {
    condition     = aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[1].target_group_arn == "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef" && length(aws_lb_listener.this["alb-ldo-euw2-tst-001/jwt"].default_action[1].forward) == 0
    error_message = "A forward to a group made elsewhere should go to its ARN."
  }

  assert {
    condition = (
      aws_lb_listener.this["alb-ldo-euw2-tst-001/moved"].default_action[0].redirect[0].host == "www.example.com" && aws_lb_listener.this["alb-ldo-euw2-tst-001/moved"].default_action[0].redirect[0].path == "/new/#{path}" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/moved"].default_action[0].redirect[0].query == "" && aws_lb_listener.this["alb-ldo-euw2-tst-001/moved"].default_action[0].redirect[0].port == "8443" &&
      aws_lb_listener.this["alb-ldo-euw2-tst-001/moved"].default_action[0].redirect[0].protocol == "HTTPS" && aws_lb_listener.this["alb-ldo-euw2-tst-001/moved"].default_action[0].redirect[0].status_code == "HTTP_302"
    )
    error_message = "A redirect should pass through."
  }
}

run "rules" {
  command = plan

  variables {
    region = "eu-west-1"
    tags   = { CostCentre = "1888/67" }
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              every-kind = {
                priority = 10
                conditions = [
                  { host_header = { values = ["app.example.com"] } },
                  { path_pattern = { values = ["/api/*", "/v2/*"] } },
                  { http_header = { http_header_name = "X-Tenant", values = ["blue"] } },
                  { http_header = { http_header_name = "User-Agent", regex_values = ["^curl"] } },
                  { http_request_method = { values = ["GET"] } },
                  { query_string = [{ key = "debug", value = "1" }, { value = "trace" }] },
                  { source_ip = { values = ["10.0.0.0/8"] } },
                ]
                forward             = { target_group = "tg-ldo-euw2-tst-001", stickiness = { duration = 60, enabled = false } }
                host_header_rewrite = { regex = "^app.example.com$", replace = "internal.example.com" }
                url_rewrite         = { regex = "^/api/(.*)$", replace = "/$1" }
                tags                = { Owner = "web" }
              }
              regex = {
                priority   = 20
                conditions = [{ path_pattern = { regex_values = ["^/old/[0-9]+$"] } }, { host_header = { regex_values = ["^old"] } }]
                redirect   = { path = "/new" }
              }
              signed-in = {
                priority   = 30
                conditions = [{ path_pattern = { values = ["/admin/*"] } }]
                authenticate_oidc = {
                  issuer                 = "https://login.example.com"
                  authorization_endpoint = "https://login.example.com/authorize"
                  token_endpoint         = "https://login.example.com/token"
                  user_info_endpoint     = "https://login.example.com/userinfo"
                  client_id              = "app"
                  client_secret          = sensitive("example-secret")
                }
                forward = { target_groups = [{ target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef", weight = 5 }] }
              }
              signed-in-with-cognito = {
                priority   = 40
                conditions = [{ path_pattern = { values = ["/users/*"] } }]
                authenticate_cognito = {
                  user_pool_arn       = "arn:aws:cognito-idp:eu-west-2:111122223333:userpool/eu-west-2_example01"
                  user_pool_client_id = "example"
                  user_pool_domain    = "users"
                }
                fixed_response = { status_code = "200", message_body = "Hello" }
              }
              with-a-token = {
                priority       = 50
                conditions     = [{ path_pattern = { values = ["/token/*"] } }]
                jwt_validation = { issuer = "https://login.example.com", jwks_endpoint = "https://login.example.com/keys" }
                forward        = { target_group = "tg-ldo-euw2-tst-001" }
              }
            }
          }
        }
      }
    }
  }

  assert {
    condition = toset(keys(aws_lb_listener_rule.this)) == toset([
      "alb-ldo-euw2-tst-001/https/every-kind", "alb-ldo-euw2-tst-001/https/regex", "alb-ldo-euw2-tst-001/https/signed-in",
      "alb-ldo-euw2-tst-001/https/signed-in-with-cognito", "alb-ldo-euw2-tst-001/https/with-a-token",
    ])
    error_message = "A rule should be keyed by its load balancer, its listener and its own name."
  }

  assert {
    condition     = aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].priority == 10 && aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].region == "eu-west-1" && aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].tags == tomap({ CostCentre = "1888/67", Name = "every-kind", Owner = "web" })
    error_message = "A rule should have its priority, the region, the module's tags, its own, and its key as its Name tag."
  }

  assert {
    condition = (
      length(aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition) == 7 &&
      flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition : [for h in c.host_header : tolist(h.values)]]) == ["app.example.com"] &&
      toset(flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition : [for p in c.path_pattern : tolist(p.values)]])) == toset(["/api/*", "/v2/*"]) &&
      toset(flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition : [for h in c.http_header : h.http_header_name]])) == toset(["X-Tenant", "User-Agent"]) &&
      flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition : [for m in c.http_request_method : tolist(m.values)]]) == ["GET"] &&
      toset(flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition : [for q in c.query_string : q.value]])) == toset(["1", "trace"]) &&
      flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition : [for s in c.source_ip : tolist(s.values)]]) == ["10.0.0.0/8"]
    )
    error_message = "Every kind of condition should pass through."
  }

  assert {
    condition = (
      flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/regex"].condition : [for p in c.path_pattern : tolist(p.regex_values)]]) == ["^/old/[0-9]+$"] &&
      flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/regex"].condition : [for h in c.host_header : tolist(h.regex_values)]]) == ["^old"] &&
      flatten([for c in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].condition : [for h in c.http_header : tolist(coalesce(h.regex_values, []))]]) == ["^curl"]
    )
    error_message = "A condition should take regular expressions as well."
  }

  assert {
    condition = (
      length(aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].transform) == 2 &&
      one(flatten([for t in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].transform : [for u in t.url_rewrite_config : u.rewrite[0].replace] if t.type == "url-rewrite"])) == "/$1" &&
      one(flatten([for t in aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].transform : [for h in t.host_header_rewrite_config : h.rewrite[0].regex] if t.type == "host-header-rewrite"])) == "^app.example.com$"
    )
    error_message = "Both rewrites should pass through."
  }

  assert {
    condition = (
      aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/every-kind"].action[0].forward[0].stickiness[0].enabled == false &&
      aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/regex"].action[0].redirect[0].path == "/new" &&
      one(aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/signed-in"].action[1].forward[0].target_group).weight == 5 &&
      aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/signed-in-with-cognito"].action[1].fixed_response[0].message_body == "Hello"
    )
    error_message = "A rule should take the same actions as a listener."
  }

  assert {
    condition = (
      tolist(aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/signed-in"].action[*].type) == tolist(["authenticate-oidc", "forward"]) && tolist(aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/signed-in"].action[*].order) == tolist([1, 2]) &&
      tolist(aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/signed-in-with-cognito"].action[*].type) == tolist(["authenticate-cognito", "fixed-response"]) &&
      tolist(aws_lb_listener_rule.this["alb-ldo-euw2-tst-001/https/with-a-token"].action[*].type) == tolist(["jwt-validation", "forward"])
    )
    error_message = "What checks the caller should run first in a rule too."
  }
}

run "source_ip_rule_on_a_network_load_balancer" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = { protocol = "TLS", port = 443, vpc_id = "vpc-0123456789abcdef0" }
    }
    load_balancers = {
      "nlb-ldo-euw2-tst-001" = {
        load_balancer_type         = "network"
        ip_address_type            = "dualstack"
        subnets                    = ["subnet-0123456789abcdef0"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          tls = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            forward         = { target_group = "tg-ldo-euw2-tst-001" }
            rules = {
              ipv6 = { priority = 1, conditions = [{ source_ip = { ip_address_type = "ipv6" } }], forward = { target_group = "tg-ldo-euw2-tst-001" } }
            }
          }
        }
      }
    }
  }

  assert {
    condition     = one(one(aws_lb_listener_rule.this["nlb-ldo-euw2-tst-001/tls/ipv6"].condition).source_ip).ip_address_type == "ipv6"
    error_message = "A source_ip condition should take an address type instead of ranges."
  }
}

run "target_group_inputs_pass_through" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = {
        target_type                       = "ip"
        protocol                          = "HTTPS"
        protocol_version                  = "GRPC"
        port                              = 8443
        vpc_id                            = "vpc-0123456789abcdef0"
        ip_address_type                   = "ipv6"
        target_control_port               = 9000
        deregistration_delay              = 0
        slow_start                        = 60
        load_balancing_algorithm_type     = "weighted_random"
        load_balancing_anomaly_mitigation = "on"
        load_balancing_cross_zone_enabled = "false"
        stickiness                        = { type = "app_cookie", cookie_name = "session", cookie_duration = 600 }
        target_group_health = {
          dns_failover            = { minimum_healthy_targets_count = "2" }
          unhealthy_state_routing = { minimum_healthy_targets_percentage = "50" }
        }
        tags = { Owner = "web" }
      }
      "tg-ldo-euw2-tst-002" = {
        protocol               = "TCP"
        port                   = 5432
        vpc_id                 = "vpc-0123456789abcdef0"
        connection_termination = true
        preserve_client_ip     = false
        proxy_protocol_v2      = true
        stickiness             = { enabled = false }
        target_health_state    = { enable_unhealthy_connection_termination = false, unhealthy_draining_interval = 600 }
      }
      "tg-ldo-euw2-tst-003" = {
        target_type                        = "lambda"
        lambda_multi_value_headers_enabled = true
      }
    }
  }

  assert {
    condition = (
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].name == "tg-ldo-euw2-tst-001" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_type == "ip" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].protocol == "HTTPS" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].protocol_version == "GRPC" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].port == 8443 && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].vpc_id == "vpc-0123456789abcdef0" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].ip_address_type == "ipv6" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_control_port == 9000
    )
    error_message = "What a target group is should pass through."
  }

  assert {
    condition = (
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].deregistration_delay == "0" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].slow_start == 60 &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].load_balancing_algorithm_type == "weighted_random" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].load_balancing_anomaly_mitigation == "on" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].load_balancing_cross_zone_enabled == "false"
    )
    error_message = "How a target group shares out the requests should pass through."
  }

  assert {
    condition = (
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].stickiness[0].type == "app_cookie" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].stickiness[0].cookie_name == "session" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].stickiness[0].cookie_duration == 600 &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-002"].stickiness[0].type == "source_ip" && aws_lb_target_group.this["tg-ldo-euw2-tst-002"].stickiness[0].enabled == false
    )
    error_message = "Stickiness should pass through, by source address for TCP."
  }

  assert {
    condition = (
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_group_health[0].dns_failover[0].minimum_healthy_targets_count == "2" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_group_health[0].dns_failover[0].minimum_healthy_targets_percentage == "off" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_group_health[0].unhealthy_state_routing[0].minimum_healthy_targets_count == 1 &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].target_group_health[0].unhealthy_state_routing[0].minimum_healthy_targets_percentage == "50"
    )
    error_message = "The health a whole group needs should pass through."
  }

  assert {
    condition = (
      aws_lb_target_group.this["tg-ldo-euw2-tst-002"].connection_termination == true && aws_lb_target_group.this["tg-ldo-euw2-tst-002"].preserve_client_ip == "false" && aws_lb_target_group.this["tg-ldo-euw2-tst-002"].proxy_protocol_v2 == true &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-002"].target_health_state[0].enable_unhealthy_connection_termination == false && aws_lb_target_group.this["tg-ldo-euw2-tst-002"].target_health_state[0].unhealthy_draining_interval == 600
    )
    error_message = "The settings of a TCP group should pass through."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-003"].target_type == "lambda" && aws_lb_target_group.this["tg-ldo-euw2-tst-003"].lambda_multi_value_headers_enabled == true && aws_lb_target_group.this["tg-ldo-euw2-tst-003"].protocol == null
    error_message = "A group for a Lambda function should have no protocol."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-001"].tags == tomap({ Owner = "web" })
    error_message = "A target group should have its own tags."
  }
}

run "health_checks" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = {
        port   = 80
        vpc_id = "vpc-0123456789abcdef0"
        health_check = {
          healthy_threshold   = 3
          unhealthy_threshold = 4
          interval            = 15
          timeout             = 5
          port                = 8081
          protocol            = "HTTPS"
          path                = "/health"
          matcher             = "200-299"
        }
      }
      "tg-ldo-euw2-tst-002" = { protocol = "HTTPS", port = 443, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-003" = { protocol_version = "GRPC", port = 50051, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-004" = { protocol = "TCP", port = 5432, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-005" = { protocol = "UDP", port = 53, vpc_id = "vpc-0123456789abcdef0", health_check = { protocol = "HTTP", port = "8080" } }
      "tg-ldo-euw2-tst-006" = { target_type = "alb", protocol = "TCP", port = 443, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-007" = { target_type = "alb", protocol = "TCP", port = 80, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-008" = { target_type = "lambda", health_check = { enabled = true } }
    }
  }

  assert {
    condition = (
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].healthy_threshold == 3 && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].unhealthy_threshold == 4 &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].interval == 15 && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].timeout == 5 &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].port == "8081" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].protocol == "HTTPS" &&
      aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].path == "/health" && aws_lb_target_group.this["tg-ldo-euw2-tst-001"].health_check[0].matcher == "200-299"
    )
    error_message = "Every argument of a health check should pass through."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-002"].health_check[0].protocol == "HTTPS" && aws_lb_target_group.this["tg-ldo-euw2-tst-002"].health_check[0].path == "/" && aws_lb_target_group.this["tg-ldo-euw2-tst-002"].health_check[0].matcher == "200"
    error_message = "An HTTPS group should be checked over HTTPS."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-003"].health_check[0].protocol == "HTTP" && aws_lb_target_group.this["tg-ldo-euw2-tst-003"].health_check[0].matcher == "12"
    error_message = "A gRPC group should expect the gRPC code 12."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-004"].health_check[0].protocol == "TCP" && aws_lb_target_group.this["tg-ldo-euw2-tst-004"].health_check[0].port == "traffic-port"
    error_message = "A TCP group should be checked with a TCP connection."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-005"].health_check[0].protocol == "HTTP" && aws_lb_target_group.this["tg-ldo-euw2-tst-005"].health_check[0].path == "/" && aws_lb_target_group.this["tg-ldo-euw2-tst-005"].health_check[0].matcher == "200-399"
    error_message = "A UDP group that is checked over HTTP should take any code from 200 to 399."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-006"].health_check[0].protocol == "HTTPS" && aws_lb_target_group.this["tg-ldo-euw2-tst-007"].health_check[0].protocol == "HTTP"
    error_message = "An application load balancer as a target should be checked over HTTPS on 443 and HTTP on any other port."
  }

  assert {
    condition     = aws_lb_target_group.this["tg-ldo-euw2-tst-008"].health_check[0].enabled == true && aws_lb_target_group.this["tg-ldo-euw2-tst-008"].health_check[0].interval == 35 && aws_lb_target_group.this["tg-ldo-euw2-tst-008"].health_check[0].unhealthy_threshold == 5
    error_message = "A Lambda function should be checked every 35 seconds once that is asked for."
  }
}

run "targets" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = {
        target_type = "ip"
        port        = 80
        vpc_id      = "vpc-0123456789abcdef0"
        targets = {
          here  = { target_id = "10.0.0.10" }
          there = { target_id = "192.168.0.10", port = 8080, availability_zone = "all" }
        }
      }
      "tg-ldo-euw2-tst-002" = {
        protocol = "QUIC"
        port     = 443
        vpc_id   = "vpc-0123456789abcdef0"
        targets  = { here = { target_id = "i-0123456789abcdef0", quic_server_id = "0x0123456789abcdef" } }
      }
    }
  }

  assert {
    condition     = toset(keys(aws_lb_target_group_attachment.this)) == toset(["tg-ldo-euw2-tst-001/here", "tg-ldo-euw2-tst-001/there", "tg-ldo-euw2-tst-002/here"])
    error_message = "A target should be keyed by its group and its own name."
  }

  assert {
    condition = (
      aws_lb_target_group_attachment.this["tg-ldo-euw2-tst-001/there"].target_id == "192.168.0.10" && aws_lb_target_group_attachment.this["tg-ldo-euw2-tst-001/there"].port == 8080 &&
      aws_lb_target_group_attachment.this["tg-ldo-euw2-tst-001/there"].availability_zone == "all" && aws_lb_target_group_attachment.this["tg-ldo-euw2-tst-002/here"].quic_server_id == "0x0123456789abcdef"
    )
    error_message = "Every argument of a target should pass through."
  }
}

# Applied with the mocked provider, so that the ARNs exist and can be compared.
run "outputs" {
  command = apply

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            forward         = { target_group = "tg-ldo-euw2-tst-001" }
            rules           = { old = { priority = 1, conditions = [{ path_pattern = { values = ["/old"] } }], fixed_response = { status_code = "410" } } }
          }
        }
      }
    }
  }

  assert {
    condition = (
      output.arns["alb-ldo-euw2-tst-001"] == aws_lb.this["alb-ldo-euw2-tst-001"].arn && output.ids["alb-ldo-euw2-tst-001"] == aws_lb.this["alb-ldo-euw2-tst-001"].id &&
      output.arn_suffixes["alb-ldo-euw2-tst-001"] == aws_lb.this["alb-ldo-euw2-tst-001"].arn_suffix && output.dns_names["alb-ldo-euw2-tst-001"] == aws_lb.this["alb-ldo-euw2-tst-001"].dns_name &&
      output.zone_ids["alb-ldo-euw2-tst-001"] == aws_lb.this["alb-ldo-euw2-tst-001"].zone_id && output.load_balancers["alb-ldo-euw2-tst-001"].name == "alb-ldo-euw2-tst-001"
    )
    error_message = "The outputs of a load balancer should be keyed by its name."
  }

  assert {
    condition     = toset(keys(output.listener_arns)) == toset(["alb-ldo-euw2-tst-001/https", "alb-ldo-euw2-tst-001/http-redirect"]) && toset(keys(output.listener_rule_arns)) == toset(["alb-ldo-euw2-tst-001/https/old"])
    error_message = "The ARNs of listeners and rules should be keyed by the whole path to them."
  }

  assert {
    condition = (
      output.target_group_arns["tg-ldo-euw2-tst-001"] == aws_lb_target_group.this["tg-ldo-euw2-tst-001"].arn && output.target_group_arn_suffixes["tg-ldo-euw2-tst-001"] == aws_lb_target_group.this["tg-ldo-euw2-tst-001"].arn_suffix &&
      output.target_group_names["tg-ldo-euw2-tst-001"] == "tg-ldo-euw2-tst-001" && output.target_groups["tg-ldo-euw2-tst-001"].port == 80
    )
    error_message = "The outputs of a target group should be keyed by its name."
  }

  assert {
    condition     = aws_lb_listener.this["alb-ldo-euw2-tst-001/https"].default_action[0].target_group_arn == aws_lb_target_group.this["tg-ldo-euw2-tst-001"].arn
    error_message = "A forward that names a target group should go to that group."
  }
}

# Applied with the mocked provider, so that the DNS names exist.
run "urls_come_from_the_protocol_and_the_port" {
  command = apply

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = { protocol = "TCP", port = 5432, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-002" = { protocol = "TCP_UDP", port = 53, vpc_id = "vpc-0123456789abcdef0" }
      "tg-ldo-euw2-tst-003" = { protocol = "GENEVE", port = 6081, vpc_id = "vpc-0123456789abcdef0" }
    }
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", fixed_response = { status_code = "200" } }
          admin = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", port = 8443, fixed_response = { status_code = "200" } }
          other = { protocol = "HTTP", port = 443 + 1, redirect = {} }
        }
      }
      "nlb-ldo-euw2-tst-001" = {
        load_balancer_type = "network"
        subnets            = ["subnet-0123456789abcdef0"]
        security_groups    = ["sg-0123456789abcdef0"]
        listeners = {
          tls      = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", forward = { target_group = "tg-ldo-euw2-tst-001" } }
          database = { protocol = "TCP", port = 5432, forward = { target_group = "tg-ldo-euw2-tst-001" } }
          dns      = { protocol = "TCP_UDP", port = 53, forward = { target_group = "tg-ldo-euw2-tst-002" } }
        }
      }
      "gwlb-ldo-euw2-tst-001" = {
        load_balancer_type = "gateway"
        subnets            = ["subnet-0123456789abcdef0"]
        listeners          = { all = { forward = { target_group = "tg-ldo-euw2-tst-003" } } }
      }
    }
  }

  assert {
    condition = output.urls == {
      "alb-ldo-euw2-tst-001/admin"         = "https://internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com:8443"
      "alb-ldo-euw2-tst-001/http-redirect" = "http://internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com"
      "alb-ldo-euw2-tst-001/https"         = "https://internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com"
      "alb-ldo-euw2-tst-001/other"         = "http://internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com:444"
      "nlb-ldo-euw2-tst-001/database"      = "tcp://internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com:5432"
      "nlb-ldo-euw2-tst-001/dns"           = "tcp+udp://internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com:53"
      "nlb-ldo-euw2-tst-001/tls"           = "tls://internal-alb-ldo-euw2-tst-001-1234567890.eu-west-2.elb.amazonaws.com:443"
    }
    error_message = "A URL should have the listener's protocol, and its port unless a client knows it. A gateway load balancer has none."
  }

  assert {
    condition = (
      toset(keys(output.listeners)) == toset(keys(aws_lb_listener.this)) && output.listeners["alb-ldo-euw2-tst-001/admin"].port == 8443 && output.listeners["alb-ldo-euw2-tst-001/admin"].protocol == "HTTPS" &&
      output.listeners["alb-ldo-euw2-tst-001/admin"].load_balancer_arn == aws_lb.this["alb-ldo-euw2-tst-001"].arn && output.listeners["alb-ldo-euw2-tst-001/admin"].arn == aws_lb_listener.this["alb-ldo-euw2-tst-001/admin"].arn
    )
    error_message = "The listeners output should say what each listener is and which load balancer it belongs to."
  }

  expect_failures = [check.access_logs_are_on, check.deletion_protection_is_on, check.listeners_use_tls]
}

# A plan, so this also proves that the statements are known before a load balancer is there. They are
# compared as JSON, because a list and a tuple of the same things are not equal to Terraform.
run "log_bucket_statements_of_an_application_load_balancer" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs", prefix = "access" }
        connection_logs            = { bucket = "s3-ldo-euw2-tst-logs", prefix = "connection" }
        health_check_logs          = { bucket = "s3-ldo-euw2-tst-other" }
      }
      # In the same folder, so it adds nothing to the first statement.
      "alb-ldo-euw2-tst-002" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs", prefix = "access" }
        connection_logs            = { bucket = "s3-ldo-euw2-tst-logs", prefix = "off", enabled = false }
      }
    }
  }

  assert {
    condition = jsonencode(output.log_bucket_policy_statements["s3-ldo-euw2-tst-logs"]) == jsonencode([
      {
        actions    = ["s3:PutObject"]
        conditions = [{ test = "ArnLike", values = ["arn:aws:elasticloadbalancing:eu-west-2:111122223333:loadbalancer/*"], variable = "aws:SourceArn" }]
        effect     = "Allow"
        principals = [{ identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"], type = "Service" }]
        resources  = ["arn:aws:s3:::s3-ldo-euw2-tst-logs/access/AWSLogs/111122223333/*"]
        sid        = "LoadBalancerAccessLogs${substr(sha256("alb-ldo-euw2-tst-001/alb-ldo-euw2-tst-002"), 0, 8)}"
      },
      {
        actions    = ["s3:PutObject"]
        conditions = []
        effect     = "Allow"
        principals = [{ identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"], type = "Service" }]
        resources  = ["arn:aws:s3:::s3-ldo-euw2-tst-logs/connection/AWSLogs/111122223333/*"]
        sid        = "LoadBalancerOtherLogs${substr(sha256("alb-ldo-euw2-tst-001"), 0, 8)}"
      },
    ])
    error_message = "A bucket should let Elastic Load Balancing write under this account's folder in each prefix that is in use, and nothing else."
  }

  assert {
    condition = (
      toset(keys(output.log_bucket_policy_statements)) == toset(["s3-ldo-euw2-tst-logs", "s3-ldo-euw2-tst-other"]) &&
      jsonencode(output.log_bucket_policy_statements["s3-ldo-euw2-tst-other"][*].resources) == jsonencode([["arn:aws:s3:::s3-ldo-euw2-tst-other/AWSLogs/111122223333/*"]])
    )
    error_message = "Each bucket should have its own statements, and a log without a prefix should be at the top of the bucket."
  }
}

run "log_bucket_statements_of_a_network_load_balancer" {
  command = plan

  variables {
    target_groups = {}
    load_balancers = {
      "nlb-ldo-euw2-tst-001" = {
        load_balancer_type         = "network"
        subnets                    = ["subnet-0123456789abcdef0"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs", prefix = "network" }
      }
    }
  }

  assert {
    condition = jsonencode(output.log_bucket_policy_statements) == jsonencode({
      "s3-ldo-euw2-tst-logs" = [
        {
          actions = ["s3:PutObject"]
          conditions = [
            { test = "StringEquals", values = ["111122223333"], variable = "aws:SourceAccount" },
            { test = "ArnLike", values = ["arn:aws:logs:eu-west-2:111122223333:*"], variable = "aws:SourceArn" },
            { test = "StringEquals", values = ["bucket-owner-full-control"], variable = "s3:x-amz-acl" },
          ]
          effect     = "Allow"
          principals = [{ identifiers = ["delivery.logs.amazonaws.com"], type = "Service" }]
          resources  = ["arn:aws:s3:::s3-ldo-euw2-tst-logs/network/AWSLogs/111122223333/*"]
          sid        = "NetworkLoadBalancerLogs${substr(sha256("nlb-ldo-euw2-tst-001"), 0, 8)}"
        },
        {
          actions = ["s3:GetBucketAcl"]
          conditions = [
            { test = "StringEquals", values = ["111122223333"], variable = "aws:SourceAccount" },
            { test = "ArnLike", values = ["arn:aws:logs:eu-west-2:111122223333:*"], variable = "aws:SourceArn" },
          ]
          effect     = "Allow"
          principals = [{ identifiers = ["delivery.logs.amazonaws.com"], type = "Service" }]
          resources  = ["arn:aws:s3:::s3-ldo-euw2-tst-logs"]
          sid        = "NetworkLoadBalancerAclCheck${substr(sha256("nlb-ldo-euw2-tst-001"), 0, 8)}"
        },
      ]
    })
    error_message = "A bucket should let CloudWatch Logs bring the logs of this account and Region, and read the bucket's ACL."
  }
}

run "log_bucket_statements_on_an_outpost_and_without_logs" {
  command = plan

  variables {
    target_groups = {}
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0"]
        customer_owned_ipv4_pool   = "ipv4pool-coip-0123456789abcdef0"
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
      }
      "alb-ldo-euw2-tst-002" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-off", enabled = false }
      }
    }
  }

  assert {
    condition = jsonencode(output.log_bucket_policy_statements) == jsonencode({
      "s3-ldo-euw2-tst-logs" = [{
        actions    = ["s3:PutObject"]
        conditions = [{ test = "StringEquals", values = ["bucket-owner-full-control"], variable = "s3:x-amz-acl" }]
        effect     = "Allow"
        principals = [{ identifiers = ["logdelivery.elb.amazonaws.com"], type = "Service" }]
        resources  = ["arn:aws:s3:::s3-ldo-euw2-tst-logs/AWSLogs/111122223333/*"]
        sid        = "LoadBalancerOutpostLogs${substr(sha256("alb-ldo-euw2-tst-001"), 0, 8)}"
      }]
    })
    error_message = "A load balancer on an Outpost should have its own log delivery service, and logs that are off should need nothing."
  }

  expect_failures = [check.access_logs_are_on]
}

# Applied with the mocked provider, so that the ARN of the target group exists.
run "lambda_permission_is_for_the_target_group_only" {
  command = apply

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = {
        target_type       = "lambda"
        lambda_permission = true
        targets           = { app = { target_id = "arn:aws:lambda:eu-west-2:111122223333:function:lambda-ldo-euw2-tst-001" } }
      }
    }
  }

  assert {
    condition = (
      toset(keys(aws_lambda_permission.this)) == toset(["tg-ldo-euw2-tst-001/app"]) && aws_lambda_permission.this["tg-ldo-euw2-tst-001/app"].principal == "elasticloadbalancing.amazonaws.com" &&
      aws_lambda_permission.this["tg-ldo-euw2-tst-001/app"].action == "lambda:InvokeFunction" && aws_lambda_permission.this["tg-ldo-euw2-tst-001/app"].source_arn == aws_lb_target_group.this["tg-ldo-euw2-tst-001"].arn &&
      aws_lambda_permission.this["tg-ldo-euw2-tst-001/app"].source_account == "111122223333"
    )
    error_message = "The permission should let Elastic Load Balancing invoke the function for this target group of this account and nothing else."
  }

  assert {
    condition     = aws_lambda_permission.this["tg-ldo-euw2-tst-001/app"].function_name == "arn:aws:lambda:eu-west-2:111122223333:function:lambda-ldo-euw2-tst-001" && aws_lambda_permission.this["tg-ldo-euw2-tst-001/app"].qualifier == null
    error_message = "The permission should be on the function itself."
  }

  assert {
    condition     = aws_lambda_permission.this["tg-ldo-euw2-tst-001/app"].statement_id == "tg-ldo-euw2-tst-001-app-${substr(sha256("tg-ldo-euw2-tst-001/app"), 0, 8)}"
    error_message = "The statement id should come from the names of the target group and the target, with the end of a hash."
  }

  assert {
    condition     = aws_lb_target_group_attachment.this["tg-ldo-euw2-tst-001/app"].target_id == "arn:aws:lambda:eu-west-2:111122223333:function:lambda-ldo-euw2-tst-001"
    error_message = "The function should be the target of its group."
  }
}

run "lambda_permission_on_an_alias_and_a_long_name" {
  command = plan

  variables {
    region = "eu-west-1"
    target_groups = {
      "tg-ldo-euw2-tst-001" = {
        target_type                = "lambda"
        lambda_permission          = true
        lambda_permission_timeouts = { create = "5m", read = "2m", delete = "3m" }
        targets                    = { "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.cccccccccccccccccccccccccccccccc" = { target_id = "arn:aws:lambda:eu-west-1:111122223333:function:lambda-ldo-euw1-tst-001:live" } }
      }
    }
  }

  assert {
    condition     = one(values(aws_lambda_permission.this)).function_name == "arn:aws:lambda:eu-west-1:111122223333:function:lambda-ldo-euw1-tst-001" && one(values(aws_lambda_permission.this)).qualifier == "live" && one(values(aws_lambda_permission.this)).region == "eu-west-1"
    error_message = "The ARN of an alias should be split into the function and the qualifier, in the module's Region."
  }

  assert {
    condition     = one(values(aws_lb_target_group_attachment.this)).target_id == "arn:aws:lambda:eu-west-1:111122223333:function:lambda-ldo-euw1-tst-001:live"
    error_message = "The target should keep the whole ARN."
  }

  assert {
    condition     = can(regex("^[0-9A-Za-z_-]{1,100}$", one(values(aws_lambda_permission.this)).statement_id))
    error_message = "A statement id should fit in 100 characters that Lambda takes."
  }

  assert {
    condition     = one(values(aws_lambda_permission.this)).timeouts.create == "5m" && one(values(aws_lambda_permission.this)).timeouts.read == "2m" && one(values(aws_lambda_permission.this)).timeouts.delete == "3m"
    error_message = "The timeouts of the permission should be passed on."
  }
}

run "warns_when_a_function_may_not_be_invoked" {
  command = plan

  variables {
    target_groups = {
      "tg-ldo-euw2-tst-001" = {
        target_type = "lambda"
        targets     = { app = { target_id = "arn:aws:lambda:eu-west-2:111122223333:function:lambda-ldo-euw2-tst-001" } }
      }
      # Nothing to invoke yet, so nothing to warn about.
      "tg-ldo-euw2-tst-002" = { target_type = "lambda" }
    }
  }

  assert {
    condition     = length(aws_lambda_permission.this) == 0 && toset(local.lambda_groups_without_permission) == toset(["tg-ldo-euw2-tst-001"])
    error_message = "A function should have a permission only when lambda_permission is true, and the warning should name its group."
  }

  expect_failures = [check.lambda_targets_may_be_invoked]
}

# The log bucket, the function and both load balancers are made in one run. It fails at its own plan if
# there is a cycle, or if the module has to know an ARN to decide what it makes.
run "made_in_the_same_apply" {
  command = apply

  module {
    source = "./tests/one_apply"
  }

  assert {
    condition     = output.bucket_statements[*].actions == tolist([tolist(["s3:PutObject"]), tolist(["s3:PutObject"]), tolist(["s3:GetBucketAcl"])]) && length(distinct(output.bucket_statements[*].sid)) == 3
    error_message = "The statements of two calls should fit policy_statements of the bucket module, each with a Sid of its own."
  }

  assert {
    condition     = output.listeners["alb-ldo-euw2-tst-001/https"].load_balancer_arn == output.alb_arn && length(output.urls) == 3
    error_message = "An application load balancer should be the target of a network one by way of its listener."
  }
}

run "references_known_only_after_apply" {
  command = apply

  module {
    source = "./tests/by_reference"
  }

  assert {
    condition     = output.target_groups["tg-ldo-euw2-tst-001"].vpc_id == output.vpc_id
    error_message = "A target group should take a VPC made in the same run."
  }

  assert {
    condition     = toset(keys(output.listener_arns)) == toset(["alb-ldo-euw2-tst-001/https", "alb-ldo-euw2-tst-001/http-redirect"]) && toset(keys(output.listener_rule_arns)) == toset(["alb-ldo-euw2-tst-001/https/old"])
    error_message = "A load balancer should take subnets, a security group, certificates, a user pool and a target group made in the same run."
  }

  assert {
    condition     = toset(keys(output.log_bucket_policy_statements)) == toset(output.log_buckets) && length(output.log_buckets) == 2
    error_message = "A load balancer should take log buckets whose names are not known at plan."
  }
}

run "warns_without_load_balancers" {
  command = plan

  variables {
    load_balancers = {}
  }

  expect_failures = [check.has_load_balancers]
}

run "warns_when_a_load_balancer_is_public" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        internal                   = false
      }
    }
  }

  expect_failures = [check.load_balancers_are_internal]
}

run "warns_when_a_listener_forwards_plain_http" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners                  = { http = { port = 80, protocol = "HTTP", forward = { target_group = "tg-ldo-euw2-tst-001" } } }
      }
    }
  }

  expect_failures = [check.listeners_use_tls]
}

run "warns_when_a_redirect_stays_on_http" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners                  = { http = { port = 80, protocol = "HTTP", redirect = { protocol = "#{protocol}", port = "8080" } } }
      }
    }
  }

  expect_failures = [check.listeners_use_tls]
}

run "a_redirect_to_https_of_your_own_does_not_warn" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners                  = { http = { port = 80, protocol = "HTTP", redirect = {} } }
      }
    }
  }

  assert {
    condition     = length(aws_lb_listener.this) == 1
    error_message = "Without an HTTPS listener on 443 the module should add no redirect of its own."
  }
}

run "warns_when_a_tls_policy_takes_tls_1_1" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners                  = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", ssl_policy = "ELBSecurityPolicy-TLS13-1-1-2021-06", fixed_response = { status_code = "404" } } }
      }
    }
  }

  expect_failures = [check.tls_policies_are_current]
}

run "warns_when_a_tls_policy_has_no_version_in_its_name" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners                  = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", ssl_policy = "ELBSecurityPolicy-2016-08", fixed_response = { status_code = "404" } } }
      }
    }
  }

  expect_failures = [check.tls_policies_are_current]
}

run "current_tls_policies_do_not_warn" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        listeners = {
          a = { port = 8441, certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", ssl_policy = "ELBSecurityPolicy-TLS13-1-3-2021-06", fixed_response = { status_code = "404" } }
          b = { port = 8442, certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", ssl_policy = "ELBSecurityPolicy-TLS13-1-2-2021-06", fixed_response = { status_code = "404" } }
          c = { port = 8443, certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", ssl_policy = "ELBSecurityPolicy-TLS13-1-2-Res-FIPS-2023-04", fixed_response = { status_code = "404" } }
          d = { port = 8444, certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", ssl_policy = "ELBSecurityPolicy-TLS-1-2-Ext-2018-06", fixed_response = { status_code = "404" } }
          e = { port = 8445, certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", ssl_policy = "ELBSecurityPolicy-FS-1-2-Res-2020-10", fixed_response = { status_code = "404" } }
        }
      }
    }
  }

  assert {
    condition     = length(aws_lb_listener.this) == 5
    error_message = "Each policy that takes TLS 1.2 or later only should go without a warning."
  }
}

run "warns_when_invalid_headers_are_kept" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        drop_invalid_header_fields = false
      }
    }
  }

  expect_failures = [check.invalid_headers_are_dropped]
}

run "warns_when_access_logs_are_switched_off" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs", enabled = false }
      }
    }
  }

  expect_failures = [check.access_logs_are_on]
}

run "warns_when_a_network_load_balancer_with_tls_has_no_access_logs" {
  command = plan

  variables {
    target_groups = { "tg-ldo-euw2-tst-001" = { protocol = "TCP", port = 5432, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {
      "nlb-ldo-euw2-tst-001" = {
        load_balancer_type         = "network"
        subnets                    = ["subnet-0123456789abcdef0"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        listeners                  = { tls = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", forward = { target_group = "tg-ldo-euw2-tst-001" } } }
      }
    }
  }

  expect_failures = [check.access_logs_are_on]
}

# TCP gets a warning of its own. AWS has nothing to log for it, so the logs get none.
run "a_network_load_balancer_without_tls_has_nothing_to_log" {
  command = plan

  variables {
    target_groups = { "tg-ldo-euw2-tst-001" = { protocol = "TCP", port = 5432, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {
      "nlb-ldo-euw2-tst-001" = {
        load_balancer_type         = "network"
        subnets                    = ["subnet-0123456789abcdef0"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        listeners                  = { database = { protocol = "TCP", port = 5432, forward = { target_group = "tg-ldo-euw2-tst-001" } } }
      }
    }
  }

  expect_failures = [check.listeners_use_tls]
}

run "tcp_to_an_application_load_balancer_does_not_warn" {
  command = plan

  variables {
    target_groups = { "tg-ldo-euw2-tst-001" = { target_type = "alb", protocol = "TCP", port = 443, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {
      "nlb-ldo-euw2-tst-001" = {
        load_balancer_type         = "network"
        subnets                    = ["subnet-0123456789abcdef0"]
        security_groups            = ["sg-0123456789abcdef0"]
        enable_deletion_protection = true
        listeners                  = { https = { protocol = "TCP", forward = { target_group = "tg-ldo-euw2-tst-001" } } }
      }
    }
  }

  assert {
    condition     = aws_lb_listener.this["nlb-ldo-euw2-tst-001/https"].protocol == "TCP"
    error_message = "A network load balancer should pass TCP to an application one without a warning."
  }
}

run "warns_when_a_network_load_balancer_has_no_security_group" {
  command = plan

  variables {
    load_balancers = {
      "nlb-ldo-euw2-tst-001" = {
        subnets                    = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        enable_deletion_protection = true
        access_logs                = { bucket = "s3-ldo-euw2-tst-logs" }
        load_balancer_type         = "network"
      }
    }
  }

  expect_failures = [check.network_load_balancers_have_security_groups]
}

run "refuses_a_load_balancer_name_that_is_too_long" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-0000000000000001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]

      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_load_balancer_name_that_begins_internal" {
  command = plan

  variables {
    load_balancers = {
      "internal-alb-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]

      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_load_balancer_name_that_ends_with_a_hyphen" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]

      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_unknown_load_balancer_type" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets            = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups    = ["sg-0123456789abcdef0"]
        load_balancer_type = "classic"
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_subnets_and_subnet_mappings_together" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        subnet_mappings = { a = { subnet_id = "subnet-0123456789abcdef0" } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_load_balancer_without_subnets" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        security_groups    = ["sg-0123456789abcdef0"]
        load_balancer_type = "network"
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_application_load_balancer_in_one_subnet" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        security_groups = ["sg-0123456789abcdef0"]
        subnets         = ["subnet-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_application_load_balancer_without_security_groups" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]

      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_security_groups_on_a_gateway_load_balancer" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets            = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups    = ["sg-0123456789abcdef0"]
        load_balancer_type = "gateway"
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_cross_zone_off_on_an_application_load_balancer" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets                          = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups                  = ["sg-0123456789abcdef0"]
        enable_cross_zone_load_balancing = false
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_idle_timeout_that_is_too_long" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        idle_timeout    = 4001
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_log_prefix_with_awslogs_in_it" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        access_logs     = { bucket = "s3-ldo-euw2-tst-logs", prefix = "web/AWSLogs" }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_listener_name_with_a_slash" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { "web/https" = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", fixed_response = { status_code = "404" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_listener_of_your_own_called_http_redirect" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { http-redirect = { port = 8080, protocol = "HTTP", redirect = {} } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_tcp_listener_on_an_application_load_balancer" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { tcp = { protocol = "TCP", fixed_response = { status_code = "404" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_https_listener_on_a_network_load_balancer" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets            = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups    = ["sg-0123456789abcdef0"]
        load_balancer_type = "network"
        listeners          = { https = { protocol = "HTTPS", certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", forward = { target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_port_on_a_gateway_listener" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets            = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        load_balancer_type = "gateway"
        listeners          = { all = { port = 443, forward = { target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_listener_port_out_of_range" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { port = 65536, certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", fixed_response = { status_code = "404" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_two_listeners_on_one_port" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          a = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", fixed_response = { status_code = "404" } }
          b = { port = 443, certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", fixed_response = { status_code = "404" } }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_listener_on_the_port_of_the_redirect" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", fixed_response = { status_code = "404" } }
          http  = { port = 80, protocol = "HTTP", fixed_response = { status_code = "404" } }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_https_listener_without_a_certificate" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { fixed_response = { status_code = "404" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_tls_listener_without_a_certificate" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets            = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups    = ["sg-0123456789abcdef0"]
        load_balancer_type = "network"
        listeners          = { tls = { forward = { target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_mutual_tls_without_a_trust_store" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn       = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response        = { status_code = "404" }
            mutual_authentication = { mode = "verify" }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_unknown_response_header" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn  = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response   = { status_code = "404" }
            response_headers = { "X-Powered-By" = "nothing" }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_unknown_request_header" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn      = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response       = { status_code = "404" }
            request_header_names = { "X-Forwarded-For" = "X-Client" }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_listener_without_an_action" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000" } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_listener_with_two_actions" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            redirect        = { host = "www.example.com" }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_two_ways_to_sign_in" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn      = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response       = { status_code = "404" }
            jwt_validation       = { issuer = "https://login.example.com", jwks_endpoint = "https://login.example.com/keys" }
            authenticate_cognito = { user_pool_arn = "arn:aws:cognito-idp:eu-west-2:111122223333:userpool/eu-west-2_example01", user_pool_client_id = "example", user_pool_domain = "users" }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_signing_in_over_http" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          http = {
            port           = 8080
            protocol       = "HTTP"
            jwt_validation = { issuer = "https://login.example.com", jwks_endpoint = "https://login.example.com/keys" }
            forward        = { target_group = "tg-ldo-euw2-tst-001" }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_redirect_on_a_network_load_balancer" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets            = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups    = ["sg-0123456789abcdef0"]
        load_balancer_type = "network"
        listeners          = { tcp = { protocol = "TCP", redirect = {} } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_forward_to_nowhere" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", forward = {} } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_forward_to_a_key_and_an_arn" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", forward = { target_group = "tg-ldo-euw2-tst-001", target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/blue/0123456789abcdef" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_weight_that_is_too_high" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", forward = { target_groups = [{ target_group = "tg-ldo-euw2-tst-001", weight = 1000 }] } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_forward_to_an_unknown_target_group" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", forward = { target_group = "tg-ldo-euw2-tst-009" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_forward_to_a_target_group_of_the_wrong_kind" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets            = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups    = ["sg-0123456789abcdef0"]
        load_balancer_type = "network"
        listeners          = { tcp = { protocol = "TCP", forward = { target_group = "tg-ldo-euw2-tst-001" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_an_unknown_redirect_status_code" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", redirect = { host = "www.example.com", status_code = "HTTP_308" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_fixed_response_with_a_3xx_code" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners       = { https = { certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000", fixed_response = { status_code = "301" } } }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_priority_out_of_range" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              a = { priority = 0, conditions = [{ path_pattern = { values = ["/a"] } }], fixed_response = { status_code = "200" } }
            }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_two_rules_with_one_priority" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              a = { priority = 1, conditions = [{ path_pattern = { values = ["/a"] } }], fixed_response = { status_code = "200" } }
              b = { priority = 1, conditions = [{ path_pattern = { values = ["/a"] } }], fixed_response = { status_code = "200" } }
            }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_rule_without_conditions" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              a = { priority = 1, conditions = [], fixed_response = { status_code = "200" } }
            }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_two_kinds_in_one_condition" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              a = { priority = 1, conditions = [{ path_pattern = { values = ["/a"] }, host_header = { values = ["a.example.com"] } }], fixed_response = { status_code = "200" } }
            }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_condition_without_values" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              a = { priority = 1, conditions = [{ path_pattern = {} }], fixed_response = { status_code = "200" } }
            }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_rule_without_an_action" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              a = { priority = 1, conditions = [{ path_pattern = { values = ["/a"] } }] }
            }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_rule_that_forwards_to_an_unknown_target_group" {
  command = plan

  variables {
    load_balancers = {
      "alb-ldo-euw2-tst-001" = {
        subnets         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_groups = ["sg-0123456789abcdef0"]
        listeners = {
          https = {
            certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
            fixed_response  = { status_code = "404" }
            rules = {
              a = { priority = 1, conditions = [{ path_pattern = { values = ["/a"] } }], forward = { target_group = "tg-ldo-euw2-tst-009" } }
            }
          }
        }
      }
    }
  }

  expect_failures = [var.load_balancers]
}

run "refuses_a_target_group_name_with_an_underscore" {
  command = plan

  variables {
    target_groups  = { "tg_ldo_euw2_tst_001" = { port = 80, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_an_unknown_target_type" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { target_type = "container", port = 80, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_an_unknown_target_group_protocol" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { protocol = "HTTP2", port = 80, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_http_to_an_application_load_balancer" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { target_type = "alb", port = 80, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_protocol_version_on_tcp" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { protocol = "TCP", protocol_version = "GRPC", port = 80, vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_target_group_without_a_port" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { vpc_id = "vpc-0123456789abcdef0" } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_target_group_without_a_vpc" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80 } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_deregistration_delay_that_is_too_long" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", deregistration_delay = 3601 } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_slow_start_that_is_too_short" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", slow_start = 10 } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_threshold_out_of_range" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", health_check = { unhealthy_threshold = 1 } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_an_interval_out_of_range" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", health_check = { interval = 301 } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_an_unknown_health_check_port" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", health_check = { port = "http" } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_tcp_health_check_for_http" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", health_check = { protocol = "TCP" } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_health_check_path_without_a_slash" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", health_check = { path = "health" } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_target_name_with_a_slash" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", targets = { "a/b" = { target_id = "i-0123456789abcdef0" } } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_target_port_out_of_range" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", targets = { a = { target_id = "i-0123456789abcdef0", port = 0 } } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_lambda_permission_on_an_instance_group" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { port = 80, vpc_id = "vpc-0123456789abcdef0", lambda_permission = true } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}

run "refuses_a_lambda_permission_for_something_else" {
  command = plan

  variables {
    target_groups  = { "tg-ldo-euw2-tst-001" = { target_type = "lambda", lambda_permission = true, targets = { a = { target_id = "lambda-ldo-euw2-tst-001" } } } }
    load_balancers = {}
  }

  expect_failures = [var.target_groups]
}
