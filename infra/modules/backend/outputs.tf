output "nlb_dns_name" {
  description = "Internal DNS name: every gateway and the baseline call http://<this>:8080"
  value       = aws_lb.this.dns_name
}

output "nlb_arn" {
  description = "Needed later for the AWS API Gateway VPC link."
  value       = aws_lb.this.arn
}

output "service_name" {
  value = aws_ecs_service.this.name
}

output "task_security_group_id" {
  value = aws_security_group.tasks.id
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.this.name
}
