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

data "aws_caller_identity" "identity" {}

data "aws_region" "region" {}



resource "kubectl_manifest" "deployments_namespace" {
  yaml_body = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: app-space
  labels:
    istio-injection: enabled
EOF

  # On destroy, wait until the namespace is gone, including its database volume claims.
  # This permanently deletes the data in them.
  wait = true

  depends_on = [var.cluster_endpoint]
}

resource "kubectl_manifest" "databases_namespace" {
  yaml_body = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: data-space
EOF

  # On destroy, wait until the namespace is gone, including its database volume claims.
  # This permanently deletes the data in them.
  wait = true

  depends_on = [var.cluster_endpoint]
}

resource "kubectl_manifest" "external_secrets_namespace" {
  yaml_body  = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: external-secrets
EOF
  depends_on = [var.cluster_endpoint]
}

resource "kubectl_manifest" "monitoring_namespace" {
  yaml_body  = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: monitoring
EOF
  depends_on = [var.cluster_endpoint]
}


resource "aws_iam_role" "iam_role_eso" {
  name = "iamrole-eso"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = "${var.oidc_provider_arn}"
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${replace(var.oidc_issuer_url, "https://", "")}:sub" = [
              "system:serviceaccount:external-secrets:eso-sa"
            ]
            "${replace(var.oidc_issuer_url, "https://", "")}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_policy" "iam_eso_policy" {
  name = "iampolicy-eso"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
          "secretsmanager:ListSecrets",
          "secretsmanager:GetResourcePolicy"
        ]
        Resource = [
          "arn:aws:secretsmanager:${data.aws_region.region.name}:${data.aws_caller_identity.identity.account_id}:secret:db-creds-*",
          "arn:aws:secretsmanager:${data.aws_region.region.name}:${data.aws_caller_identity.identity.account_id}:secret:prometheus-db-creds-*"
        ]
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "iampolicyattach-eso" {
  role       = aws_iam_role.iam_role_eso.name
  policy_arn = aws_iam_policy.iam_eso_policy.arn
}


resource "kubernetes_service_account_v1" "eso_sa_external_secrets" {
  metadata {
    name      = "eso-sa"
    namespace = "external-secrets"
    annotations = {
      "eks.amazonaws.com/role-arn" = aws_iam_role.iam_role_eso.arn
    }
  }
  depends_on = [
    aws_iam_role_policy_attachment.iampolicyattach-eso,
    kubectl_manifest.external_secrets_namespace
  ]
}


resource "helm_release" "external_secrets" {
  name       = "external-secrets"
  namespace  = "external-secrets"
  repository = "https://charts.external-secrets.io"
  chart      = "external-secrets"
  version    = "2.8.0"

  values = [
    templatefile("${path.root}/${var.external_secrets_values_file}", {})
  ]

  depends_on = [kubernetes_service_account_v1.eso_sa_external_secrets]
}



resource "kubectl_manifest" "clustersecret_store" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata:
  name: aws-secrets
spec:
  provider:
    aws:
      service: SecretsManager
      region: ${data.aws_region.region.name}
      auth:
        jwt:
          serviceAccountRef:
            name: eso-sa
            namespace: external-secrets
EOF
  depends_on = [
    kubernetes_service_account_v1.eso_sa_external_secrets,
    helm_release.external_secrets
  ]
}



resource "kubectl_manifest" "external_secret_mysql" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: mysql-secret
  namespace: app-space
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: aws-secrets
    kind: ClusterSecretStore
  target:
    name: mysql-secret
  data:
    - secretKey: DB_USER
      remoteRef:
        key: db-creds
        property: DB_USER
    - secretKey: DB_PASSWORD
      remoteRef:
        key: db-creds
        property: DB_PASSWORD
    - secretKey: root-password
      remoteRef:
        key: db-creds
        property: root-password
    - secretKey: DB_HOST
      remoteRef:
        key: db-creds
        property: DB_HOST
EOF
  depends_on = [
    kubectl_manifest.clustersecret_store,
    kubectl_manifest.deployments_namespace
  ]
}


resource "kubectl_manifest" "external_secret_rabbitmq" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: rabbitmq-secret
  namespace: data-space
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: aws-secrets
    kind: ClusterSecretStore
  target:
    name: rabbitmq-secret
  data:
    - secretKey: RABBITMQ_DEFAULT_USER
      remoteRef:
        key: db-creds
        property: RABBITMQ_DEFAULT_USER
    - secretKey: RABBITMQ_DEFAULT_PASS
      remoteRef:
        key: db-creds
        property: RABBITMQ_DEFAULT_PASS
EOF
  depends_on = [
    kubectl_manifest.clustersecret_store,
    kubectl_manifest.databases_namespace
  ]
}

resource "kubectl_manifest" "external_secret_rabbitmq_app_space" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: rabbitmq-secret
  namespace: app-space
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: aws-secrets
    kind: ClusterSecretStore
  target:
    name: rabbitmq-secret
  data:
    - secretKey: RABBITMQ_DEFAULT_USER
      remoteRef:
        key: db-creds
        property: RABBITMQ_DEFAULT_USER
    - secretKey: RABBITMQ_DEFAULT_PASS
      remoteRef:
        key: db-creds
        property: RABBITMQ_DEFAULT_PASS
EOF
  depends_on = [
    kubectl_manifest.clustersecret_store,
    kubectl_manifest.deployments_namespace
  ]
}


resource "kubectl_manifest" "external_secret_shipping" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: shipping-secret
  namespace: app-space
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: aws-secrets
    kind: ClusterSecretStore
  target:
    name: shipping-secret
  data:
    - secretKey: DB_USER
      remoteRef:
        key: db-creds
        property: DB_USER
    - secretKey: DB_PASSWORD
      remoteRef:
        key: db-creds
        property: DB_PASSWORD
    - secretKey: DB_NAME
      remoteRef:
        key: db-creds
        property: DB_NAME
EOF
  depends_on = [
    kubectl_manifest.clustersecret_store,
    kubectl_manifest.deployments_namespace
  ]
}


resource "kubectl_manifest" "mysql_exporter_secret" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: mysql-metrics-credentials
  namespace: monitoring
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: aws-secrets
    kind: ClusterSecretStore
  target:
    name: mysql-exporter-mycnf
  data:
    - secretKey: .my.cnf
      remoteRef:
        key: prometheus-db-creds
        property: mycnf_content
EOF
  depends_on = [
    kubectl_manifest.clustersecret_store,
    kubectl_manifest.monitoring_namespace
  ]
}

resource "kubectl_manifest" "redis_exporter_secret" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: redis-exporter-credentials
  namespace: monitoring
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: aws-secrets
    kind: ClusterSecretStore
  target:
    name: redis-secret
  data:
    - secretKey: REDIS_PASSWORD
      remoteRef:
        key: prometheus-db-creds
        property: REDIS_PASSWORD
EOF
  depends_on = [
    kubectl_manifest.clustersecret_store,
    kubectl_manifest.monitoring_namespace
  ]
}

resource "kubectl_manifest" "gmail_password_alertmanager" {
  yaml_body = <<EOF
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: alertmanager-config
  namespace: monitoring
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: aws-secrets
    kind: ClusterSecretStore
  target:
    name: alertmanager-gmail-secret
  data:
    - secretKey: gmail_password
      remoteRef:
        key: prometheus-db-creds
        property: gmail_password
EOF
  depends_on = [
    kubectl_manifest.clustersecret_store,
    kubectl_manifest.monitoring_namespace
  ]
}

