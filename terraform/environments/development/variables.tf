variable "region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "eu-west-2"
}

variable "clus_vers" {
  description = "EKS Kubernetes version"
  type        = string
}

variable "environment" {
  description = "Environment name (dev or prod); used for tags and the external-dns owner ID"
  type        = string
}

##Networking

variable "vpc_cidr" {
  description = "VPC CIDR block; keep dev and prod non-overlapping"
  type        = string
}

variable "azs" {
  description = "Availability zones to spread subnets across"
  type        = list(string)
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway (cheap) instead of one per AZ (highly available)"
  type        = bool
}

variable "log_retention_days" {
  description = "VPC flow log retention in days"
  type        = number
}

variable "kms_deletion_window_days" {
  description = "KMS key deletion window in days (7-30)"
  type        = number
}

##EKS cluster

variable "endpoint_public_access" {
  description = "Whether the EKS API endpoint is reachable from the internet"
  type        = bool
}

variable "public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "enabled_cluster_log_types" {
  description = "EKS control-plane log types sent to CloudWatch"
  type        = list(string)
  default     = []
}

variable "node_groups" {
  description = "Managed node groups keyed by node group name"
  type = map(object({
    instance_types = list(string)
    capacity_type  = string
    desired_size   = number
    min_size       = number
    max_size       = number
  }))
}

##Karpenter

variable "karpenter_ami_alias" {
  description = "EC2NodeClass AMI alias, al2023@latest or pinned al2023@vYYYYMMDD"
  type        = string
}

variable "karpenter_capacity_types" {
  description = "Capacity types Karpenter may launch (spot, on-demand)"
  type        = list(string)
}

variable "karpenter_cpu_limit" {
  description = "Max total vCPUs Karpenter may provision"
  type        = number
}

variable "karpenter_memory_limit" {
  description = "Max total memory Karpenter may provision"
  type        = string
}

variable "karpenter_consolidate_after" {
  description = "How long before Karpenter consolidates empty/underutilised nodes"
  type        = string
}

##DNS and certificates

variable "domain_name" {
  description = "Route53 public hosted zone name"
  type        = string
}

variable "acme_email" {
  description = "Email for Let's Encrypt notifications"
  type        = string
  sensitive   = true
}

variable "cert_issuer" {
  description = "ClusterIssuer the app certificate uses: letsencrypt-staging or letsencrypt-prod"
  type        = string

  validation {
    condition     = contains(["letsencrypt-staging", "letsencrypt-prod"], var.cert_issuer)
    error_message = "cert_issuer must be letsencrypt-staging or letsencrypt-prod."
  }
}

variable "external_dns_policy_name" {
  description = "IAM policy name for external-dns"
  type        = string
  default     = "external-dns-route53-policy"
}

variable "external_dns_name" {
  description = "Helm release name for external-dns"
  type        = string
  default     = "external-dns"
}

variable "external_dns_ns" {
  description = "Namespace for external-dns"
  type        = string
  default     = "external-dns"
}

variable "external_dns_rolename" {
  description = "IAM role name for external-dns"
  type        = string
  default     = "iam-dns"
}

variable "monitoring_namespace" {
  description = "Namespace to deploy observability charts"
  type        = string
  default     = "monitoring"
}

##Platform add-ons

variable "kyverno_values" {
  description = "Helm values for Kyverno (replica counts etc.)"
  type        = any
}

variable "jaeger_persistent_storage" {
  description = "Store Jaeger traces on a persistent volume instead of in memory"
  type        = bool
}

variable "jaeger_storage_size" {
  description = "Size of the Jaeger persistent volume"
  type        = string
  default     = "20Gi"
}

variable "argocd_server_insecure" {
  description = "Run argocd-server without its own TLS"
  type        = bool
}

variable "prometheus_extra_values_files" {
  description = "Prometheus values overlays, relative to robotshop-application/"
  type        = list(string)
  default     = []
}
