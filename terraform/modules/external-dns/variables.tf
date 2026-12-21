variable "oidc_issuer_url" {
  type = string
}

variable "oidc_provider_arn" {
  type = string
}

variable "external_dns_policy_name" {
  type = string
}

variable "external_dns_name" {
  type = string
}

variable "external_dns_ns" {
  type = string
}

variable "external_dns_rolename" {
  type = string
}

variable "external_dns_values_file" {
  description = "Path to the Helm values YAML file for external-dns"
  type        = string
}

variable "bucket" {
  description = "Bucket Name"
  default     = "terraformstatebucket00534353432534523"
}

variable "domain_name" {
  description = "Route53 public hosted zone that external-dns manages records in"
  type        = string
}

variable "txt_owner_id" {
  description = "external-dns TXT owner ID; must be unique per cluster sharing a hosted zone"
  type        = string
}
