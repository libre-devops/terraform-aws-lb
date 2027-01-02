# Test helper, not part of the module: a caller that makes the log bucket's policy from the module's
# outputs, a function that a target group invokes, and a network load balancer in front of the
# application one, all in one apply. Terraform refuses it as a cycle if the statements wait for a load
# balancer, and refuses the plan if the module has to know an ARN to decide what it makes.
terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  # Declared here so that the test's mocked provider is the one used. Without it Terraform starts
  # the real provider, which looks for credentials.
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.61.0, < 7.0.0"
    }
  }
}

module "bucket" {
  source = "./takes_statements"

  policy_statements = concat(
    module.alb.log_bucket_policy_statements["s3-ldo-euw2-tst-logs"],
    module.tls.log_bucket_policy_statements["s3-ldo-euw2-tst-logs"],
  )
}

resource "aws_lambda_function" "this" {
  function_name = "lambda-ldo-euw2-tst-001"
  role          = "arn:aws:iam::111122223333:role/role-ldo-tst-001"
  package_type  = "Image"
  image_uri     = "111122223333.dkr.ecr.eu-west-2.amazonaws.com/app:1"
}

module "alb" {
  source = "../../"

  target_groups = {
    "tg-ldo-euw2-tst-app" = {
      target_type       = "lambda"
      lambda_permission = true
      targets           = { app = { target_id = aws_lambda_function.this.arn } }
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
          forward         = { target_group = "tg-ldo-euw2-tst-app" }
        }
      }
    }
  }

  wait_for = module.bucket.policies
}

# A second call that logs to the same bucket.
module "tls" {
  source = "../../"

  load_balancers = {
    "nlb-ldo-euw2-tst-002" = {
      load_balancer_type         = "network"
      subnets                    = ["subnet-0123456789abcdef0"]
      security_groups            = ["sg-0123456789abcdef1"]
      enable_deletion_protection = true
      access_logs                = { bucket = "s3-ldo-euw2-tst-logs", prefix = "network" }

      listeners = {
        tls = {
          certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/00000000-0000-0000-0000-000000000000"
          forward         = { target_group_arn = "arn:aws:elasticloadbalancing:eu-west-2:111122223333:targetgroup/elsewhere/0123456789abcdef" }
        }
      }
    }
  }

  wait_for = module.bucket.policies
}

# In front of the application load balancer. Its listener is TCP, which AWS does not log.
module "nlb" {
  source = "../../"

  target_groups = {
    "tg-ldo-euw2-tst-alb" = {
      target_type = "alb"
      protocol    = "TCP"
      port        = 443
      vpc_id      = "vpc-0123456789abcdef0"
      targets     = { alb = { target_id = module.alb.listeners["alb-ldo-euw2-tst-001/https"].load_balancer_arn } }
    }
  }

  load_balancers = {
    "nlb-ldo-euw2-tst-001" = {
      load_balancer_type         = "network"
      subnets                    = ["subnet-0123456789abcdef0"]
      security_groups            = ["sg-0123456789abcdef1"]
      enable_deletion_protection = true

      listeners = {
        https = { protocol = "TCP", forward = { target_group = "tg-ldo-euw2-tst-alb" } }
      }
    }
  }
}

output "alb_arn" {
  description = "ARN of the application load balancer."
  value       = module.alb.arns["alb-ldo-euw2-tst-001"]
}

output "bucket_statements" {
  description = "The statements as the bucket module has them."
  value       = module.bucket.statements
}

output "listeners" {
  description = "The listeners of the application load balancer."
  value       = module.alb.listeners
}

output "urls" {
  description = "Where both load balancers answer."
  value       = merge(module.alb.urls, module.nlb.urls)
}
