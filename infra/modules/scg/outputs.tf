output "url" {
  description = "SCG proxy base URL inside the VPC."
  value       = "https://scg.${var.namespace_name}:8443"
}

output "service_name" {
  value = aws_ecs_service.this.name
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.this.name
}
