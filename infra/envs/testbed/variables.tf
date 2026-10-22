variable "region" {
  description = "AWS region for the whole test-bed."
  type        = string
  default     = "eu-west-1"
}

variable "name_prefix" {
  description = "Prefix for resource names."
  type        = string
  default     = "testbed"
}

variable "budget_limit_usd" {
  description = "Monthly cost budget in US dollars. Alerts fire at 50% and 80% of actual spend, and at 100% of forecast."
  type        = number
  default     = 50
}

variable "budget_email" {
  description = "Email address that receives budget alerts."
  type        = string
}

variable "backend_image" {
  description = "Backend image in ECR with a fixed tag."
  type        = string
}

variable "backend_instance_type" {
  description = "EC2 type for the backend host (2 backend tasks of 1 vCPU / 1 GB each fit on a c5.large)."
  type        = string
  default     = "c5.large"
}

variable "enable_test_instance" {
  description = "Create a small instance inside the VPC for manual checks via Session Manager."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------- Phase 4+ (shared by all gateways)

variable "rate_limit_rps" {
  description = "Rate limit in requests per second, identical on every gateway. Fixed after the pilot."
  type        = number
  default     = 100
}

variable "rate_limit_burst" {
  description = "Burst allowance, identical on every gateway."
  type        = number
  default     = 100
}

variable "apigw_access_logs" {
  description = "Turn on API Gateway access logs (debugging). Keep the same choice for all measurement runs."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- Phase 5+ (self-hosted gateways)

variable "gateway_instance_type" {
  description = "EC2 type for each self-hosted gateway host (Kong, Spring Cloud Gateway). Must be the same for both; use the same family as the backend."
  type        = string
  default     = "c5.large"
}

variable "kong_image" {
  description = "Kong Gateway OSS image, fixed tag."
  type        = string
  default     = "public.ecr.aws/docker/library/kong:3.9.1"
}

variable "scg_image" {
  description = "Spring Cloud Gateway image in ECR, e.g. <account>.dkr.ecr.eu-west-1.amazonaws.com/gateway-testbed-scg:1.0.0. Leave empty to skip SCG."
  type        = string
  default     = ""
}

variable "scg_hardened" {
  description = "false = default SCG configuration; true = adds owner check (API1) and strict body validation (API3)."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- Phase 8

variable "enable_loadgen" {
  type    = bool
  default = true
}

variable "loadgen_instance_type" {
  description = "c5.xlarge for the campaign (after upgrading to the Paid plan); c7i-flex.large on the Free plan."
  type        = string
  default     = "c5.xlarge"
}

variable "kong_hardened" {
  description = "false = default Kong configuration; true = adds owner check (API1) and body validation (API3) via the post-function plugin."
  type        = bool
  default     = false
}

# ---------------------------------------------------------------- Phase 10 (pilot may change these)

variable "backend_host_count" {
  description = "Backend EC2 hosts. A c5.large holds 2 awsvpc tasks, so hosts = tasks / 2."
  type        = number
  default     = 1
}

variable "backend_task_count" {
  description = "Backend tasks (1 vCPU each). Raise if the pilot shows the backend saturating before the gateways."
  type        = number
  default     = 2
}
