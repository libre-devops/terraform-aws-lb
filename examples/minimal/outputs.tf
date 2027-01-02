output "arn_suffixes" {
  description = "Map of load balancer name to the end of its ARN, which has no account id in it."
  value       = module.lb.arn_suffixes
}

output "dns_names" {
  description = "Map of load balancer name to DNS name."
  value       = module.lb.dns_names
}

output "target_group_names" {
  description = "Map of target group name to the name AWS has for it."
  value       = module.lb.target_group_names
}

output "urls" {
  description = "Map of `<load balancer>/<listener>` to where it answers, from inside the VPC."
  value       = module.lb.urls
}
