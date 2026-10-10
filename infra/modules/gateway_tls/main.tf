# One self-signed TLS certificate shared by the self-hosted gateways (Kong, Spring Cloud Gateway).
#
# Why self-signed: the test-bed is closed (VPC only) and the load generator skips certificate
# trust checks. Who signed a certificate does not change TLS processing cost; key type and
# protocol version do, so these match AWS API Gateway: RSA-2048, TLS 1.2 minimum.
# The private key lives in Terraform state (git-ignored) and in an SSM SecureString, from which
# ECS injects it into the gateway containers. It never appears in a task definition.

resource "tls_private_key" "gateway" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "gateway" {
  private_key_pem = tls_private_key.gateway.private_key_pem

  subject {
    common_name  = "gateway.${var.dns_namespace}"
    organization = "NCI MSc gateway test-bed"
  }

  dns_names = [for n in var.gateway_names : "${n}.${var.dns_namespace}"]

  validity_period_hours = 24 * 365
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]
}

resource "aws_ssm_parameter" "cert" {
  name  = "/${var.name_prefix}/tls/gateway_cert"
  type  = "String"
  value = tls_self_signed_cert.gateway.cert_pem
}

resource "aws_ssm_parameter" "key" {
  name  = "/${var.name_prefix}/tls/gateway_key"
  type  = "SecureString"
  value = tls_private_key.gateway.private_key_pem
}
