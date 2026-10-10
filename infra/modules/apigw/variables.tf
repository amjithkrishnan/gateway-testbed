variable "name_prefix" {
  type    = string
  default = "testbed"
}

variable "region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "subnet_id" {
  description = "Primary private subnet (same AZ as the backend and load generator)."
  type        = string
}

variable "nlb_arn" {
  type = string
}

variable "nlb_dns_name" {
  type = string
}

variable "user_pool_arn" {
  type = string
}

variable "resource_server_identifier" {
  type    = string
  default = "testbed"
}

variable "stage_name" {
  type    = string
  default = "v1"
}

variable "throttle_rate_limit" {
  description = "Steady-state requests per second for the stage. Must match Kong and Spring Cloud Gateway. The pilot (Phase 10) fixes the final value."
  type        = number
  default     = 100
}

variable "throttle_burst_limit" {
  description = "Token-bucket burst size for the stage."
  type        = number
  default     = 100
}

variable "enable_access_logs" {
  description = "JSON access logs to CloudWatch. Useful for debugging; costs per GB ingested under heavy load. Keep the same on/off choice for all measurement runs."
  type        = bool
  default     = false
}
