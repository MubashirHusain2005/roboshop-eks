variable "vpc_cidr" {
  default = "10.0.0.0/16"
  type    = string
}

variable "enable_host" {
  default = true
  type    = bool
}

variable "enable_support" {
  default = true
  type    = bool
}


variable "cluster_name" {
  type    = string
  default = "eks-cluster"
}

variable "nodes_name" {
  type    = string
  default = "eks-nodes"
}

variable "inst_tenancy" {
  type    = string
  default = "default"
}


variable "vpc_flow_logs_role" {
  type = string
}


variable "azs" {
  description = "Availability zones to spread subnets across (one public and one private subnet per AZ)"
  type        = list(string)
  default     = ["eu-west-2a", "eu-west-2b"]
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway instead of one per AZ (cheaper, but not highly available)"
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "Retention in days for the VPC flow log CloudWatch log group"
  type        = number
  default     = 7
}

variable "kms_deletion_window_days" {
  description = "Days before a deleted KMS key is permanently removed (7-30)"
  type        = number
  default     = 30
}


variable "alert_email" {
  default     = "stokemubashir@gmail.com"
  description = "Email address for cost alerts"
}

variable "existing_anomaly_monitor_arn" {
  type        = string
  default     = ""
  description = "ARN of an existing DIMENSIONAL/SERVICE anomaly monitor to reuse. AWS allows only one per account, so set this if one already exists (e.g. Default-Services-Monitor). Leave empty to create one."
}