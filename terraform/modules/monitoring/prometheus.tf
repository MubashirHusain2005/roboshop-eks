data "aws_secretsmanager_secret" "prometheus_secrets" {
  name = var.prometheus_secret_name
}


##Promethues + Grafana to collect core Kubernetes metrics
resource "helm_release" "prometheus" {
  name       = "prometheus"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  namespace  = "monitoring"
  version    = "96.9.1"

  create_namespace = false
  wait             = true
  atomic           = false
  cleanup_on_fail  = false
  timeout          = 900

  # Base values first, then any environment-specific overlays (later files win)
  values = concat(
    [file(var.prometheus_values_file)],
    [for f in var.prometheus_extra_values_files : file(f)]
  )

}


##Prometheus Mysql Exporter to collect mysql metrics
resource "helm_release" "mysql_exporter" {
  name       = "mysql-exporter"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "prometheus-mysql-exporter"
  namespace  = "monitoring"
  version    = "1.10.0"

  values = [
    yamlencode({
      serviceMonitor = {
        enabled          = true
        additionalLabels = { release = "prometheus" }
      }
      extraVolumeMounts = [
        {
          name      = "mysql-mycnf"
          mountPath = "/home/.my.cnf"
          subPath   = ".my.cnf"
          readOnly  = true
        }
      ]
      extraVolumes = [
        {
          name = "mysql-mycnf"
          secret = {
            secretName = "mysql-exporter-mycnf"
          }
        }
      ]
    })
  ]

  depends_on = [
    helm_release.prometheus
  ]
}

## Redis exporter to collect redis metrics
resource "helm_release" "redis_exporter" {
  name       = "redis-exporter"
  namespace  = "monitoring"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "prometheus-redis-exporter"
  version    = "6.21.0"

  values = [
    yamlencode({
      redisAddress = "redis://redis.data-space.svc.cluster.local:6379"

      existingSecret            = "redis-secret"
      existingSecretPasswordKey = "REDIS_PASSWORD"

      serviceMonitor = {
        enabled   = true
        namespace = "monitoring"
        interval  = "15s"
        labels = {
          release = "prometheus"
        }
      }
    })
  ]

  depends_on = [
    helm_release.prometheus,
  ]
}


##Alerts
resource "kubectl_manifest" "platform_alerts" {
  yaml_body = <<-EOF
    apiVersion: monitoring.coreos.com/v1
    kind: PrometheusRule
    metadata:
      name: platform-alerts
      namespace: monitoring
      labels:
        release: ${helm_release.prometheus.name}
    spec:
      groups:
        - name: node-alerts
          rules:
            - alert: HighNodeCPU
              expr: 100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100) > 85
              for: 15m
              labels:
                severity: warning
              annotations:
                summary: "High CPU on node {{ $labels.instance }}"
                description: "CPU has been above 85% for 15 minutes ({{ $value | humanize }}%)."
                runbook_url: "https://github.com/YOUR_REPO/blob/main/runbooks/high-node-cpu.md"

            - alert: HighNodeMemory
              expr: (1 - (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)) * 100 > 90
              for: 10m
              labels:
                severity: critical
              annotations:
                summary: "High memory on node {{ $labels.instance }}"
                description: "Memory has been above 90% for 10 minutes ({{ $value | humanize }}%)."
                runbook_url: "https://github.com/YOUR_REPO/blob/main/runbooks/high-node-memory.md"

        - name: workload-alerts
          rules:
            - alert: PodRestarting
              expr: increase(kube_pod_container_status_restarts_total[15m]) > 3
              labels:
                severity: warning
              annotations:
                summary: "Pod {{ $labels.namespace }}/{{ $labels.pod }} is restarting"
                description: "Container {{ $labels.container }} restarted more than 3 times in 15 minutes."
                runbook_url: "https://github.com/YOUR_REPO/blob/main/runbooks/pod-restarting.md"

            - alert: HighErrorRate
              expr: |
                100 * sum by (destination_service_name) (
                  rate(istio_requests_total{reporter="destination", destination_workload_namespace="app-space", response_code=~"5.."}[5m]))
                / sum by (destination_service_name) (
                  rate(istio_requests_total{reporter="destination", destination_workload_namespace="app-space"}[5m]))
                > 5
              for: 5m
              labels:
                severity: critical
              annotations:
                summary: "{{ $labels.destination_service_name }} is returning errors"
                description: "More than 5% of requests have failed for 5 minutes ({{ $value | humanize }}%)."
                runbook_url: "https://github.com/YOUR_REPO/blob/main/runbooks/high-error-rate.md"
  EOF

  depends_on = [helm_release.prometheus]
}



