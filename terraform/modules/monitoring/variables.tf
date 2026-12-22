
variable "cluster_endpoint" {
  type = string
}

variable "prometheus_values_file" {
  type        = string
  description = "Path to Prometheus Helm values file (from root where terraform is run)"
}

variable "prometheus_secret_name" {
  type    = string
  default = "prometheus-db-creds"
}

##Grafana

variable "cluster_name" {
  type = string
}

variable "monitoring_namespace" {
  description = "Namespace to deploy observability charts"
  type        = string
  default     = "monitoring"
}


variable "kyverno_values" {
  description = "Additional Helm values for the Kyverno chart."
  type        = any
  default = {
    admissionController = {
      replicas = 2
    }
    backgroundController = {
      replicas = 2
    }
    cleanupController = {
      replicas = 1
    }
    reportsController = {
      replicas = 1
    }
  }
}

variable "prometheus_extra_values_files" {
  description = "Extra Prometheus values files layered on top of the base file, e.g. a prod overlay"
  type        = list(string)
  default     = []
}


variable "oidc_issuer_url" {
  type = string
}

variable "oidc_provider_arn" {
  type = string
}