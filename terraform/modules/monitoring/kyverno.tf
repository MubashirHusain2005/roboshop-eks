##Kyverno

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  kyverno_namespace = "kyverno"
  oidc_issuer_host  = replace(var.oidc_issuer_url, "https://", "")

  # Only the controllers that pull image manifests/signatures from ECR get the IRSA role:
  # admission controller (verifyImages at admission) and reports controller (background scans).
  kyverno_irsa_service_accounts = {
    admissionController = "kyverno-admission-controller"
    reportsController   = "kyverno-reports-controller"
  }

  kyverno_irsa_values = {
    for component, sa_name in local.kyverno_irsa_service_accounts : component => {
      rbac = {
        serviceAccount = {
          name = sa_name
          annotations = {
            "eks.amazonaws.com/role-arn" = aws_iam_role.iam_role_kyverno.arn
          }
        }
      }
    }
  }
}

resource "kubernetes_namespace" "kyverno" {
  metadata {
    name = local.kyverno_namespace
    labels = {
      "istio-injection" = "disabled"
    }
  }
}

resource "aws_iam_role" "iam_role_kyverno" {
  name = "${var.cluster_name}-kyverno"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = var.oidc_provider_arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${local.oidc_issuer_host}:sub" = [
              for sa_name in values(local.kyverno_irsa_service_accounts) :
              "system:serviceaccount:${local.kyverno_namespace}:${sa_name}"
            ]
            "${local.oidc_issuer_host}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_policy" "iam_kyverno_policy" {
  name        = "${var.cluster_name}-kyverno-ecr-read"
  description = "Read-only ECR access for Kyverno image verification"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # GetAuthorizationToken does not support resource-level permissions
        Sid      = "ECRAuth"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        # Read-only access to this account's repositories in this region
        Sid    = "ECRReadOnly"
        Effect = "Allow"
        Action = [
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchCheckLayerAvailability",
          "ecr:DescribeImages"
        ]
        Resource = "arn:aws:ecr:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:repository/*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "iampolicyattach-kyverno" {
  role       = aws_iam_role.iam_role_kyverno.name
  policy_arn = aws_iam_policy.iam_kyverno_policy.arn
}

resource "helm_release" "kyverno" {
  name            = "kyverno"
  namespace       = kubernetes_namespace.kyverno.metadata[0].name
  repository      = "https://kyverno.github.io/kyverno/"
  chart           = "kyverno"
  version         = "3.8.1"
  atomic          = true
  cleanup_on_fail = true
  wait            = true
  timeout         = 600

  # Helm deep-merges these in order: environment values first, then IRSA wiring.
  values = [
    yamlencode(var.kyverno_values),
    yamlencode(local.kyverno_irsa_values)
  ]

  depends_on = [
    var.cluster_endpoint,
    # Pods must not start before the role has its permissions
    aws_iam_role_policy_attachment.iampolicyattach-kyverno
  ]
}
