# Gateway 1: AWS API Gateway (managed model). Phase 4.
#
#   load generator --HTTPS--> execute-api VPC endpoint --> private REST API (stage v1)
#        --> VPC link --> internal NLB :8080 --> backend tasks
#
# Security controls configured here (all native, no custom code):
#   API2  Cognito user-pool authoriser on every route except /api/ping
#   API5  OAuth scopes per method (items.read / items.write / admin)
#   API3  request body validation against the CreateItem model (additionalProperties: false)
#   API4  stage-level throttling (rate and burst from variables; the pilot fixes the values)
#   API9  only documented routes exist; /internal/* and /actuator/* are not routed
#   API1  NOT native: the authoriser cannot compare the username claim with {userId}.
#         Order routes only require a valid user access token.
# Caching is off. Execution logging is off (it adds latency); access logs are optional.

locals {
  name = "${var.name_prefix}-apigw"
  rs   = var.resource_server_identifier

  scope_read  = ["${local.rs}/items.read"]
  scope_write = ["${local.rs}/items.write"]
  scope_admin = ["${local.rs}/admin"]
  # User access tokens from USER_PASSWORD_AUTH carry only this scope. Listing it makes the
  # authoriser accept access tokens (a method with no scopes would expect an ID token).
  scope_user = ["aws.cognito.signin.user.admin"]

  backend = "http://${var.nlb_dns_name}:8080"
}

# ---------------------------------------------------------------- private endpoint

resource "aws_security_group" "endpoint" {
  name        = "${local.name}-endpoint"
  description = "execute-api VPC endpoint: HTTPS from inside the VPC"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTPS from load generator, test instance and security harness"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_vpc_endpoint" "execute_api" {
  vpc_id              = var.vpc_id
  service_name        = "com.amazonaws.${var.region}.execute-api"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [var.subnet_id] # same AZ as everything else
  security_group_ids  = [aws_security_group.endpoint.id]
  private_dns_enabled = true # https://<api-id>.execute-api.<region>.amazonaws.com resolves privately

  tags = { Name = "${local.name}-endpoint" }
}

# ---------------------------------------------------------------- VPC link to the backend NLB

resource "aws_api_gateway_vpc_link" "this" {
  name        = "${local.name}-link"
  target_arns = [var.nlb_arn]
}

# ---------------------------------------------------------------- REST API

resource "aws_api_gateway_rest_api" "this" {
  name        = local.name
  description = "Gateway test-bed: managed gateway under test"

  endpoint_configuration {
    types            = ["PRIVATE"]
    vpc_endpoint_ids = [aws_vpc_endpoint.execute_api.id]
  }

  # Hard ceiling on accepted body size is 10 MB (service limit); used by the API4 test.
}

data "aws_iam_policy_document" "private_api" {
  statement {
    sid     = "AllowFromTestbedEndpointOnly"
    effect  = "Allow"
    actions = ["execute-api:Invoke"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    resources = ["${aws_api_gateway_rest_api.this.execution_arn}/*"]
  }

  statement {
    sid     = "DenyOtherEndpoints"
    effect  = "Deny"
    actions = ["execute-api:Invoke"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    resources = ["${aws_api_gateway_rest_api.this.execution_arn}/*"]
    condition {
      test     = "StringNotEquals"
      variable = "aws:SourceVpce"
      values   = [aws_vpc_endpoint.execute_api.id]
    }
  }
}

resource "aws_api_gateway_rest_api_policy" "this" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  policy      = data.aws_iam_policy_document.private_api.json
}

resource "aws_api_gateway_authorizer" "cognito" {
  name            = "${local.name}-cognito"
  rest_api_id     = aws_api_gateway_rest_api.this.id
  type            = "COGNITO_USER_POOLS"
  provider_arns   = [var.user_pool_arn]
  identity_source = "method.request.header.Authorization"
}

# ---------------------------------------------------------------- resources (paths)

resource "aws_api_gateway_resource" "api" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_rest_api.this.root_resource_id
  path_part   = "api"
}

resource "aws_api_gateway_resource" "ping" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "ping"
}

