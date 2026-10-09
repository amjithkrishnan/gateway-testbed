output "user_pool_id" {
  value = aws_cognito_user_pool.this.id
}

output "user_pool_arn" {
  description = "Needed by the API Gateway Cognito authoriser (Phase 4)."
  value       = aws_cognito_user_pool.this.arn
}

output "issuer" {
  description = "Expected iss claim. Kong and Spring Cloud Gateway validate against this."
  value       = local.issuer
}

output "jwks_uri" {
  value = "${local.issuer}/.well-known/jwks.json"
}

output "token_endpoint" {
  value = "https://${local.domain_host}/oauth2/token"
}

output "resource_server_identifier" {
  value = aws_cognito_resource_server.this.identifier
}

output "machine_client_ids" {
  description = "Client ids (not secret). Kong uses them as JWT credential keys (key_claim_name = client_id)."
  value       = { for k, c in aws_cognito_user_pool_client.machine : k => c.id }
}

output "user_client_id" {
  value = aws_cognito_user_pool_client.user.id
}
