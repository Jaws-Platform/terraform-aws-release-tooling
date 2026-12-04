locals {
  managed = var.network.managed

  managed_cidrs = local.managed == null ? null : {
    vpc_prefix     = tonumber(split("/", local.managed.vpc_cidr)[1])
    public_prefix  = tonumber(split("/", local.managed.public_subnet_cidr)[1])
    private_prefix = tonumber(split("/", local.managed.private_subnet_cidr)[1])
    vpc_base       = cidrhost(local.managed.vpc_cidr, 0)
    public_base    = cidrhost(local.managed.public_subnet_cidr, 0)
    private_base   = cidrhost(local.managed.private_subnet_cidr, 0)
  }

  comparison_prefix = local.managed_cidrs == null ? null : min(local.managed_cidrs.public_prefix, local.managed_cidrs.private_prefix)
}

data "aws_availability_zones" "available" {
  count = local.managed == null ? 0 : 1
  state = "available"
}

resource "aws_vpc" "tooling" {
  count = local.managed == null ? 0 : 1

  cidr_block           = local.managed.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(var.tags, { Name = var.name })

  depends_on = [
    data.aws_caller_identity.current,
    data.aws_region.current,
    data.aws_partition.current,
  ]

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = contains(data.aws_availability_zones.available[0].zone_ids, local.managed.availability_zone_id)
      error_message = "The requested Availability Zone ID is unavailable to the current account in the configured Region."
    }

    precondition {
      condition = (
        local.managed_cidrs.public_prefix >= local.managed_cidrs.vpc_prefix &&
        local.managed_cidrs.private_prefix >= local.managed_cidrs.vpc_prefix &&
        cidrhost("${local.managed_cidrs.public_base}/${local.managed_cidrs.vpc_prefix}", 0) == local.managed_cidrs.vpc_base &&
        cidrhost("${local.managed_cidrs.private_base}/${local.managed_cidrs.vpc_prefix}", 0) == local.managed_cidrs.vpc_base &&
        cidrhost("${local.managed_cidrs.public_base}/${local.comparison_prefix}", 0) != cidrhost("${local.managed_cidrs.private_base}/${local.comparison_prefix}", 0)
      )
      error_message = "The two subnets must lie within the managed VPC CIDR and must not overlap."
    }
  }
}

resource "aws_internet_gateway" "public" {
  count = local.managed == null ? 0 : 1

  vpc_id = aws_vpc.tooling[0].id
  tags   = merge(var.tags, { Name = "${var.name}-igw" })
}

resource "aws_subnet" "public" {
  count = local.managed == null ? 0 : 1

  vpc_id                  = aws_vpc.tooling[0].id
  cidr_block              = local.managed.public_subnet_cidr
  availability_zone_id    = local.managed.availability_zone_id
  map_public_ip_on_launch = false
  tags                    = merge(var.tags, { Name = "${var.name}-public-${local.managed.zone_label}" })
}

resource "aws_subnet" "private" {
  count = local.managed == null ? 0 : 1

  vpc_id                  = aws_vpc.tooling[0].id
  cidr_block              = local.managed.private_subnet_cidr
  availability_zone_id    = local.managed.availability_zone_id
  map_public_ip_on_launch = false
  tags                    = merge(var.tags, { Name = "${var.name}-private-${local.managed.zone_label}" })
}

resource "aws_route_table" "public" {
  count = local.managed == null ? 0 : 1

  vpc_id = aws_vpc.tooling[0].id
  tags   = merge(var.tags, { Name = "${var.name}-public-${local.managed.zone_label}-routes" })
}

resource "aws_route" "public_default" {
  count = local.managed == null ? 0 : 1

  route_table_id         = aws_route_table.public[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.public[0].id
}

resource "aws_route_table_association" "public" {
  count = local.managed == null ? 0 : 1

  subnet_id      = aws_subnet.public[0].id
  route_table_id = aws_route_table.public[0].id
}

resource "aws_eip" "nat" {
  count = local.managed == null ? 0 : 1

  domain = "vpc"
  tags   = merge(var.tags, { Name = "${var.name}-nat-ip-${local.managed.zone_label}" })

  depends_on = [aws_internet_gateway.public]
}

resource "aws_nat_gateway" "public" {
  count = local.managed == null ? 0 : 1

  availability_mode = "zonal"
  connectivity_type = "public"
  allocation_id     = aws_eip.nat[0].id
  subnet_id         = aws_subnet.public[0].id
  tags              = merge(var.tags, { Name = "${var.name}-nat-${local.managed.zone_label}" })

  depends_on = [aws_route.public_default, aws_route_table_association.public]
}

resource "aws_route_table" "private" {
  count = local.managed == null ? 0 : 1

  vpc_id = aws_vpc.tooling[0].id
  tags   = merge(var.tags, { Name = "${var.name}-private-${local.managed.zone_label}-routes" })
}

resource "aws_route" "private_default" {
  count = local.managed == null ? 0 : 1

  route_table_id         = aws_route_table.private[0].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.public[0].id
}

resource "aws_route_table_association" "private" {
  count = local.managed == null ? 0 : 1

  subnet_id      = aws_subnet.private[0].id
  route_table_id = aws_route_table.private[0].id
}

resource "aws_security_group" "beacon" {
  count = local.managed == null ? 0 : 1

  vpc_id      = aws_vpc.tooling[0].id
  name        = "${var.name}-beacon"
  description = "Beacon task network"
  tags        = merge(var.tags, { Name = "${var.name}-beacon" })
}

resource "aws_vpc_security_group_egress_rule" "beacon_https" {
  count = local.managed == null ? 0 : 1

  security_group_id = aws_security_group.beacon[0].id
  description       = "HTTPS to the public registry and AWS endpoints"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  tags              = var.tags
}

resource "aws_vpc_endpoint" "dynamodb" {
  count = local.managed == null ? 0 : 1

  vpc_id            = aws_vpc.tooling[0].id
  vpc_endpoint_type = "Gateway"
  service_name      = "com.amazonaws.${var.region}.dynamodb"
  route_table_ids   = [aws_route_table.private[0].id]
  tags              = merge(var.tags, { Name = "${var.name}-dynamodb" })

  # Match the assumed role's IAM ARN by condition. The runtime can create the
  # role after the endpoint because the policy has no direct role principal.
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "dynamodb:Query"
      Resource  = "arn:aws:dynamodb:${var.region}:${var.account_id}:table/${var.release_table_name}"
      Condition = {
        ArnEquals = { "aws:PrincipalArn" = "arn:aws:iam::${var.account_id}:role/${var.beacon_role_name}" }
      }
    }]
  })
}
