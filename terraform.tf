terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    # ip_address_type in the source_ip condition of aws_lb_listener_rule arrived in 6.61.0.
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.61.0, < 7.0.0"
    }
  }
}
