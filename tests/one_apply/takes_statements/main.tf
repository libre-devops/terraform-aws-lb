# Test helper, not part of the module: stands in for libre-devops/s3-bucket/aws, whose policy_statements
# has this type. Its output is not known until apply, like the policy of a bucket.
terraform {
  required_version = ">= 1.17.0, < 2.0.0"
}

variable "policy_statements" {
  description = "As in libre-devops/s3-bucket/aws."
  type = list(object({
    sid       = optional(string)
    effect    = optional(string, "Allow")
    actions   = list(string)
    resources = optional(list(string))
    principals = list(object({
      type        = string
      identifiers = list(string)
    }))
    conditions = optional(list(object({
      test     = string
      variable = string
      values   = list(string)
    })), [])
  }))
}

resource "terraform_data" "this" {
  input = var.policy_statements
}

output "policies" {
  description = "Known only after apply."
  value       = { "s3-ldo-euw2-tst-logs" = jsonencode(terraform_data.this.output) }
}

output "statements" {
  description = "The statements as they came in."
  value       = terraform_data.this.output
}
