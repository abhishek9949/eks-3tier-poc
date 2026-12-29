data "aws_caller_identity" "this" {}

data "aws_availability_zones" "this" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  # EKS and the RDS subnet group both require two AZs. use1-az3 cannot host an EKS control plane.
  az_index = { for i in range(length(data.aws_availability_zones.this.names)) :
  data.aws_availability_zones.this.zone_ids[i] => data.aws_availability_zones.this.names[i] }
  azs = slice(sort([for id, name in local.az_index : name if !contains(["use1-az3", "usw1-az2", "cac1-az3"], id)]), 0, 2)

  public_subnets  = { for i, az in local.azs : az => cidrsubnet(var.vpc_cidr, 8, i) }
  private_subnets = { for i, az in local.azs : az => cidrsubnet(var.vpc_cidr, 8, 10 + i) }
  db_subnets      = { for i, az in local.azs : az => cidrsubnet(var.vpc_cidr, 8, 20 + i) }
  node_subnet_ids = var.enable_nat_gateway ? values(aws_subnet.private)[*].id : values(aws_subnet.public)[*].id
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = var.project }
}

# The default security group is emptied so nothing can use it by accident.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = var.project }
}

resource "aws_subnet" "public" {
  for_each                = local.public_subnets
  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = each.value
  map_public_ip_on_launch = !var.enable_nat_gateway
  tags = {
    Name                     = "${var.project}-public-${each.key}"
    "kubernetes.io/role/elb" = "1" # tells the ALB controller where internet-facing ALBs go
  }
}

resource "aws_subnet" "private" {
  for_each          = var.enable_nat_gateway ? local.private_subnets : {}
  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value
  tags = {
    Name                              = "${var.project}-private-${each.key}"
    "kubernetes.io/role/internal-elb" = "1"
  }
}

# No route to or from the internet in either NAT mode.
resource "aws_subnet" "db" {
  for_each          = local.db_subnets
  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = each.value
  tags              = { Name = "${var.project}-db-${each.key}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${var.project}-public" }
}

resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "db" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.project}-db" }
}

resource "aws_route_table_association" "db" {
  for_each       = aws_subnet.db
  subnet_id      = each.value.id
  route_table_id = aws_route_table.db.id
}

resource "aws_eip" "nat" {
  count  = var.enable_nat_gateway ? 1 : 0
  domain = "vpc"
  tags   = { Name = "${var.project}-nat" }
}

# One gateway for both AZs: cheaper, but an outage of its AZ cuts egress for both.
resource "aws_nat_gateway" "this" {
  count         = var.enable_nat_gateway ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public[local.azs[0]].id
  tags          = { Name = var.project }
  depends_on    = [aws_internet_gateway.this]
}

resource "aws_route_table" "private" {
  count  = var.enable_nat_gateway ? 1 : 0
  vpc_id = aws_vpc.this.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.this[0].id
  }
  tags = { Name = "${var.project}-private" }
}

resource "aws_route_table_association" "private" {
  for_each       = aws_subnet.private
  subnet_id      = each.value.id
  route_table_id = aws_route_table.private[0].id
}
