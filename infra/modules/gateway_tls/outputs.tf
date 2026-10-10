output "cert_pem" {
  description = "Public certificate (not secret)."
  value       = tls_self_signed_cert.gateway.cert_pem
}

output "cert_parameter_arn" {
  value = aws_ssm_parameter.cert.arn
}

output "key_parameter_arn" {
  description = "SSM SecureString holding the private key; pass to ECS as a container secret."
  value       = aws_ssm_parameter.key.arn
}