resource "aws_api_gateway_resource" "items" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "items"
}

resource "aws_api_gateway_resource" "item_id" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.items.id
  path_part   = "{id}"
}

resource "aws_api_gateway_resource" "compute" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "compute"
}

resource "aws_api_gateway_resource" "users" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "users"
}

resource "aws_api_gateway_resource" "user_id" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.users.id
  path_part   = "{userId}"
}

resource "aws_api_gateway_resource" "orders" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.user_id.id
  path_part   = "orders"
}

resource "aws_api_gateway_resource" "order_id" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.orders.id
  path_part   = "{orderId}"
}

resource "aws_api_gateway_resource" "admin" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "admin"
}

resource "aws_api_gateway_resource" "admin_stats" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.admin.id
  path_part   = "stats"
}

resource "aws_api_gateway_resource" "admin_items" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.admin.id
  path_part   = "items"
}

resource "aws_api_gateway_resource" "admin_item_id" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  parent_id   = aws_api_gateway_resource.admin_items.id
  path_part   = "{id}"
}

# ---------------------------------------------------------------- body validation (API3)

resource "aws_api_gateway_model" "create_item" {
  rest_api_id  = aws_api_gateway_rest_api.this.id
  name         = "CreateItem"
  content_type = "application/json"
  # Same schema as backend/openapi.yaml (JSON Schema draft 4, which API Gateway uses).
  schema = jsonencode({
    "$schema"            = "http://json-schema.org/draft-04/schema#"
    title                = "CreateItem"
    type                 = "object"
    additionalProperties = false
    required             = ["name", "price"]
    properties = {
      name        = { type = "string", minLength = 1, maxLength = 100 }
      description = { type = "string", maxLength = 1000 }
      price       = { type = "number", minimum = 0 }
    }
  })
}

resource "aws_api_gateway_request_validator" "body" {
  rest_api_id                 = aws_api_gateway_rest_api.this.id
  name                        = "validate-body"
  validate_request_body       = true
  validate_request_parameters = false
}

# ---------------------------------------------------------------- methods and integrations

locals {
  # key => route definition. path = backend path with {param} placeholders.
  routes = {
    ping_get = {
      resource_id = aws_api_gateway_resource.ping.id, method = "GET", path = "/api/ping"
      scopes = null, params = [], validate = false
    }
    items_list = {
      resource_id = aws_api_gateway_resource.items.id, method = "GET", path = "/api/items"
      scopes = local.scope_read, params = [], validate = false
    }
    items_create = {
      resource_id = aws_api_gateway_resource.items.id, method = "POST", path = "/api/items"
      scopes = local.scope_write, params = [], validate = true
    }
    item_get = {
      resource_id = aws_api_gateway_resource.item_id.id, method = "GET", path = "/api/items/{id}"
      scopes = local.scope_read, params = ["id"], validate = false
    }
    compute_get = {
      resource_id = aws_api_gateway_resource.compute.id, method = "GET", path = "/api/compute"
      scopes = local.scope_read, params = [], validate = false
    }
    orders_list = {
      resource_id = aws_api_gateway_resource.orders.id, method = "GET", path = "/api/users/{userId}/orders"
      scopes = local.scope_user, params = ["userId"], validate = false
    }
    order_get = {
      resource_id = aws_api_gateway_resource.order_id.id, method = "GET", path = "/api/users/{userId}/orders/{orderId}"
      scopes = local.scope_user, params = ["userId", "orderId"], validate = false
    }
    admin_stats = {
      resource_id = aws_api_gateway_resource.admin_stats.id, method = "GET", path = "/api/admin/stats"
      scopes = local.scope_admin, params = [], validate = false
    }
    admin_delete = {
      resource_id = aws_api_gateway_resource.admin_item_id.id, method = "DELETE", path = "/api/admin/items/{id}"
      scopes = local.scope_admin, params = ["id"], validate = false
    }
  }
}

