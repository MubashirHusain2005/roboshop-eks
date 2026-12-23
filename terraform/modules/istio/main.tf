terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.2.0"
    }

    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.23.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.12.0"
    }

    kubectl = {
      source  = "gavinbunney/kubectl"
      version = ">= 1.7.0"
    }

    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
  }
}


locals {
  istio_charts_url = "https://blob.istio.io/istio-release/charts"
}


resource "kubectl_manifest" "istio_namespace" {
  yaml_body = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: istio-system
EOF
}

###Installs Istio's CRDS
resource "helm_release" "istio_base" {
  name             = "istio-base"
  repository       = local.istio_charts_url
  chart            = "base"
  namespace        = "istio-system"
  create_namespace = false
  version          = "1.29.0"
  timeout          = 120
  cleanup_on_fail  = true
  force_update     = false

  depends_on = [kubectl_manifest.istio_namespace]

}

#Istio's Control Plane
resource "helm_release" "istiod" {

  name            = "istiod"
  chart           = "istiod"
  repository      = local.istio_charts_url
  namespace       = "istio-system"
  version         = "1.29.0"
  timeout         = 120
  cleanup_on_fail = true
  force_update    = false

  values = [
    file(var.istiod_values_file)
  ]


  depends_on = [helm_release.istio_base,
    kubectl_manifest.jaeger, kubectl_manifest.istio_namespace
  ]

}
##Creates an Envoy based gateway to receive traffic from outside the cluster
resource "helm_release" "istio_ingress" {
  name            = "istio-ingress"
  chart           = "gateway"
  namespace       = "istio-system"
  repository      = local.istio_charts_url
  version         = "1.29.0"
  timeout         = 500
  cleanup_on_fail = true
  force_update    = false

  depends_on = [helm_release.istiod, kubectl_manifest.istio_namespace]
}

##Addons

##UI to see service mesh 
resource "helm_release" "kiali" {
  name             = "kiali-server"
  chart            = "kiali-server"
  repository       = "https://kiali.org/helm-charts"
  version          = "2.21.0" # matches Istio 1.29
  namespace        = "istio-system"
  create_namespace = true

  set = [
    {
      name  = "auth.strategy"
      value = "anonymous"
    },
    {
      name  = "deployment.metrics.enabled"
      value = "true"
    },
    {
      name  = "external_services.prometheus.url"
      value = "http://prometheus-kube-prometheus-prometheus.monitoring.svc.cluster.local:9090"
    },
    {
      name  = "rbac.clusterRole"
      value = "true"
    },
    {
      name  = "external_services.tracing.url"
      value = "http://my-jaeger-query.jaeger.svc.cluster.local:16686"
    }
  ]

  depends_on = [helm_release.istiod, kubectl_manifest.jaeger]

}


###Jaeger for Latency Monitoring between Microservices

resource "kubectl_manifest" "jaeger_namespace" {
  yaml_body = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: jaeger
EOF
}


resource "kubectl_manifest" "jaeger_pvc" {
  count = var.jaeger_persistent_storage ? 1 : 0

  yaml_body = <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: jaeger-badger
  namespace: jaeger
spec:
  accessModes:
    - ReadWriteOnce
  storageClassName: ${var.jaeger_storage_class}
  resources:
    requests:
      storage: ${var.jaeger_storage_size}
EOF

  depends_on = [kubectl_manifest.jaeger_namespace]
}

# Jaeger all-in-one, run directly instead of through the Jaeger operator
# (deprecated, and its CronJob API was removed from Kubernetes in 1.25).
resource "kubectl_manifest" "jaeger" {
  yaml_body = <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-jaeger
  namespace: jaeger
  labels:
    app: my-jaeger
spec:
  replicas: 1
  # The badger volume can only be used by one pod at a time
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app: my-jaeger
  template:
    metadata:
      labels:
        app: my-jaeger
    spec:
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        fsGroup: 10001
      containers:
        - name: jaeger
          image: jaegertracing/all-in-one:1.54
          env:
            - name: LOG_LEVEL
              value: info
            # Istio sends traces in Zipkin format
            - name: COLLECTOR_ZIPKIN_HOST_PORT
              value: ":9411"
%{if var.jaeger_persistent_storage~}
            # Badger keeps traces on an EBS volume so they survive pod restarts.
            - name: SPAN_STORAGE_TYPE
              value: badger
            - name: BADGER_EPHEMERAL
              value: "false"
            - name: BADGER_DIRECTORY_KEY
              value: /badger/key
            - name: BADGER_DIRECTORY_VALUE
              value: /badger/data
            - name: BADGER_SPAN_STORE_TTL
              value: ${var.jaeger_retention}
%{else~}
            - name: SPAN_STORAGE_TYPE
              value: memory
            - name: MEMORY_MAX_TRACES
              value: "100000"
%{endif~}
          ports:
            - name: query
              containerPort: 16686
            - name: zipkin
              containerPort: 9411
            - name: admin
              containerPort: 14269
          readinessProbe:
            httpGet:
              path: /
              port: admin
            initialDelaySeconds: 5
          livenessProbe:
            httpGet:
              path: /
              port: admin
            initialDelaySeconds: 15
%{if var.jaeger_persistent_storage~}
          volumeMounts:
            - name: badger-data
              mountPath: /badger
      volumes:
        - name: badger-data
          persistentVolumeClaim:
            claimName: jaeger-badger
%{endif~}
EOF

  depends_on = [kubectl_manifest.jaeger_namespace, kubectl_manifest.jaeger_pvc]
}

# Jaeger UI/API, used by Kiali
resource "kubectl_manifest" "jaeger_query_service" {
  yaml_body = <<EOF
apiVersion: v1
kind: Service
metadata:
  name: my-jaeger-query
  namespace: jaeger
spec:
  selector:
    app: my-jaeger
  ports:
    - name: http-query
      port: 16686
      targetPort: query
EOF

  depends_on = [kubectl_manifest.jaeger_namespace]
}

# Trace intake. The name must match meshConfig...zipkin.address in istiod-values.yaml
resource "kubectl_manifest" "jaeger_collector_service" {
  yaml_body = <<EOF
apiVersion: v1
kind: Service
metadata:
  name: jaeger-collector
  namespace: jaeger
spec:
  selector:
    app: my-jaeger
  ports:
    - name: http-zipkin
      port: 9411
      targetPort: zipkin
EOF

  depends_on = [kubectl_manifest.jaeger_namespace]
}
