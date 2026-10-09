variable "name_prefix" {
  type    = string
  default = "testbed"
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "region" {
  description = "AWS region (used for the S3 endpoint service name)."
  type        = string
}