resource "aws_api_gateway_method" "this" {
  for_each    = local.routes
  rest_api_id = aws_api_gateway_rest_api.this.id
  resource_id = each.value.resource_id
  http_method = each.value.method

  authorization        = each.value.scopes == null ? "NONE" : "COGNITO_USER_POOLS"
  authorizer_id        = each.value.scopes == null ? null : aws_api_gateway_authorizer.cognito.id
  authorization_scopes = each.value.scopes

  request_parameters   = { for p in each.value.params : "method.request.path.${p}" => true }
  request_validator_id = each.value.validate ? aws_api_gateway_request_validator.body.id : null
  request_models       = each.value.validate ? { "application/json" = aws_api_gateway_model.create_item.name } : null
}

resource "aws_api_gateway_integration" "this" {
  for_each                = local.routes
  rest_api_id             = aws_api_gateway_rest_api.this.id
  resource_id             = each.value.resource_id
  http_method             = aws_api_gateway_method.this[each.key].http_method
  type                    = "HTTP_PROXY" # request and response pass through unchanged
  integration_http_method = each.value.method
  uri                     = "${local.backend}${each.value.path}"
  connection_type         = "VPC_LINK"
  connection_id           = aws_api_gateway_vpc_link.this.id
  timeout_milliseconds    = 29000

  request_parameters = {
    for p in each.value.params : "integration.request.path.${p}" => "method.request.path.${p}"
  }
}

# ---------------------------------------------------------------- deployment and stage

resource "aws_api_gateway_deployment" "this" {
  rest_api_id = aws_api_gateway_rest_api.this.id

  # Redeploy whenever anything that shapes the API changes.
  triggers = {
    redeployment = sha1(jsonencode([
      local.routes,
      [for m in aws_api_gateway_method.this : m.id],
      [for i in aws_api_gateway_integration.this : [i.id, i.uri]],
      aws_api_gateway_model.create_item.schema,
      aws_api_gateway_authorizer.cognito.id,
      aws_api_gateway_rest_api_policy.this.policy,
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }

  # A private API cannot be deployed before its resource policy exists.
  depends_on = [aws_api_gateway_rest_api_policy.this, aws_api_gateway_integration.this]
}

resource "aws_cloudwatch_log_group" "access" {
  count             = var.enable_access_logs ? 1 : 0
  name              = "/apigw/${local.name}/access"
  retention_in_days = 14
}

resource "aws_api_gateway_stage" "v1" {
  rest_api_id   = aws_api_gateway_rest_api.this.id
  deployment_id = aws_api_gateway_deployment.this.id
  stage_name    = var.stage_name

  cache_cluster_enabled = false
  xray_tracing_enabled  = false

  dynamic "access_log_settings" {
    for_each = var.enable_access_logs ? [1] : []
    content {
      destination_arn = aws_cloudwatch_log_group.access[0].arn
      format = jsonencode({
        requestId          = "$context.requestId"
        requestTime        = "$context.requestTimeEpoch"
        method             = "$context.httpMethod"
        path               = "$context.path"
        status             = "$context.status"
        responseLatency    = "$context.responseLatency"
        integrationLatency = "$context.integrationLatency"
        authorizerError    = "$context.authorizer.error"
        clientId           = "$context.authorizer.claims.client_id"
        error              = "$context.error.responseType"
      })
    }
  }
}

resource "aws_api_gateway_method_settings" "all" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  stage_name  = aws_api_gateway_stage.v1.stage_name
  method_path = "*/*"

  settings {
    throttling_rate_limit  = var.throttle_rate_limit
    throttling_burst_limit = var.throttle_burst_limit
    caching_enabled        = false
    metrics_enabled        = false # per-method detailed metrics cost extra; API-level metrics are free
    logging_level          = "OFF" # execution logging adds latency
    data_trace_enabled     = false
  }
}
