output "dns_names" {
  description = "Map of load balancer name to DNS name."
  value       = module.lb.dns_names
}

output "urls" {
  description = "Map of `<load balancer>/<listener>` to where it answers, from inside the VPC."
  value       = module.lb.urls
}
