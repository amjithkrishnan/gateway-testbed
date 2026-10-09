variable "name_prefix" {
  description = "Prefix for every IAM role and instance profile name."
  type        = string
  default     = "testbed"
}

variable "results_bucket_arn" {
  description = "ARN of the S3 bucket where the load generator uploads raw results."
  type        = string
}

variable "manage_apigw_account_role" {
  description = "Create the account-level CloudWatch role for API Gateway access logs. Set false if another stack already manages it."
  type        = bool
  default     = true
}
