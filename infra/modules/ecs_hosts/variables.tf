variable "name_prefix" {
  type    = string
  default = "testbed"
}

variable "role" {
  description = "Workload these hosts serve: backend, kong or scg. Becomes the ECS instance attribute 'role'."
  type        = string
}

variable "cluster_name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_id" {
  description = "Private subnet in the primary AZ."
  type        = string
}

variable "instance_type" {
  type    = string
  default = "c5.large"
}

variable "host_count" {
  type    = number
  default = 1
}

variable "instance_profile_name" {
  description = "ECS container-instance profile from the iam module."
  type        = string
}
