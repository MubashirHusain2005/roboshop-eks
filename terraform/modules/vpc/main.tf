terraform {
  required_providers {

    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.2.0"
    }

    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.23.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.12.0"
    }  


    kubectl = {
      source  = "gavinbunney/kubectl"
      version = ">= 1.7.0"
    }

    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  # One public and one private subnet in each AZ.
  # With azs = ["eu-west-2a", "eu-west-2b"] this gives:
  #   public-subnet-2a  = 10.0.1.0/24    private-subnet-2a = 10.0.11.0/24
  #   public-subnet-2b  = 10.0.2.0/24    private-subnet-2b = 10.0.12.0/24
  public_subnets = {
    for i, az in var.azs : "public-subnet-${substr(az, -2, 2)}" => {
      cidr = cidrsubnet(var.vpc_cidr, 8, i + 1)
      az   = az
    }
  }

  private_subnets = {
    for i, az in var.azs : "private-subnet-${substr(az, -2, 2)}" => {
      cidr = cidrsubnet(var.vpc_cidr, 8, i + 11)
      az   = az
    }
  }

 
  nat_subnets = var.single_nat_gateway ? [keys(local.public_subnets)[0]] : keys(local.public_subnets)
}

#KMS encryption used later for EKS Cluster encryption

resource "aws_kms_key" "kms_key" {
  description             = "Encryption KMS key"
  enable_key_rotation     = true
  deletion_window_in_days = var.kms_deletion_window_days
}


resource "aws_kms_alias" "kms_alias" {
  name          = "alias/newkey"
  target_key_id = aws_kms_key.kms_key.id

}


resource "aws_kms_key_policy" "kms_key_policy" {
  key_id = aws_kms_key.kms_key.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "Enable IAM User Permissions"
        Effect = "Allow"

        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }

        Action   = "kms:*"
        Resource = "*"
      },

      {
        Sid    = "AllowCloudWatchLogsUseOfKey"
        Effect = "Allow"

        Principal = {
          Service = "logs.${data.aws_region.current.region}.amazonaws.com"
        }

        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey",
          "kms:CreateGrant"
        ]

        Resource = "*"
      },
      {
        Sid    = "AllowEKSUseOfKey"
        Effect = "Allow"

        Principal = {
          Service = "eks.amazonaws.com"
        }

        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey"
        ],

        Resource = "*"
      },
    ]
  })
}


resource "aws_vpc" "eks_vpc" {
  cidr_block           = var.vpc_cidr
  instance_tenancy     = var.inst_tenancy
  enable_dns_hostnames = var.enable_host
  enable_dns_support   = var.enable_support

  tags = {
    Name = "Main-VPC"
  }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.eks_vpc.id

  tags = {
    Name = "IGW"
  }
}

resource "aws_subnet" "public" {
  for_each                = local.public_subnets
  vpc_id                  = aws_vpc.eks_vpc.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = true

  tags = {
    Name                                        = each.key
    "kubernetes.io/role/elb"                    = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }

  lifecycle {
    ignore_changes = [tags]
  }
}

resource "aws_route_table" "public-rt" {
  vpc_id = aws_vpc.eks_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "public-rt"
  }

  depends_on = [aws_vpc.eks_vpc, aws_internet_gateway.igw]
}

resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public-rt.id
}

resource "aws_subnet" "private" {
  for_each                = local.private_subnets
  vpc_id                  = aws_vpc.eks_vpc.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = false

  tags = {
    Name                                        = each.key
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
    "karpenter.sh/discovery"                    = var.cluster_name
  }

  lifecycle {
    ignore_changes = [tags]
  }
}


resource "aws_eip" "ngw_eip" {
  for_each = toset(local.nat_subnets)

  domain = "vpc"

  tags = {
    Name = "nat-eip-${local.public_subnets[each.key].az}"
  }

  depends_on = [aws_internet_gateway.igw]
}

# NAT gateways live in the public subnets
resource "aws_nat_gateway" "ngw" {
  for_each = toset(local.nat_subnets)

  subnet_id     = aws_subnet.public[each.key].id
  allocation_id = aws_eip.ngw_eip[each.key].id

  tags = {
    Name = "nat-${local.public_subnets[each.key].az}"
  }

  depends_on = [aws_internet_gateway.igw]
}

# One route table per private subnet, sending internet traffic to a NAT gateway:
#   one NAT per AZ -> private-subnet-2a uses the NAT in public-subnet-2a (same AZ, no cross-AZ cost)

resource "aws_route_table" "private" {
  for_each = local.private_subnets

  vpc_id = aws_vpc.eks_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    nat_gateway_id = (
      var.single_nat_gateway
      ? aws_nat_gateway.ngw[local.nat_subnets[0]].id
      : aws_nat_gateway.ngw[replace(each.key, "private", "public")].id
    )
  }

  tags = {
    Name = "rt-private-${each.key}"
  }
}

resource "aws_route_table_association" "private" {
  for_each = local.private_subnets

  subnet_id      = aws_subnet.private[each.key].id
  route_table_id = aws_route_table.private[each.key].id
}


###CloudWatch for VPC logs

resource "aws_flow_log" "cloud_watch" {
  iam_role_arn    = var.vpc_flow_logs_role
  log_destination = aws_cloudwatch_log_group.cloud_watch_logs.arn
  traffic_type    = "ALL"
  vpc_id          = aws_vpc.eks_vpc.id
}

#Stores the log streams
resource "aws_cloudwatch_log_group" "cloud_watch_logs" {
  name              = "logs_for_cloudwatch"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.kms_key.arn
}

