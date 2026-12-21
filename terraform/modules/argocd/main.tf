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

data "aws_secretsmanager_secret_version" "argocd" {
  secret_id = var.app_secrets
}

resource "kubectl_manifest" "argocd_namespace" {
  yaml_body = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: argo-cd
EOF
}



resource "helm_release" "argocd_deploy" {
  name             = "argocd"
  namespace        = "argo-cd"
  create_namespace = false
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.11.7"
  timeout          = "600"
  replace          = true

  values = [
    yamlencode({
      server = {
        service = {
          type = "ClusterIP"
        }

      }

      configs = {
        params = {
          "server.insecure"   = var.server_insecure
          "server.localUsers" = true
        }
      }

      secret = {
        argocdServerAdminPassword = jsondecode(data.aws_secretsmanager_secret_version.argocd.secret_string)["argocdServerAdminPassword"]
      }

      dex = {
        enabled = false
      }
    })
  ]

  depends_on = [kubectl_manifest.argocd_namespace]

}

# With server.insecure = false, argocd-server only serves HTTPS (self-signed cert).
# This tells the Istio gateway to open a TLS connection to it instead of plain HTTP.
resource "kubectl_manifest" "argocd_server_tls" {
  count = var.server_insecure ? 0 : 1

  yaml_body = <<EOF
apiVersion: networking.istio.io/v1beta1
kind: DestinationRule
metadata:
  name: argocd-server-tls
  namespace: argo-cd
spec:
  host: argocd-server.argo-cd.svc.cluster.local
  trafficPolicy:
    tls:
      mode: SIMPLE
      insecureSkipVerify: true
EOF

  depends_on = [helm_release.argocd_deploy]
}

resource "kubectl_manifest" "robot_app" {
  yaml_body = <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: robotshop-app
  namespace: argo-cd
  # Deleting the Application also deletes everything it deployed
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://github.com/MubashirHusain2005/roboshop-eks.git
    targetRevision: master
    path: robotshop-application
    helm:
      valueFiles:
        - values.yaml
      parameters:
        # Which Let's Encrypt ClusterIssuer the app's Certificate uses
        - name: certificate.issuer
          value: ${var.cert_issuer}
        # argocd-server serves TLS itself when not insecure, so Istio must route to 443
        - name: argocd.port
          value: "${var.server_insecure ? 80 : 443}"
  destination:
    server: https://kubernetes.default.svc
    namespace: app-space        
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true   
EOF

  # On destroy, wait for Argo CD to finish removing the app
  wait = true

  depends_on = [
    helm_release.argocd_deploy
  ]
}


