# Network for the test-bed.
#
# - VPC with public and private subnets in two Availability Zones (some AWS services,
#   such as ElastiCache subnet groups, want two), but every test component is placed in
#   the PRIMARY zone so network distance is identical for all gateways (requirement R5).
# - One NAT gateway, so private instances can reach ECR, CloudWatch and SSM.
# - A free S3 gateway endpoint, so ECR image layers are pulled without NAT charges.

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs        = slice(data.aws_availability_zones.available.names, 0, 2)
  primary_az = local.azs[0]
  p          = var.name_prefix
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.p}-vpc" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${local.p}-igw" }
}

# ---------------------------------------------------------------- subnets

resource "aws_subnet" "public" {
  count                   = length(local.azs)
  vpc_id                  = aws_vpc.this.id
  availability_zone       = local.azs[count.index]
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, count.index)      # 10.20.0.0/24, 10.20.1.0/24
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.p}-public-${local.azs[count.index]}" }
}

resource "aws_subnet" "private" {
  count             = length(local.azs)
  vpc_id            = aws_vpc.this.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index + 10)       # 10.20.10.0/24, 10.20.11.0/24
  tags              = { Name = "${local.p}-private-${local.azs[count.index]}" }
}

# ---------------------------------------------------------------- NAT (one, in the primary AZ)

resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "${local.p}-nat-eip" }
}

resource "aws_nat_gateway" "this" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id
  tags          = { Name = "${local.p}-nat" }
  depends_on    = [aws_internet_gateway.this]
}

# ---------------------------------------------------------------- routing

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${local.p}-public-rt" }
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.this.id
  }
  tags = { Name = "${local.p}-private-rt" }
}

resource "aws_route_table_association" "private" {
  count          = length(aws_subnet.private)
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# ---------------------------------------------------------------- S3 gateway endpoint (free)

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]
  tags              = { Name = "${local.p}-s3-endpoint" }
}
