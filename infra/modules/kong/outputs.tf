output "url" {
  description = "Kong proxy base URL inside the VPC."
  value       = "https://kong.${var.namespace_name}:8443"
}

output "declarative_config" {
  description = "The exact Kong configuration under test (for the thesis appendix)."
  value       = yamlencode(local.declarative)
}

output "service_name" {
  value = aws_ecs_service.this.name
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.this.name
}
