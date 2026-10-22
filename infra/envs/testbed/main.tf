data "aws_caller_identity" "current" {}

# ---------------------------------------------------------------- Budget alert (create this first)

resource "aws_budgets_budget" "monthly" {
  name         = "${var.name_prefix}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}

# ---------------------------------------------------------------- Results bucket

resource "aws_s3_bucket" "results" {
  bucket = "${var.name_prefix}-results-${data.aws_caller_identity.current.account_id}-${var.region}"

  # Keep results if the rest of the test-bed is destroyed. Empty it by hand to delete it.
  force_destroy = false
}

resource "aws_s3_bucket_public_access_block" "results" {
  bucket                  = aws_s3_bucket.results.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "results" {
  bucket = aws_s3_bucket.results.id
  versioning_configuration {
    status = "Enabled"
  }
}

# ---------------------------------------------------------------- IAM

module "iam" {
  source             = "../../modules/iam"
  name_prefix        = var.name_prefix
  results_bucket_arn = aws_s3_bucket.results.arn
}

# ================================================================ Phase 2: network, ECS, backend

module "network" {
  source      = "../../modules/network"
  name_prefix = var.name_prefix
  region      = var.region
}

module "ecs_cluster" {
  source      = "../../modules/ecs_cluster"
  name_prefix = var.name_prefix
}

module "backend_hosts" {
  source                = "../../modules/ecs_hosts"
  name_prefix           = var.name_prefix
  role                  = "backend"
  cluster_name          = module.ecs_cluster.cluster_name
  vpc_id                = module.network.vpc_id
  subnet_id             = module.network.primary_private_subnet_id
  instance_type         = var.backend_instance_type
  host_count            = var.backend_host_count
  instance_profile_name = module.iam.ecs_instance_profile_name
}

module "backend" {
  source             = "../../modules/backend"
  name_prefix        = var.name_prefix
  region             = var.region
  vpc_id             = module.network.vpc_id
  vpc_cidr           = module.network.vpc_cidr
  subnet_id          = module.network.primary_private_subnet_id
  cluster_name       = module.ecs_cluster.cluster_name
  host_role          = module.backend_hosts.role
  execution_role_arn = module.iam.ecs_task_execution_role_arn
  image              = var.backend_image
  task_count         = var.backend_task_count
}

# ---------------------------------------------------------------- temporary test instance
# A small instance inside the VPC for checking the backend through the NLB.
# Connect with:  aws ssm start-session --target <test_instance_id>
# Set enable_test_instance = false (or destroy it) once the load generator exists.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_security_group" "test_instance" {
  count       = var.enable_test_instance ? 1 : 0
  name        = "${var.name_prefix}-test-instance"
  description = "Test instance: no inbound (Session Manager), all outbound"
  vpc_id      = module.network.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "test" {
  count                  = var.enable_test_instance ? 1 : 0
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = "t3.micro"
  subnet_id              = module.network.primary_private_subnet_id
  vpc_security_group_ids = [aws_security_group.test_instance[0].id]
  iam_instance_profile   = module.iam.loadgen_instance_profile_name

  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = "${var.name_prefix}-test-instance" }
}

# ================================================================ Phase 3: identity

module "cognito" {
  source      = "../../modules/cognito"
  name_prefix = var.name_prefix
  region      = var.region
}

# ================================================================ Phase 4: AWS API Gateway

module "apigw" {
  source                     = "../../modules/apigw"
  name_prefix                = var.name_prefix
  region                     = var.region
  vpc_id                     = module.network.vpc_id
  vpc_cidr                   = module.network.vpc_cidr
  subnet_id                  = module.network.primary_private_subnet_id
  nlb_arn                    = module.backend.nlb_arn
  nlb_dns_name               = module.backend.nlb_dns_name
  user_pool_arn              = module.cognito.user_pool_arn
  resource_server_identifier = module.cognito.resource_server_identifier
  # API Gateway caps: 10,000 req/s and burst 5,000 (account defaults)
  throttle_rate_limit  = min(var.rate_limit_rps, 10000)
  throttle_burst_limit = min(var.rate_limit_burst, 5000)
  enable_access_logs         = var.apigw_access_logs
}

# ================================================================ Phase 5: shared gateway pieces + Kong

# Private DNS for the self-hosted gateways: kong.testbed.internal, scg.testbed.internal
resource "aws_service_discovery_private_dns_namespace" "gateways" {
  name = "${var.name_prefix}.internal"
  vpc  = module.network.vpc_id
}

module "gateway_tls" {
  source        = "../../modules/gateway_tls"
  name_prefix   = var.name_prefix
  dns_namespace = aws_service_discovery_private_dns_namespace.gateways.name
}

# Written by scripts/make-kong-key.ps1 (public key of the Cognito access-token signer).
locals {
  kong_key_file = "${path.root}/../../../gateways/kong/cognito-key.json"
  kong_key      = fileexists(local.kong_key_file) ? jsondecode(file(local.kong_key_file)) : { user_pool_id = "", kid = "", pem = "" }
}

module "kong_hosts" {
  source                = "../../modules/ecs_hosts"
  name_prefix           = var.name_prefix
  role                  = "kong"
  cluster_name          = module.ecs_cluster.cluster_name
  vpc_id                = module.network.vpc_id
  subnet_id             = module.network.primary_private_subnet_id
  instance_type         = var.gateway_instance_type
  host_count            = 1
  instance_profile_name = module.iam.ecs_instance_profile_name
}

module "kong" {
  source                 = "../../modules/kong"
  name_prefix            = var.name_prefix
  region                 = var.region
  vpc_id                 = module.network.vpc_id
  vpc_cidr               = module.network.vpc_cidr
  subnet_id              = module.network.primary_private_subnet_id
  cluster_name           = module.ecs_cluster.cluster_name
  host_role              = module.kong_hosts.role
  execution_role_arn     = module.iam.ecs_task_execution_role_arn
  namespace_id           = aws_service_discovery_private_dns_namespace.gateways.id
  namespace_name         = aws_service_discovery_private_dns_namespace.gateways.name
  image                  = var.kong_image
  backend_nlb_dns        = module.backend.nlb_dns_name
  rate_limit_rps         = var.rate_limit_rps
  client_ids             = module.cognito.machine_client_ids
  user_client_id         = module.cognito.user_client_id
  user_pool_id           = module.cognito.user_pool_id
  cognito_access_key_pem = local.kong_key.pem
  cognito_key_pool_id    = local.kong_key.user_pool_id
  tls_cert_pem           = module.gateway_tls.cert_pem
  tls_key_parameter_arn  = module.gateway_tls.key_parameter_arn
  hardened               = var.kong_hardened
}

# ================================================================ Phase 6: Spring Cloud Gateway
# Created only once scg_image is set (the image must be built and pushed to ECR first).

module "scg_hosts" {
  count                 = var.scg_image == "" ? 0 : 1
  source                = "../../modules/ecs_hosts"
  name_prefix           = var.name_prefix
  role                  = "scg"
  cluster_name          = module.ecs_cluster.cluster_name
  vpc_id                = module.network.vpc_id
  subnet_id             = module.network.primary_private_subnet_id
  instance_type         = var.gateway_instance_type
  host_count            = 1
  instance_profile_name = module.iam.ecs_instance_profile_name
}

module "scg" {
  count                 = var.scg_image == "" ? 0 : 1
  source                = "../../modules/scg"
  name_prefix           = var.name_prefix
  region                = var.region
  vpc_id                = module.network.vpc_id
  vpc_cidr              = module.network.vpc_cidr
  subnet_id             = module.network.primary_private_subnet_id
  cluster_name          = module.ecs_cluster.cluster_name
  host_role             = module.scg_hosts[0].role
  execution_role_arn    = module.iam.ecs_task_execution_role_arn
  namespace_id          = aws_service_discovery_private_dns_namespace.gateways.id
  namespace_name        = aws_service_discovery_private_dns_namespace.gateways.name
  image                 = var.scg_image
  backend_nlb_dns       = module.backend.nlb_dns_name
  cognito_issuer        = module.cognito.issuer
  rate_limit_rps        = var.rate_limit_rps
  rate_limit_burst      = var.rate_limit_burst
  hardened              = var.scg_hardened
  tls_cert_pem          = module.gateway_tls.cert_pem
  tls_key_parameter_arn = module.gateway_tls.key_parameter_arn
}

# ================================================================ Phase 8: load generator

module "loadgen" {
  count                 = var.enable_loadgen ? 1 : 0
  source                = "../../modules/loadgen"
  name_prefix           = var.name_prefix
  region                = var.region
  vpc_id                = module.network.vpc_id
  subnet_id             = module.network.primary_private_subnet_id
  instance_type         = var.loadgen_instance_type
  instance_profile_name = module.iam.loadgen_instance_profile_name
}

# Target URLs and infrastructure names for the runner scripts (read with aws ssm get-parameter).
resource "aws_ssm_parameter" "target" {
  for_each = merge(
    {
      baseline = "http://${module.backend.nlb_dns_name}:8080"
      apigw    = module.apigw.invoke_url
      kong     = module.kong.url
    },
    var.scg_image == "" ? {} : { scg = module.scg[0].url },
  )
  name  = "/${var.name_prefix}/targets/${each.key}"
  type  = "String"
  value = each.value
}

resource "aws_ssm_parameter" "infra" {
  for_each = {
    results_bucket = aws_s3_bucket.results.bucket
    cluster        = module.ecs_cluster.cluster_name
  }
  name  = "/${var.name_prefix}/infra/${each.key}"
  type  = "String"
  value = each.value
}

# Later phases add: module "monitoring".
