output "account_id" {
  value = data.aws_caller_identity.current.account_id
}

output "results_bucket" {
  value = aws_s3_bucket.results.bucket
}

output "ecs_task_execution_role_arn" {
  value = module.iam.ecs_task_execution_role_arn
}

output "ecs_instance_profile_name" {
  value = module.iam.ecs_instance_profile_name
}

output "loadgen_instance_profile_name" {
  value = module.iam.loadgen_instance_profile_name
}

output "monitoring_instance_profile_name" {
  value = module.iam.monitoring_instance_profile_name
}

output "vpc_id" {
  value = module.network.vpc_id
}

output "primary_az" {
  value = module.network.primary_az
}

output "ecs_cluster_name" {
  value = module.ecs_cluster.cluster_name
}

output "backend_nlb_dns" {
  description = "Backend address inside the VPC: http://<this>:8080"
  value       = module.backend.nlb_dns_name
}

output "test_instance_id" {
  value = var.enable_test_instance ? aws_instance.test[0].id : null
}

# ---------------------------------------------------------------- Phase 3

output "cognito_user_pool_id" {
  value = module.cognito.user_pool_id
}

output "cognito_issuer" {
  value = module.cognito.issuer
}

output "cognito_token_endpoint" {
  value = module.cognito.token_endpoint
}

output "cognito_machine_client_ids" {
  value = module.cognito.machine_client_ids
}

output "cognito_user_client_id" {
  value = module.cognito.user_client_id
}

# ---------------------------------------------------------------- Phase 4

output "apigw_invoke_url" {
  description = "AWS API Gateway base URL, reachable only from inside the VPC."
  value       = module.apigw.invoke_url
}

# ---------------------------------------------------------------- Phase 5

output "kong_url" {
  description = "Kong proxy base URL, reachable only from inside the VPC (self-signed TLS)."
  value       = module.kong.url
}

output "kong_declarative_config" {
  description = "Kong configuration under test. Save with: terraform output -raw kong_declarative_config > ..\\..\\..\\docs\\kong-config.yaml"
  value       = module.kong.declarative_config
}

# ---------------------------------------------------------------- Phase 6

output "scg_url" {
  description = "Spring Cloud Gateway base URL, reachable only from inside the VPC (self-signed TLS)."
  value       = try(module.scg[0].url, null)
}

# ---------------------------------------------------------------- Phase 8

output "loadgen_instance_id" {
  value = try(module.loadgen[0].instance_id, null)
}
