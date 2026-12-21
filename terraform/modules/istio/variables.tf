variable "cluster_id" {
  type = string
}

variable "istiod_values_file" {
  type = string
}

variable "jaeger_persistent_storage" {
  description = "Store Jaeger traces on a persistent volume (badger) instead of in memory"
  type        = bool
  default     = false
}

variable "jaeger_storage_size" {
  description = "Size of the Jaeger persistent volume"
  type        = string
  default     = "20Gi"
}

variable "jaeger_storage_class" {
  description = "StorageClass for the Jaeger persistent volume"
  type        = string
  default     = "gp2"
}

variable "jaeger_retention" {
  description = "How long Jaeger keeps traces when persistent storage is on"
  type        = string
  default     = "72h0m0s"
}
