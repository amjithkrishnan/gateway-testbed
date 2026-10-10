variable "name_prefix" {
  type    = string
  default = "testbed"
}

variable "dns_namespace" {
  description = "Private DNS namespace of the gateways, e.g. testbed.internal"
  type        = string
}

variable "gateway_names" {
  type    = list(string)
  default = ["kong", "scg"]
}
