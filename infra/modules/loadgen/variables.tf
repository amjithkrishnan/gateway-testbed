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

variable "subnet_id" {
  description = "Primary private subnet (same AZ as the gateways and backend)."
  type        = string
}

variable "instance_type" {
  description = "Compute-optimised; c5.xlarge (4 vCPU) for the campaign. Free plan: c7i-flex.large."
  type        = string
  default     = "c5.xlarge"
}

variable "instance_profile_name" {
  type = string
}

variable "k6_version" {
  type    = string
  default = "v1.8.0"
}
