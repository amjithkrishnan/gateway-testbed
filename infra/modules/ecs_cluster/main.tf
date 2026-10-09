# One ECS cluster shared by the backend, Kong and Spring Cloud Gateway.
# Each workload gets its own EC2 host group (module "ecs_hosts"), so the gateways never
# compete with the backend for CPU.

resource "aws_ecs_cluster" "this" {
  name = "${var.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled" # per-task CPU/memory in CloudWatch (operational-overhead measures)
  }
}

output "cluster_name" {
  value = aws_ecs_cluster.this.name
}

output "cluster_arn" {
  value = aws_ecs_cluster.this.arn
}

variable "name_prefix" {
  type    = string
  default = "testbed"
}
