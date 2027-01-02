output "arn_suffixes" {
  description = "Map of load balancer name to the end of its ARN, which has no account id in it."
  value       = merge(module.lb.arn_suffixes, module.nlb.arn_suffixes)
}

output "ask_function_name" {
  description = "Name of the function that asks the load balancers from inside the VPC."
  value       = module.lambda_function.function_names[local.ask_function]
}

output "dns_names" {
  description = "Map of load balancer name to DNS name."
  value       = merge(module.lb.dns_names, module.nlb.dns_names)
}

output "lambda_target" {
  description = "The function that a load balancer invokes, and the ARN of the target group that may."
  value = {
    function_name    = module.lambda_function.function_names[local.app_function]
    target_group_arn = module.lb.target_group_arns[local.app_target_group]
  }
  sensitive = true
}

output "log_bucket" {
  description = "Name of the bucket that the logs go to."
  value       = module.s3.ids[local.log_bucket]
}

output "target_group_names" {
  description = "Map of target group name to the name AWS has for it."
  value       = merge(module.lb.target_group_names, module.nlb.target_group_names)
}

output "urls" {
  description = "Map of `<load balancer>/<listener>` to where it answers, from inside the VPC."
  value       = merge(module.lb.urls, module.nlb.urls)
}

output "zone_ids" {
  description = "Map of load balancer name to the id of the hosted zone that its DNS name is in."
  value       = merge(module.lb.zone_ids, module.nlb.zone_ids)
}
