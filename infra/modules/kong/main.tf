# Gateway 2: Kong Gateway OSS (open-source platform model), DB-less. Phase 5.
#
#   load generator --HTTPS :8443--> Kong task (kong.<namespace>) --HTTP--> backend NLB :8080
#
# - DB-less: the whole configuration is one declarative document, built below from Terraform
#   values and passed to Kong as KONG_DECLARATIVE_CONFIG_STRING. No Admin API, no database.
# - One task on its own host (same instance type and task size as Spring Cloud Gateway), so the
#   local rate-limiting counter is exact and gateway CPU is never shared.
# - Found through Cloud Map private DNS (an A record of the task IP): no extra load-balancer hop.
#
# Security controls configured (all bundled OSS plugins, no custom code):
#   API2  jwt plugin: RS256 signature against the Cognito access-token key, exp checked
#   API5  acl plugin: each Cognito app client is a Kong consumer in a group
#           (reader / writer / admin / users); routes allow only the right groups
#   API4  rate-limiting plugin: per consumer, fixed one-second window, local counters
#   API9  only documented routes exist; anything else returns 404 from Kong
#   API1  NOT native (no owner check); API3 NOT native (no body validator in OSS)
#         hardened = true adds both through the OSS post-function plugin (Lua = custom code)
# Defaults kept on purpose (the "default" configuration under test):
#   jwt also accepts a token in the ?jwt= query parameter; iss/aud are not checked;
#   Kong adds Server / Via / X-Kong-* headers; no request-body size limit.

locals {
  name    = "${var.name_prefix}-kong"

  # Hardened configuration only: OSS post-function plugin with small Lua functions (custom code).
  lua_owner_check = file("${path.module}/lua/owner_check.lua") # API1
  lua_body_check  = file("${path.module}/lua/body_check.lua")  # API3
  backend = "http://${var.backend_nlb_dns}:8080"

  # Access tokens of every client are signed with the same Cognito key (see make-kong-key.ps1).
  jwt_secret = { algorithm = "RS256", rsa_public_key = var.cognito_access_key_pem }

  consumers = [
    { username = "reader", group = "reader", client_id = var.client_ids["reader"] },
    { username = "writer", group = "writer", client_id = var.client_ids["writer"] },
    { username = "admin", group = "admin", client_id = var.client_ids["admin"] },
    { username = "users", group = "users", client_id = var.user_client_id },
  ]

  declarative = {
    _format_version = "3.0"
    _transform      = true

    services = [
      {
        name = "public"
        url  = local.backend
        routes = [
          { name = "ping", paths = ["/api/ping"], methods = ["GET"], strip_path = false },
        ]
      },
      {
        name = "api"
        url  = local.backend
        plugins = [
          {
            name = "jwt"
            config = {
              key_claim_name   = "client_id"
              claims_to_verify = ["exp"]
            }
          },
          {
            name = "rate-limiting"
            config = {
              second   = var.rate_limit_rps
              policy   = "local"
              limit_by = "consumer"
            }
          },
        ]
        routes = [
          {
            name = "items-read", paths = ["/api/items", "/api/compute"], methods = ["GET"], strip_path = false
            plugins = [{ name = "acl", config = { allow = ["reader", "writer", "admin"] } }]
          },
          {
            name = "items-write", paths = ["/api/items"], methods = ["POST"], strip_path = false
            plugins = concat(
              [{ name = "acl", config = { allow = ["writer", "admin"] } }],
              var.hardened ? [{ name = "post-function", config = { access = [local.lua_body_check] } }] : [],
            )
          },
          {
            name = "orders", paths = ["/api/users"], methods = ["GET"], strip_path = false
            plugins = concat(
              [{ name = "acl", config = { allow = ["users"] } }],
              var.hardened ? [{ name = "post-function", config = { access = [local.lua_owner_check] } }] : [],
            )
          },
          {
            name = "admin", paths = ["/api/admin"], methods = ["GET", "DELETE"], strip_path = false
            plugins = [{ name = "acl", config = { allow = ["admin"] } }]
          },
        ]
      },
    ]

    consumers = [
      for c in local.consumers : {
        username    = c.username
        jwt_secrets = [merge(local.jwt_secret, { key = c.client_id })]
        acls        = [{ group = c.group }]
      }
    ]
  }

  config_json = jsonencode(local.declarative)
}

