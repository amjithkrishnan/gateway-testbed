variable "name_prefix" {
  type    = string
  default = "testbed"
}

variable "region" {
  type = string
}

variable "test_users" {
  description = "Test users for the API1 tests. Names must match backend user ids (user1..user50)."
  type        = list(string)
  default     = ["user1", "user2"]
}

variable "access_token_minutes" {
  description = "Access and ID token lifetime. 60 minutes covers one full measurement run, so one token per client per run is enough."
  type        = number
  default     = 60
}
