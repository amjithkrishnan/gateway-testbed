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
  description = "Private subnet in the primary AZ (tasks and NLB)."
  type        = string
}

variable "cluster_name" {
  type = string
}

variable "host_role" {
  description = "ECS instance attribute 'role' of the hosts this service may run on."
  type        = string
  default     = "backend"
}

variable "execution_role_arn" {
  type = string
}

variable "image" {
  description = "Full ECR image URI with a fixed tag, e.g. <account>.dkr.ecr.eu-west-1.amazonaws.com/gateway-testbed-backend:1.0.0"
  type        = string
}

variable "task_count" {
  type    = number
  default = 2
}

variable "task_cpu" {
  description = "CPU units per task (1024 = 1 vCPU)."
  type        = number
  default     = 1024
}

variable "task_memory" {
  description = "Memory (MiB) per task."
  type        = number
  default     = 1024
}

variable "java_opts" {
  type    = string
  default = "-Xms512m -Xmx512m -XX:+UseG1GC -XX:+ExitOnOutOfMemoryError"
}
