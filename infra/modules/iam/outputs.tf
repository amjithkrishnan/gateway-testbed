output "ecs_task_execution_role_arn" {
  description = "Use as execution_role_arn in every ECS task definition."
  value       = aws_iam_role.ecs_task_execution.arn
}

output "ecs_instance_profile_name" {
  description = "Use in the launch template of the ECS cluster's EC2 hosts."
  value       = aws_iam_instance_profile.ecs_instance.name
}

output "loadgen_instance_profile_name" {
  description = "Use on the k6 load generator EC2 instance."
  value       = aws_iam_instance_profile.loadgen.name
}

output "monitoring_instance_profile_name" {
  description = "Use on the Prometheus/Grafana EC2 instance."
  value       = aws_iam_instance_profile.monitoring.name
}

output "apigw_cloudwatch_role_arn" {
  description = "Role API Gateway uses to write access logs (null if not managed here)."
  value       = var.manage_apigw_account_role ? aws_iam_role.apigw_cloudwatch[0].arn : null
}
