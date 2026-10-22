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
  type = string
}

variable "cluster_name" {
  type = string
}

variable "host_role" {
  type    = string
  default = "kong"
}

variable "execution_role_arn" {
  type = string
}

variable "namespace_id" {
  description = "Cloud Map private DNS namespace; Kong registers as kong.<namespace>."
  type        = string
}

variable "image" {
  description = "Kong Gateway OSS image with a fixed tag (official image mirrored on ECR Public)."
  type        = string
  default     = "public.ecr.aws/docker/library/kong:3.9.1"
}

variable "task_cpu" {
  description = "Same as Spring Cloud Gateway (2048 = 2 vCPU = the whole host)."
  type        = number
  default     = 2048
}

variable "task_memory" {
  type    = number
  default = 3072
}

variable "backend_nlb_dns" {
  type = string
}

variable "rate_limit_rps" {
  type = number
}

variable "client_ids" {
  description = "Cognito machine client ids: { reader = ..., writer = ..., admin = ... }"
  type        = map(string)
}

variable "user_client_id" {
  type = string
}

variable "user_pool_id" {
  description = "Current Cognito user pool id (to detect a stale key file)."
  type        = string
}

variable "cognito_access_key_pem" {
  description = "PEM public key that signs Cognito access tokens (from gateways/kong/cognito-key.json)."
  type        = string
}

variable "cognito_key_pool_id" {
  description = "User pool id recorded in gateways/kong/cognito-key.json."
  type        = string
}

variable "tls_cert_pem" {
  type = string
}

variable "tls_key_parameter_arn" {
  type = string
}

variable "namespace_name" {
  type = string
}

variable "hardened" {
  description = "false = default Kong configuration; true = adds owner check (API1) and body validation (API3) with the post-function plugin."
  type        = bool
  default     = false
}
