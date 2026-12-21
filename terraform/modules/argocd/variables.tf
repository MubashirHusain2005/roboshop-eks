variable "cluster_name" {
  type = string
}

variable "app_secrets" {
  type      = string
  default   = "db-creds"
  sensitive = true
}

variable "server_insecure" {
  description = "Run argocd-server without TLS (TLS is then only terminated at the Istio gateway)"
  type        = bool
  default     = true
}

variable "cert_issuer" {
  description = "Let's Encrypt ClusterIssuer the app certificate uses (letsencrypt-staging or letsencrypt-prod)"
  type        = string
  default     = "letsencrypt-prod"
}
