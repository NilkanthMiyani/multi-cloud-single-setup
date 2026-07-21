# =============================================================================
# AWS / EKS networking
# =============================================================================

data "aws_availability_zones" "available" {
  count = local.is_aws
  state = "available"
}

resource "aws_vpc" "this" {
  count = local.is_aws

  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, {
    Name = "${var.project}-vpc"
  })
}

resource "aws_internet_gateway" "this" {
  count = local.is_aws

  vpc_id = aws_vpc.this[0].id

  tags = merge(var.tags, {
    Name = "${var.project}-igw"
  })
}

# One public subnet per AZ, up to var.availability_zones_count.
resource "aws_subnet" "public" {
  count = local.is_aws == 1 ? var.availability_zones_count : 0

  vpc_id                  = aws_vpc.this[0].id
  availability_zone       = data.aws_availability_zones.available[0].names[count.index]
  cidr_block              = cidrsubnet(var.vpc_cidr, var.subnet_cidr_bits, count.index)
  map_public_ip_on_launch = true

  tags = merge(var.tags, {
    Name                     = "${var.project}-public-${count.index}"
    "kubernetes.io/role/elb" = "1"
    # Subnet discovery tag must match the cluster name.
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  })
}

# One private subnet per AZ. Node groups live here; egress is via NAT.
resource "aws_subnet" "private" {
  count = local.is_aws == 1 ? var.availability_zones_count : 0

  vpc_id            = aws_vpc.this[0].id
  availability_zone = data.aws_availability_zones.available[0].names[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, var.subnet_cidr_bits, count.index + var.availability_zones_count)

  tags = merge(var.tags, {
    Name                                        = "${var.project}-private-${count.index}"
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  })
}

# --- NAT for private-subnet egress ------------------------------------------

resource "aws_eip" "nat" {
  count = local.is_aws

  domain = "vpc"

  tags = merge(var.tags, {
    Name = "${var.project}-nat-eip"
  })

  depends_on = [aws_internet_gateway.this]
}

# Single NAT gateway (in the first public subnet) shared by all private subnets.
resource "aws_nat_gateway" "this" {
  count = local.is_aws

  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public[0].id

  tags = merge(var.tags, {
    Name = "${var.project}-nat"
  })

  depends_on = [aws_internet_gateway.this]
}

# --- Route tables -----------------------------------------------------------

resource "aws_route_table" "public" {
  count = local.is_aws

  vpc_id = aws_vpc.this[0].id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this[0].id
  }

  tags = merge(var.tags, {
    Name = "${var.project}-public-rt"
  })
}

resource "aws_route_table_association" "public" {
  count = local.is_aws == 1 ? var.availability_zones_count : 0

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public[0].id
}

# Private subnets have no explicit route-table association, so they fall back to
# the VPC's default (main) route table. Route its egress through the NAT gateway.
resource "aws_route" "private_nat" {
  count = local.is_aws

  route_table_id         = aws_vpc.this[0].default_route_table_id
  nat_gateway_id         = aws_nat_gateway.this[0].id
  destination_cidr_block = "0.0.0.0/0"
}
