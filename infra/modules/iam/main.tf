# IAM roles for the API gateway test-bed.
#
# Roles created:
#   - ECS task execution role      (all ECS tasks: pull from ECR, write CloudWatch Logs)
#   - ECS container instance role  (EC2 hosts in the ECS cluster) + instance profile
#   - Load generator role          (k6 EC2 instance: Session Manager + results bucket) + instance profile
#   - Monitoring role              (Prometheus/Grafana EC2: service discovery + CloudWatch read) + instance profile
#   - API Gateway CloudWatch role  (account-level setting for API Gateway access logs)
#
# The backend, Kong and Spring Cloud Gateway call no AWS APIs, so they need no task role.

locals {
  p = var.name_prefix
}

# ---------------------------------------------------------------- trust policies

data "aws_iam_policy_document" "trust_ecs_tasks" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "trust_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "trust_apigateway" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["apigateway.amazonaws.com"]
    }
  }
}

# ---------------------------------------------------------------- ECS task execution role

resource "aws_iam_role" "ecs_task_execution" {
  name               = "${local.p}-ecs-task-execution"
  assume_role_policy = data.aws_iam_policy_document.trust_ecs_tasks.json
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution" {
  role       = aws_iam_role.ecs_task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Lets ECS inject SSM parameters as container secrets (the gateways' TLS private key).
# SecureStrings use the AWS-managed aws/ssm key, which needs no extra KMS permission.
resource "aws_iam_role_policy" "ecs_task_execution_params" {
  name = "testbed-parameters-read"
  role = aws_iam_role.ecs_task_execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "ReadTestbedParameters"
      Effect   = "Allow"
      Action   = ["ssm:GetParameters", "ssm:GetParameter"]
      Resource = "arn:aws:ssm:*:*:parameter/${local.p}/*"
    }]
  })
}

# ---------------------------------------------------------------- ECS container instance role

resource "aws_iam_role" "ecs_instance" {
  name               = "${local.p}-ecs-instance"
  assume_role_policy = data.aws_iam_policy_document.trust_ec2.json
}

resource "aws_iam_role_policy_attachment" "ecs_instance" {
  for_each = toset([
    "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role",
    "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore",
  ])
  role       = aws_iam_role.ecs_instance.name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "ecs_instance" {
  name = "${local.p}-ecs-instance"
  role = aws_iam_role.ecs_instance.name
}

# ---------------------------------------------------------------- Load generator (k6) role

resource "aws_iam_role" "loadgen" {
  name               = "${local.p}-loadgen"
  assume_role_policy = data.aws_iam_policy_document.trust_ec2.json
}

resource "aws_iam_role_policy_attachment" "loadgen_ssm" {
  role       = aws_iam_role.loadgen.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "results_bucket_rw" {
  statement {
    sid       = "ListResultsBucket"
    actions   = ["s3:ListBucket"]
    resources = [var.results_bucket_arn]
  }
  statement {
    sid       = "ReadWriteResults"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${var.results_bucket_arn}/*"]
  }
}

resource "aws_iam_role_policy" "loadgen_results" {
  name   = "results-bucket-rw"
  role   = aws_iam_role.loadgen.id
  policy = data.aws_iam_policy_document.results_bucket_rw.json
}

# Read the test-bed's own parameters (Cognito client secrets, test-user passwords) from
# SSM Parameter Store, so the load generator and security harness can fetch tokens.
# SecureStrings use the AWS-managed aws/ssm key, which needs no extra KMS permission.
data "aws_iam_policy_document" "testbed_params_read" {
  statement {
    sid       = "ReadTestbedParameters"
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    resources = ["arn:aws:ssm:*:*:parameter/${local.p}/*"]
  }
}

resource "aws_iam_role_policy" "loadgen_params" {
  name   = "testbed-parameters-read"
  role   = aws_iam_role.loadgen.id
  policy = data.aws_iam_policy_document.testbed_params_read.json
}

# The campaign runner resets the backend (needs task IPs) and restarts gateway tasks between runs.
data "aws_iam_policy_document" "loadgen_ecs" {
  statement {
    sid       = "ReadRunMetrics"
    actions   = ["cloudwatch:GetMetricData"]
    resources = ["*"]
  }

  statement {
    sid = "ControlTestbedServices"
    actions = [
      "ecs:ListTasks",
      "ecs:DescribeTasks",
      "ecs:DescribeServices",
      "ecs:UpdateService",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "loadgen_ecs" {
  name   = "ecs-run-control"
  role   = aws_iam_role.loadgen.id
  policy = data.aws_iam_policy_document.loadgen_ecs.json
}

resource "aws_iam_instance_profile" "loadgen" {
  name = "${local.p}-loadgen"
  role = aws_iam_role.loadgen.name
}

# ---------------------------------------------------------------- Monitoring (Prometheus/Grafana) role

resource "aws_iam_role" "monitoring" {
  name               = "${local.p}-monitoring"
  assume_role_policy = data.aws_iam_policy_document.trust_ec2.json
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore",
    "arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess", # Grafana CloudWatch data source
  ])
  role       = aws_iam_role.monitoring.name
  policy_arn = each.value
}

data "aws_iam_policy_document" "service_discovery" {
  statement {
    sid = "PrometheusServiceDiscovery"
    actions = [
      "ec2:DescribeInstances",
      "ec2:DescribeAvailabilityZones",
      "ecs:ListClusters",
      "ecs:ListServices",
      "ecs:ListTasks",
      "ecs:DescribeClusters",
      "ecs:DescribeServices",
      "ecs:DescribeTasks",
      "ecs:DescribeTaskDefinition",
      "ecs:DescribeContainerInstances",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "monitoring_discovery" {
  name   = "service-discovery"
  role   = aws_iam_role.monitoring.id
  policy = data.aws_iam_policy_document.service_discovery.json
}

resource "aws_iam_instance_profile" "monitoring" {
  name = "${local.p}-monitoring"
  role = aws_iam_role.monitoring.name
}

# ---------------------------------------------------------------- API Gateway -> CloudWatch Logs

resource "aws_iam_role" "apigw_cloudwatch" {
  count              = var.manage_apigw_account_role ? 1 : 0
  name               = "${local.p}-apigw-cloudwatch"
  assume_role_policy = data.aws_iam_policy_document.trust_apigateway.json
}

resource "aws_iam_role_policy_attachment" "apigw_cloudwatch" {
  count      = var.manage_apigw_account_role ? 1 : 0
  role       = aws_iam_role.apigw_cloudwatch[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs"
}

# Account-and-region-wide setting. Terraform does not reset it on destroy.
resource "aws_api_gateway_account" "this" {
  count               = var.manage_apigw_account_role ? 1 : 0
  cloudwatch_role_arn = aws_iam_role.apigw_cloudwatch[0].arn
  depends_on          = [aws_iam_role_policy_attachment.apigw_cloudwatch]
}
