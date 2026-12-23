provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_ca)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args = [
      "eks",
      "get-token",
      "--cluster-name",
      module.eks.cluster_name,
      "--region",
      var.region
    ]
  }
}

provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_ca)

    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args = [
        "eks",
        "get-token",
        "--cluster-name",
        module.eks.cluster_name,
        "--region",
        var.region
      ]
    }
  }
}

provider "kubectl" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_ca)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args = [
      "eks",
      "get-token",
      "--cluster-name",
      module.eks.cluster_name,
      "--region",
      var.region
    ]
  }
}


locals {
  # Helm values live in the chart folder at the repo root.
  # path.root is this environment folder, so go up three levels.
  values_dir = "${path.root}/../../../robotshop-application"
}

module "iam" {
  source = "../../modules/iam"
}

module "vpc" {
  source                   = "../../modules/vpc"
  vpc_flow_logs_role       = module.iam.vpc_flow_logs_role
  vpc_cidr                 = var.vpc_cidr
  azs                      = var.azs
  single_nat_gateway       = var.single_nat_gateway
  log_retention_days       = var.log_retention_days
  kms_deletion_window_days = var.kms_deletion_window_days

  # Reuse the AWS-managed monitor (only one SERVICE monitor allowed per account)
  existing_anomaly_monitor_arn = "arn:aws:ce::038774803581:anomalymonitor/4f311161-087f-419e-96ea-feb92172f9f8"

  depends_on = [module.iam]
}

module "eks" {
  source               = "../../modules/eks"
  clus_vers            = var.clus_vers
  vpc_id               = module.vpc.vpc_id
  iam_cluster_role_arn = module.iam.iam_cluster_role_arn
  nodegroup_role_arn   = module.iam.nodegroup_role_arn
  private_subnet_ids   = values(module.vpc.private_subnet_ids)
  kms_key_arn          = module.vpc.kms_key_arn
  environment          = var.environment
  node_groups          = var.node_groups

  endpoint_public_access    = var.endpoint_public_access
  public_access_cidrs       = var.public_access_cidrs
  enabled_cluster_log_types = var.enabled_cluster_log_types

  depends_on = [module.iam, module.vpc]
}

module "karpenter" {
  source                = "../../modules/karpenter"
  node_instance_profile = module.iam.node_instance_profile.name
  cluster_id            = module.eks.cluster_id
  oidc_provider_arn     = module.eks.oidc_provider_arn
  oidc_issuer_url       = module.eks.oidc_issuer_url
  cluster_endpoint      = module.eks.cluster_endpoint
  nodegroup_role_arn    = module.iam.nodegroup_role_arn
  aws_region            = var.region

  ami_alias         = var.karpenter_ami_alias
  capacity_types    = var.karpenter_capacity_types
  cpu_limit         = var.karpenter_cpu_limit
  memory_limit      = var.karpenter_memory_limit
  consolidate_after = var.karpenter_consolidate_after

  depends_on = [module.eks, module.iam]
}

module "cert-manager" {
  source                   = "../../modules/cert-manager"
  cluster_endpoint         = module.eks.cluster_endpoint
  cert_manager_values_file = "${local.values_dir}/cert-manager-values.yaml"
  oidc_provider_arn        = module.eks.oidc_provider_arn
  oidc_issuer_url          = module.eks.oidc_issuer_url
  domain_name              = var.domain_name
  acme_email               = var.acme_email

  depends_on = [module.eks]
}

module "external-dns" {
  source                   = "../../modules/external-dns"
  oidc_issuer_url          = module.eks.oidc_issuer_url
  oidc_provider_arn        = module.eks.oidc_provider_arn
  external_dns_policy_name = var.external_dns_policy_name
  external_dns_name        = var.external_dns_name
  external_dns_ns          = var.external_dns_ns
  external_dns_rolename    = var.external_dns_rolename
  external_dns_values_file = "${local.values_dir}/external-dns-values.tpl.yaml"
  domain_name              = var.domain_name
  txt_owner_id             = "${var.environment}-cluster"

  depends_on = [module.eks]
}

module "istio" {
  source             = "../../modules/istio"
  istiod_values_file = "${local.values_dir}/istiod-values.yaml"
  cluster_id         = module.eks.cluster_id

  jaeger_persistent_storage = var.jaeger_persistent_storage
  jaeger_storage_size       = var.jaeger_storage_size

  # Without this, destroy removes the nodes and our cluster access while Istio is still uninstalling
  depends_on = [module.eks]
}

module "eso" {
  source            = "../../modules/eso"
  cluster_endpoint  = module.eks.cluster_endpoint
  oidc_issuer_url   = module.eks.oidc_issuer_url
  oidc_provider_arn = module.eks.oidc_provider_arn
  # The eso module prefixes this with path.root itself, so pass it relative to path.root.
  external_secrets_values_file = "../../../robotshop-application/eso-values.yaml"
  kms_key_id                   = module.vpc.kms_key_id

  depends_on = [module.eks]
}

module "monitoring" {
  source                 = "../../modules/monitoring"
  cluster_name           = module.eks.cluster_name
  monitoring_namespace   = var.monitoring_namespace
  cluster_endpoint       = module.eks.cluster_endpoint
  prometheus_values_file = "${local.values_dir}/prometheus-values.yaml"
  prometheus_extra_values_files = [
    for f in var.prometheus_extra_values_files : "${local.values_dir}/${f}"
  ]
  kyverno_values    = var.kyverno_values
  oidc_issuer_url   = module.eks.oidc_issuer_url
  oidc_provider_arn = module.eks.oidc_provider_arn

  depends_on = [module.eks, module.istio, module.eso]
}

module "argocd" {
  source          = "../../modules/argocd"
  cluster_name    = module.eks.cluster_name
  server_insecure = var.argocd_server_insecure
  cert_issuer     = var.cert_issuer

  depends_on = [module.eks, module.istio, module.eso, module.external-dns, module.cert-manager, module.karpenter]
}

# Removes the ESO validating webhook on destroy so namespaces can be deleted.
# Destroy-time provisioners cannot read variables or modules, so the cluster name is literal.
resource "null_resource" "cleanup_script" {
  provisioner "local-exec" {
    when    = destroy
    command = <<EOT
      aws eks update-kubeconfig --region eu-west-2 --name eks-cluster
      kubectl delete validatingwebhookconfiguration externalsecret-validate --ignore-not-found
    EOT
  }
}

# Updates the local kubeconfig after the cluster is created.
resource "null_resource" "update_kubeconfig" {
  provisioner "local-exec" {
    command = "aws eks --region ${var.region} update-kubeconfig --name ${module.eks.cluster_name}"
  }

  depends_on = [module.eks]
}
