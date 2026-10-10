# Gateway 3: Spring Cloud Gateway (framework-based model). Phase 6.
#
#   load generator --HTTPS :8443--> SCG task (scg.<namespace>) --HTTP--> backend NLB :8080
#                                     └─ redis sidecar (localhost:6379, token buckets)
#
# - Our own Spring Boot app (gateways/scg), built into an image in ECR.
# - One task on its own host, the same instance type and task size as Kong (2 vCPU, 3 GB).
#   Redis runs as a sidecar in the same task (128 CPU units, 256 MB), so the token-bucket
#   state is local and the comparison stays one-host-per-gateway.
# - Found through Cloud Map private DNS: no extra load-balancer hop (same as Kong).
#
# Security controls (all in the gateway's own code/config):
#   API2  Spring Security resource server: RS256 via the Cognito JWKS, iss + exp + nbf checked
#   API5  scope rules per path and method (SCOPE_testbed/...)
#   API4  RequestRateLimiter + RedisRateLimiter: token bucket per client_id
#   API9  only /api/** is routed; anything else gets 404
#   API1  owner check     - only when hardened = true (OwnerAuthorizationManager)
#   API3  body validation - only when hardened = true (CreateItemValidator)

locals {
  name = "${var.name_prefix}-scg"
}

resource "aws_security_group" "tasks" {
  name        = "${local.name}-tasks"
  description = "SCG tasks: 8443 (proxy, TLS) and 8081 (actuator) from inside the VPC only"
  vpc_id      = var.vpc_id

  ingress {
    description = "Proxy traffic (HTTPS) from load generator, test instance and harness"
    from_port   = 8443
    to_port     = 8443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Actuator health and Prometheus metrics"
    from_port   = 8081
    to_port     = 8081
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
  name = "scg"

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

resource "aws_ecs_task_definition" "this" {
  family                   = local.name
  requires_compatibilities = ["EC2"]
  network_mode             = "awsvpc"
  cpu                      = tostring(var.task_cpu)
  memory                   = tostring(var.task_memory)
  execution_role_arn       = var.execution_role_arn

  container_definitions = jsonencode([
    {
      name      = "redis"
      image     = var.redis_image
      essential = true
      cpu       = 128
      memory    = 256
      # In-memory only: no snapshots, no append-only file.
      command = ["redis-server", "--save", "", "--appendonly", "no", "--bind", "127.0.0.1", "--protected-mode", "yes"]
      healthCheck = {
        command     = ["CMD", "redis-cli", "ping"]
        interval    = 5
        timeout     = 3
        retries     = 3
        startPeriod = 5
      }
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = var.region
          awslogs-stream-prefix = "redis"
        }
      }
    },
    {
      name      = "scg"
      image     = var.image
      essential = true
      cpu       = var.task_cpu - 128
      memory    = var.task_memory - 256
      dependsOn = [{ containerName = "redis", condition = "HEALTHY" }]
      portMappings = [
        { containerPort = 8443, protocol = "tcp" },
        { containerPort = 8081, protocol = "tcp" },
      ]
      environment = [
        { name = "BACKEND_URI", value = "http://${var.backend_nlb_dns}:8080" },
        { name = "COGNITO_ISSUER", value = var.cognito_issuer },
        { name = "REDIS_HOST", value = "localhost" },
        { name = "RATE_LIMIT_RPS", value = tostring(var.rate_limit_rps) },
        { name = "RATE_LIMIT_BURST", value = tostring(var.rate_limit_burst) },
        { name = "OWNER_CHECK", value = tostring(var.hardened) },
        { name = "STRICT_BODY", value = tostring(var.hardened) },
        { name = "JAVA_OPTS", value = var.java_opts },
        { name = "TLS_CERT_PEM", value = var.tls_cert_pem },
      ]
      secrets = [
        { name = "TLS_KEY_PEM", valueFrom = var.tls_key_parameter_arn },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = var.region
          awslogs-stream-prefix = "scg"
        }
      }
      ulimits = [
        { name = "nofile", softLimit = 65536, hardLimit = 65536 },
      ]
    },
  ])
}

resource "aws_ecs_service" "this" {
  name            = local.name
  cluster         = var.cluster_name
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = 1
  launch_type     = "EC2"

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
