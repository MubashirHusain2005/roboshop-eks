variable "create_namespace" {
  type    = bool
  default = true
}


variable "cluster_endpoint" {
  type = string
}


variable "cert_manager_values_file" {
  description = "Path to the cert-manager values.yaml file"
  type        = string

}

variable "oidc_provider_arn" {
  type = string
}

variable "oidc_issuer_url" {
  type = string
}

variable "acme_email" {
  type        = string
  description = "Email for Let's Encrypt notifications"
  sensitive   = true
}

variable "domain_name" {
  type        = string
  description = "Route53 public hosted zone used for DNS-01 validation"
}