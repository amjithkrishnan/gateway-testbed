# Backend service on ECS (EC2 launch type) behind an internal Network Load Balancer.
#
# - awsvpc networking: each task gets its own ENI and security group, and is registered
#   in the NLB target group by IP. (A c5.large supports 2 awsvpc tasks per host.)
# - Fixed task count, no service autoscaling: the backend is a constant across conditions.
# - The NLB listens on 8080 only. Port 8081 (actuator) is used for health checks and
#   Prometheus scraping, never exposed through the NLB.

locals {
  p    = var.name_prefix
  name = "${var.name_prefix}-backend"
}

# ---------------------------------------------------------------- security group for tasks

resource "aws_security_group" "tasks" {
  name        = "${local.name}-tasks"
  description = "Backend tasks: 8080 (API) and 8081 (actuator) from inside the VPC only"
  vpc_id      = var.vpc_id

  ingress {
    description = "API traffic from NLB, gateways and load generator (source is NLB private IP)"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Health checks and Prometheus scraping"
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

# ---------------------------------------------------------------- internal NLB

resource "aws_lb" "this" {
  name               = "${local.name}-nlb"
  internal           = true
  load_balancer_type = "network"
  subnets            = [var.subnet_id] # single AZ: same network distance for every gateway

  enable_cross_zone_load_balancing = false
  tags                             = { Name = "${local.name}-nlb" }
}

resource "aws_lb_target_group" "api" {
  name                 = "${local.name}-api"
  port                 = 8080
  protocol             = "TCP"
  target_type          = "ip"
  vpc_id               = var.vpc_id
  deregistration_delay = 15

  health_check {
    protocol            = "HTTP"
    port                = "8081"
    path                = "/actuator/health/readiness"
    matcher             = "200"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "api" {
  load_balancer_arn = aws_lb.this.arn
  port              = 8080
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }
}

# ---------------------------------------------------------------- logs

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
      name      = "backend"
      image     = var.image
      essential = true
      portMappings = [
        { containerPort = 8080, protocol = "tcp" },
        { containerPort = 8081, protocol = "tcp" },
      ]
      environment = [
        { name = "JAVA_OPTS", value = var.java_opts },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = var.region
          awslogs-stream-prefix = "backend"
        }
      }
      ulimits = [
        { name = "nofile", softLimit = 65536, hardLimit = 65536 },
      ]
    }
  ])
}

# ---------------------------------------------------------------- service

resource "aws_ecs_service" "this" {
  name            = local.name
  cluster         = var.cluster_name
  task_definition = aws_ecs_task_definition.this.arn
  desired_count   = var.task_count
  launch_type     = "EC2"

  # Fixed capacity, so let ECS stop old tasks before starting new ones during a redeploy.
  deployment_minimum_healthy_percent = 50
  deployment_maximum_percent         = 100
  health_check_grace_period_seconds  = 60

  network_configuration {
    subnets         = [var.subnet_id]
    security_groups = [aws_security_group.tasks.id]
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.api.arn
    container_name   = "backend"
    container_port   = 8080
  }

  placement_constraints {
    type       = "memberOf"
    expression = "attribute:role == ${var.host_role}"
  }

  depends_on = [aws_lb_listener.api]
}
