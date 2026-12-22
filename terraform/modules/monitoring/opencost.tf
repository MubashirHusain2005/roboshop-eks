##OpenCost - allocates node/PV cost to namespaces, pods and controllers using Prometheus data.
## Pricing comes from the public AWS on-demand price list, so no AWS credentials are needed.
resource "helm_release" "opencost" {
  name             = "opencost"
  repository       = "https://opencost.github.io/opencost-helm-chart"
  chart            = "opencost"
  version          = "2.5.37"
  namespace        = "opencost"
  create_namespace = true
  timeout          = 600

  values = [yamlencode({
    opencost = {
      exporter = {
        # Shown in the UI and attached to every cost metric; keeps dev/prod apart.
        defaultClusterId = var.cluster_name
      }

      prometheus = {
        internal = {
          enabled       = true
          serviceName   = "prometheus-kube-prometheus-prometheus"
          namespaceName = var.monitoring_namespace
          port          = 9090
        }
      }

      metrics = {
        # kube-prometheus-stack already runs kube-state-metrics, so only emit the
        # few KSM v1 metrics OpenCost needs that KSM v2 dropped (avoids duplicates).
        kubeStateMetrics = {
          emitKsmV1MetricsOnly = true
        }
        # Lets Prometheus scrape OpenCost's cost metrics (node_cpu_hourly_cost etc.)
        # so Grafana can chart them. The release label matches the stack's selector.
        serviceMonitor = {
          enabled          = true
          additionalLabels = { release = helm_release.prometheus.name }
        }
      }

      ui = {
        enabled = true
      }
    }
  })]

  depends_on = [helm_release.prometheus]
}

## Grafana dashboard: cost per namespace, picked up by the kube-prometheus-stack
## Grafana sidecar (it loads ConfigMaps labelled grafana_dashboard=1 in its namespace).
resource "kubectl_manifest" "opencost_dashboard" {
  yaml_body = yamlencode({
    apiVersion = "v1"
    kind       = "ConfigMap"
    metadata = {
      name      = "opencost-namespace-cost-dashboard"
      namespace = var.monitoring_namespace
      labels = {
        grafana_dashboard = "1"
      }
    }
    data = {
      "opencost-namespace-cost.json" = file("${path.module}/dashboards/opencost-namespace-cost.json")
    }
  })

  depends_on = [helm_release.opencost]
}
