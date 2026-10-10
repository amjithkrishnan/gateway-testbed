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
  default = "scg"
}

variable "execution_role_arn" {
  type = string
}

variable "namespace_id" {
  type = string
}

variable "namespace_name" {
  type = string
}

variable "image" {
  description = "Spring Cloud Gateway image in ECR with a fixed tag."
  type        = string
}

variable "redis_image" {
  description = "Redis sidecar image (7.2 = last BSD-licensed line)."
  type        = string
  default     = "public.ecr.aws/docker/library/redis:7.2-alpine"
}

variable "task_cpu" {
  description = "Same as Kong: 2048 = the whole 2-vCPU host (SCG gets 1920, Redis 128)."
  type        = number
  default     = 2048
}

variable "task_memory" {
  type    = number
  default = 3072
}

variable "java_opts" {
  type    = string
  default = "-Xms1024m -Xmx1024m -XX:+UseG1GC -XX:+ExitOnOutOfMemoryError"
}

variable "backend_nlb_dns" {
  type = string
}

variable "cognito_issuer" {
  type = string
}

variable "rate_limit_rps" {
  type = number
}

variable "rate_limit_burst" {
  type = number
}

variable "hardened" {
  description = "false = default configuration; true = adds the owner check (API1) and strict body validation (API3)."
  type        = bool
  default     = false
}

variable "tls_cert_pem" {
  type = string
}

variable "tls_key_parameter_arn" {
  type = string
}
