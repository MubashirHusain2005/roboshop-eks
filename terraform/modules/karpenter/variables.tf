variable "oidc_issuer_url" {
  type = string
}

variable "oidc_provider_arn" {
  type = string
}

variable "cluster_id" {
  type = string
}

variable "cluster_name" {
  type    = string
  default = "eks-cluster"
}

variable "node_instance_profile" {
  type = string
}

#variable "karpenter_values_file" {
#type = string
#}

variable "cluster_endpoint" {
  type = string
}


variable "nodegroup_role_arn" {
  type = string
}


variable "aws_region" {
  type    = string
  default = "eu-west-2"
}


##NodePool / EC2NodeClass settings

variable "ami_alias" {
  description = "EC2NodeClass AMI alias, e.g. al2023@latest or a pinned al2023@vYYYYMMDD"
  type        = string
  default     = "al2023@latest"
}

variable "capacity_types" {
  description = "Capacity types Karpenter may launch: spot and/or on-demand"
  type        = list(string)
  default     = ["spot", "on-demand"]
}

variable "cpu_limit" {
  description = "Maximum total vCPUs Karpenter may provision across the NodePool"
  type        = number
  default     = 1000
}

variable "memory_limit" {
  description = "Maximum total memory Karpenter may provision across the NodePool"
  type        = string
  default     = "1000Gi"
}

variable "consolidate_after" {
  description = "How long a node must be empty or underutilised before Karpenter consolidates it"
  type        = string
  default     = "2m"
}
