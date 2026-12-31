output "arn_suffixes" {
  description = "Map of load balancer name to the end of its ARN, which has no account id in it."
  value       = module.lb.arn_suffixes
}

output "dns_names" {
  description = "Map of load balancer name to DNS name."
  value       = module.lb.dns_names
}
