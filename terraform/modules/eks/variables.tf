variable "cluster_name" {
  type    = string
  default = "eks-cluster"
}

variable "clus_vers" {
  type = string
}


variable "iam_cluster_role_arn" {
  type = string
}


variable "nodegroup_role_arn" {
  type = string
}


variable "private_subnet_ids" {
  type = list(string)
}

variable "kms_key_arn" {
  type        = string
  description = "KMS key ARN used for EKS secrets encryption"
}

variable "environment" {
  description = "Environment name, used for tagging (e.g. dev, prod)"
  type        = string
}

variable "node_groups" {
  description = "Managed node groups keyed by node group name"
  type = map(object({
    instance_types = list(string)
    capacity_type  = string # ON_DEMAND or SPOT
    desired_size   = number
    min_size       = number
    max_size       = number
  }))
}

variable "endpoint_public_access" {
  description = "Whether the EKS API server endpoint is reachable from the internet"
  type        = bool
  default     = true
}

variable "public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "enabled_cluster_log_types" {
  description = "EKS control-plane log types to send to CloudWatch"
  type        = list(string)
  default     = []
}



variable "oidc_name" {
  type    = string
  default = "github.to.aws.oidc"
}

variable "vpc_id" {
  type = string
}


variable "vpc_cidr_block" {
  type    = string
  default = "10.0.0.0/16"
}