# ---------------------------------------------------------------- networking

resource "aws_security_group" "tasks" {
  name        = "${local.name}-tasks"
  description = "Kong tasks: 8443 (proxy, TLS) and 8100 (status) from inside the VPC only"
  vpc_id      = var.vpc_id

  ingress {
    description = "Proxy traffic (HTTPS) from load generator, test instance and harness"
    from_port   = 8443
    to_port     = 8443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Status API and Prometheus metrics"
    from_port   = 8100
    to_port     = 8100
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name}-tasks" }
}

resource "aws_service_discovery_service" "this" {
  name = "kong"

  dns_config {
    namespace_id   = var.namespace_id
    routing_policy = "MULTIVALUE"
    dns_records {
      type = "A"
      ttl  = 10
    }
  }
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/ecs/${local.name}"
  retention_in_days = 14
}

# ---------------------------------------------------------------- task definition

resource "aws_ecs_task_definition" "this" {
  family                   = local.name
  requires_compatibilities = ["EC2"]
  network_mode             = "awsvpc"
  cpu                      = tostring(var.task_cpu)
  memory                   = tostring(var.task_memory)
  execution_role_arn       = var.execution_role_arn

  container_definitions = jsonencode([
    {
      name      = "kong"
      image     = var.image
      essential = true
      portMappings = [
        { containerPort = 8443, protocol = "tcp" },
        { containerPort = 8100, protocol = "tcp" },
      ]
      environment = [
        { name = "KONG_DATABASE", value = "off" },
        { name = "KONG_DECLARATIVE_CONFIG_STRING", value = local.config_json },
        { name = "KONG_PROXY_LISTEN", value = "0.0.0.0:8443 ssl" }, # HTTP/1.1 only, like the other gateways
        { name = "KONG_ADMIN_LISTEN", value = "off" },              # DB-less: no Admin API needed
        { name = "KONG_STATUS_LISTEN", value = "0.0.0.0:8100" },
        { name = "KONG_SSL_CERT", value = var.tls_cert_pem },
        { name = "KONG_SSL_PROTOCOLS", value = "TLSv1.2 TLSv1.3" },
        { name = "KONG_NGINX_WORKER_PROCESSES", value = "auto" },
        { name = "KONG_PROXY_ACCESS_LOG", value = "off" }, # parity with API Gateway (access logs off)
        { name = "KONG_PROXY_ERROR_LOG", value = "/dev/stderr" },
        { name = "KONG_LOG_LEVEL", value = "notice" },
        { name = "KONG_ANONYMOUS_REPORTS", value = "off" },
        { name = "KONG_PLUGINS", value = "bundled" },
      ]
      secrets = [
        { name = "KONG_SSL_CERT_KEY", valueFrom = var.tls_key_parameter_arn },
      ]
      healthCheck = {
        command     = ["CMD-SHELL", "kong health"]
        interval    = 10
        timeout     = 5
        retries     = 3
        startPeriod = 20
      }
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = var.region
          awslogs-stream-prefix = "kong"
        }
      }
      ulimits = [
        { name = "nofile", softLimit = 65536, hardLimit = 65536 },
      ]
    }
  ])

  lifecycle {
    precondition {
      condition     = var.cognito_access_key_pem != ""
      error_message = "No Cognito access-token key for Kong. Run scripts\\make-kong-key.ps1, then terraform apply again."
    }
    precondition {
      condition     = var.cognito_key_pool_id == var.user_pool_id
      error_message = "gateways/kong/cognito-key.json belongs to an older user pool (Cognito was rebuilt). Run scripts\\make-kong-key.ps1, then terraform apply again."
    }
  }
}

# ---------------------------------------------------------------- service

resource "aws_ecs_service" "this" {
  name            = local.name
  cluster         = var.cluster_name
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = 1
  launch_type     = "EC2"

  # One host, one task: stop the old task before starting the new one on redeploy.
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  network_configuration {
    subnets         = [var.subnet_id]
    security_groups = [aws_security_group.tasks.id]
  }

  service_registries {
    registry_arn = aws_service_discovery_service.this.arn
  }

  placement_constraints {
    type       = "memberOf"
    expression = "attribute:role == ${var.host_role}"
  }
}
