output "arn_suffixes" {
  description = "Map of load balancer name to the end of its ARN: what CloudWatch metrics take as the LoadBalancer dimension."
  value       = { for name, lb in aws_lb.this : name => lb.arn_suffix }
}

output "arns" {
  description = "Map of load balancer name to ARN: what a WAF association or an alarm takes."
  value       = { for name, lb in aws_lb.this : name => lb.arn }
}

output "dns_names" {
  description = "Map of load balancer name to DNS name: what an alias record points at, with zone_ids."
  value       = { for name, lb in aws_lb.this : name => lb.dns_name }
}

output "ids" {
  description = "Map of load balancer name to id, which is the ARN."
  value       = { for name, lb in aws_lb.this : name => lb.id }
}

output "listener_arns" {
  description = "Map of `<load balancer>/<listener>` to the ARN of the listener. The one that redirect_http_to_https adds is `<load balancer>/http-redirect`."
  value       = { for key, listener in aws_lb_listener.this : key => listener.arn }
}

output "listener_rule_arns" {
  description = "Map of `<load balancer>/<listener>/<rule>` to the ARN of the rule."
  value       = { for key, rule in aws_lb_listener_rule.this : key => rule.arn }
}

output "load_balancers" {
  description = "Map of load balancer name to the full load balancer resource."
  value       = aws_lb.this
}

output "target_group_arn_suffixes" {
  description = "Map of target group name to the end of its ARN: what CloudWatch metrics take as the TargetGroup dimension."
  value       = { for name, group in aws_lb_target_group.this : name => group.arn_suffix }
}

output "target_group_arns" {
  description = "Map of target group name to ARN: what an Auto Scaling group or an Amazon ECS service takes."
  value       = { for name, group in aws_lb_target_group.this : name => group.arn }
}

output "target_group_names" {
  description = "Map of target group name to the name AWS has for it."
  value       = { for name, group in aws_lb_target_group.this : name => group.name }
}

output "target_groups" {
  description = "Map of target group name to the full target group resource."
  value       = aws_lb_target_group.this
}

output "zone_ids" {
  description = "Map of load balancer name to the id of the Route 53 hosted zone that its DNS name is in: what an alias record takes."
  value       = { for name, lb in aws_lb.this : name => lb.zone_id }
}
