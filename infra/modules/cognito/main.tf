# Identity provider shared by all three gateways (Phase 3).
#
# - One user pool, one OAuth domain, one resource server "testbed" with three scopes.
# - Machine clients (client-credentials grant) for the load and authorisation tests:
#     reader -> items.read | writer -> items.read items.write | admin -> all three
# - One user client (USER_PASSWORD_AUTH, no secret) with test users user1 and user2, used
#   for the OWASP API1 (object-level authorisation) tests. Their usernames match the
#   backend's seeded user ids, so /api/users/user1/orders belongs to user1.
# - Every value a script or gateway needs is also written to SSM Parameter Store under
#   /<prefix>/cognito/..., secrets as SecureString, so nothing is copied by hand.
#
# Tokens are RS256-signed JWTs; gateways validate them against the JWKS URI.

data "aws_caller_identity" "current" {}

locals {
  p           = var.name_prefix
  rs_id       = "testbed"
  issuer      = "https://cognito-idp.${var.region}.amazonaws.com/${aws_cognito_user_pool.this.id}"
  domain_host = "${aws_cognito_user_pool_domain.this.domain}.auth.${var.region}.amazoncognito.com"

  machine_clients = {
    reader = ["items.read"]
    writer = ["items.read", "items.write"]
    admin  = ["items.read", "items.write", "admin"]
  }
}

# ---------------------------------------------------------------- user pool and domain

resource "aws_cognito_user_pool" "this" {
  name                = "${local.p}-users"
  deletion_protection = "INACTIVE" # so terraform destroy works

  username_configuration {
    case_sensitive = false
  }

  admin_create_user_config {
    allow_admin_create_user_only = true # no self sign-up
  }

  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = false
    temporary_password_validity_days = 1
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "admin_only"
      priority = 1
    }
  }

  mfa_configuration = "OFF"
}

resource "aws_cognito_user_pool_domain" "this" {
  # Must be unique in the region; the account id makes it so.
  domain       = "${local.p}-${data.aws_caller_identity.current.account_id}"
  user_pool_id = aws_cognito_user_pool.this.id
}

resource "aws_cognito_resource_server" "this" {
  identifier   = local.rs_id
  name         = "${local.p}-api"
  user_pool_id = aws_cognito_user_pool.this.id

  scope {
    scope_name        = "items.read"
    scope_description = "Read items (GET /api/items, /api/compute)"
  }
  scope {
    scope_name        = "items.write"
    scope_description = "Create items (POST /api/items)"
  }
  scope {
    scope_name        = "admin"
    scope_description = "Admin endpoints (/api/admin/*)"
  }
}

# ---------------------------------------------------------------- machine clients

resource "aws_cognito_user_pool_client" "machine" {
  for_each     = local.machine_clients
  name         = "${local.p}-${each.key}"
  user_pool_id = aws_cognito_user_pool.this.id

  generate_secret                      = true
  allowed_oauth_flows                  = ["client_credentials"]
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_scopes                 = [for s in each.value : "${local.rs_id}/${s}"]
  supported_identity_providers         = ["COGNITO"]
  explicit_auth_flows                  = ["ALLOW_REFRESH_TOKEN_AUTH"]

  access_token_validity  = var.access_token_minutes
  id_token_validity      = var.access_token_minutes
  refresh_token_validity = 1
  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }

  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true

  depends_on = [aws_cognito_resource_server.this]
}

# ---------------------------------------------------------------- user client and test users

resource "aws_cognito_user_pool_client" "user" {
  name         = "${local.p}-user"
  user_pool_id = aws_cognito_user_pool.this.id

  generate_secret     = false
  explicit_auth_flows = ["ALLOW_USER_PASSWORD_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]

  access_token_validity  = var.access_token_minutes
  id_token_validity      = var.access_token_minutes
  refresh_token_validity = 1
  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }

  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true
}

resource "random_password" "user" {
  for_each         = toset(var.test_users)
  length           = 20
  special          = true
  override_special = "-_" # safe in JSON, PowerShell and bash without quoting tricks
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
}

resource "aws_cognito_user" "test" {
  for_each       = toset(var.test_users)
  user_pool_id   = aws_cognito_user_pool.this.id
  username       = each.key
  password       = random_password.user[each.key].result # permanent: no forced change
  message_action = "SUPPRESS"                            # no invitation email
}

# ---------------------------------------------------------------- SSM parameters

resource "aws_ssm_parameter" "plain" {
  for_each = {
    "user_pool_id"    = aws_cognito_user_pool.this.id
    "issuer"          = local.issuer
    "jwks_uri"        = "${local.issuer}/.well-known/jwks.json"
    "token_endpoint"  = "https://${local.domain_host}/oauth2/token"
    "clients/user/id" = aws_cognito_user_pool_client.user.id
  }
  name  = "/${local.p}/cognito/${each.key}"
  type  = "String"
  value = each.value
}

resource "aws_ssm_parameter" "client_id" {
  for_each = aws_cognito_user_pool_client.machine
  name     = "/${local.p}/cognito/clients/${each.key}/id"
  type     = "String"
  value    = each.value.id
}

resource "aws_ssm_parameter" "client_secret" {
  for_each = aws_cognito_user_pool_client.machine
  name     = "/${local.p}/cognito/clients/${each.key}/secret"
  type     = "SecureString"
  value    = each.value.client_secret
}

resource "aws_ssm_parameter" "user_password" {
  for_each = random_password.user
  name     = "/${local.p}/cognito/users/${each.key}/password"
  type     = "SecureString"
  value    = each.value.result
}
