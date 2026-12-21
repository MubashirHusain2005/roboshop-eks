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


#EKS AWS authentication,AWS IAM trusts identity tokens issued by my EKS cluster

data "tls_certificate" "eks" {
  url = data.aws_eks_cluster.eks.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks" {
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.eks.certificates[0].sha1_fingerprint]
  url             = data.aws_eks_cluster.eks.identity[0].oidc[0].issuer
}


#EKS Cluster

resource "aws_eks_cluster" "eks_cluster" {
  name    = var.cluster_name
  version = var.clus_vers

  role_arn = var.iam_cluster_role_arn

  # Control-plane log types sent to CloudWatch (api, audit, authenticator, controllerManager, scheduler)
  enabled_cluster_log_types = var.enabled_cluster_log_types

  # Controls how Kubernetes API authentication works
  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = false
  }


  # Tells EKS which subnets to use for control-plane ENIs
  vpc_config {
    subnet_ids = var.private_subnet_ids

    endpoint_private_access = true
    endpoint_public_access  = var.endpoint_public_access
    public_access_cidrs     = var.endpoint_public_access ? var.public_access_cidrs : null
  }

  encryption_config {
    provider {
      key_arn = var.kms_key_arn
    }
    resources = ["secrets"]
  }

  tags = {
    Environment = var.environment
    Project     = "eks-assignment"
  }


  # Only used when a cluster is created. Without this, a different value on a running
  # cluster makes Terraform destroy and rebuild it.
  lifecycle {
    ignore_changes = [access_config[0].bootstrap_cluster_creator_admin_permissions]
  }

  depends_on = [
    var.iam_cluster_role_arn
  ]
}

#Kubernetes addons which dont require IRSA

resource "aws_eks_addon" "kube-proxy" {
  cluster_name                = aws_eks_cluster.eks_cluster.name
  addon_name                  = "kube-proxy"
  resolve_conflicts_on_update = "OVERWRITE"

}

resource "aws_eks_addon" "metrics_server" {
  cluster_name                = aws_eks_cluster.eks_cluster.name
  addon_name                  = "metrics-server"
  resolve_conflicts_on_update = "OVERWRITE"


      depends_on =  [aws_eks_node_group.this]

}

##Kubernetes addons which do require IRSA


##EBS CSI Driver 

resource "aws_iam_role" "ebs_csi_driver" {
  name = "ebs-csi-driver"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = "${aws_iam_openid_connect_provider.eks.arn}"
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub" = "system:serviceaccount:kube-system:ebs-csi-controller-sa",
            "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ebs_csi_driver_attach" {
  role       = aws_iam_role.ebs_csi_driver.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}



resource "aws_eks_addon" "ebs_csi_driver" {
  cluster_name                = aws_eks_cluster.eks_cluster.name
  addon_name                  = "aws-ebs-csi-driver"
  resolve_conflicts_on_update = "OVERWRITE"
  resolve_conflicts_on_create = "OVERWRITE"
  configuration_values        = null
  preserve                    = true
  service_account_role_arn    = aws_iam_role.ebs_csi_driver.arn

  depends_on = [
    aws_iam_openid_connect_provider.eks,
    aws_iam_role_policy_attachment.ebs_csi_driver_attach,
    aws_eks_node_group.this
  ]

}

##VPC CNI add-on

resource "aws_iam_role" "vpc_cni" {
  name = "vpc_cni"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = "${aws_iam_openid_connect_provider.eks.arn}"
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub" = "system:serviceaccount:kube-system:aws-node",
            "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "vpc_cni_policy" {
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
  role       = aws_iam_role.vpc_cni.name
}



resource "aws_eks_addon" "vpc_cni" {
  cluster_name                = aws_eks_cluster.eks_cluster.name
  addon_name                  = "vpc-cni"
  resolve_conflicts_on_update = "OVERWRITE"
  resolve_conflicts_on_create = "OVERWRITE"
  configuration_values        = null
  preserve                    = true
  service_account_role_arn    = aws_iam_role.vpc_cni.arn

  depends_on = [
    aws_iam_openid_connect_provider.eks,
    aws_iam_role_policy_attachment.vpc_cni_policy,
    aws_eks_node_group.this
  ]
}

##Managed node groups, one per entry in var.node_groups (the map key is the node group name)
resource "aws_eks_node_group" "this" {
  for_each = var.node_groups

  cluster_name    = aws_eks_cluster.eks_cluster.name
  node_role_arn   = var.nodegroup_role_arn
  node_group_name = each.key

  subnet_ids = var.private_subnet_ids

  capacity_type  = each.value.capacity_type
  instance_types = each.value.instance_types

  scaling_config {
    desired_size = each.value.desired_size
    max_size     = each.value.max_size
    min_size     = each.value.min_size
  }

  labels = {
    workload = "app" ##Label for  Node affinity
  }


  update_config {
    max_unavailable = 1 #Only one node should be taken offline during drainage
  }


  tags = {
    "kubernetes.io/cluster/${aws_eks_cluster.eks_cluster.name}" = "owned"
  }



  depends_on = [var.nodegroup_role_arn]

}

##Security Groups


##This security group essentially means that the control plane can talk out to anywhere.This is needed because your control plane
##needs access to worker nodes, webhooks, cluster addons
resource "aws_security_group" "eks-cluster" {
  name        = "cluster-sg"
  description = "Controls who the EKS Control Plane can talk to"
  vpc_id      = var.vpc_id

  egress {
    description = "Allow all outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name                                                      = "cluster-sg"
    "kubernetes.io/cluster/${aws_eks_cluster.eks_cluster.id}" = "owned"
  }
}

resource "aws_security_group" "nodes" {
  name        = "node-sg"
  description = "Allow nodes to communicate with each other on all ports"
  vpc_id      = var.vpc_id

  # Ingress rules are separate aws_security_group_rule resources below.
  # Don't add inline ingress blocks here: Terraform would delete the separate rules.

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name                                                      = "node-sg"
    "karpenter.sh/discovery"                                  = aws_eks_cluster.eks_cluster.id
    "kubernetes.io/cluster/${aws_eks_cluster.eks_cluster.id}" = "owned"
  }

}


resource "aws_security_group_rule" "node_to_node" {
  description       = "Allows node to node communication"
  type              = "ingress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  self              = true
  security_group_id = aws_security_group.nodes.id
}

resource "aws_security_group_rule" "node_ssh_from_vpc" {
  description       = "Allow SSH traffic from within VPC only"
  type              = "ingress"
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = ["10.0.0.0/16"]
  security_group_id = aws_security_group.nodes.id
}

resource "aws_security_group_rule" "cluster_ingress_from_nodes" {
  description              = "Allow nodes to communicate with k8s API server"
  type                     = "ingress"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.nodes.id
  security_group_id        = aws_security_group.eks-cluster.id

  ### Nodes → control plane on 443: Nodes need to reach the Kubernetes API server
  ##on port 443 to register themselves, report status and recieve instructions
  ##Without this nodes cant join the cluster
}

resource "aws_security_group_rule" "node_ingress_from_cluster" {
  description              = "Allow cluster to communicate with nodes"
  type                     = "ingress"
  from_port                = 1025
  to_port                  = 65535
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.eks-cluster.id
  security_group_id        = aws_security_group.nodes.id

  # Control Plane → nodes on 1025-65535: The API server needs to reach kubelets on the nodes
  #for log streaming, exec into the pods and port forwarding.
  #Kubelet listens on port 10250 and the ephemeral ports used by services fall in the higher range

}


resource "aws_security_group_rule" "node_ingress_webhook" {
  description              = "Allow cluster to reach node webhooks"
  type                     = "ingress"
  from_port                = 8443
  to_port                  = 8443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.eks-cluster.id
  security_group_id        = aws_security_group.nodes.id

  #Control plane → nodes on 8443.Webhook port.Kubernetes
  #admission controllers and mutating webhooks run on the nodes and listen on 8443.
  #The API server needs to reach them to validate or mutate resources before they are created.
}



##Managed nodes and the control plane use the security group EKS creates, while Karpenter nodes use node-sg.
##These two rules let pods on both kinds of node talk to each other (CoreDNS, app traffic, webhooks)
##and let the control plane reach the kubelet on Karpenter nodes.
resource "aws_security_group_rule" "managed_nodes_from_karpenter_nodes" {
  description              = "Allow all traffic from Karpenter nodes"
  type                     = "ingress"
  from_port                = 0
  to_port                  = 0
  protocol                 = "-1"
  source_security_group_id = aws_security_group.nodes.id
  security_group_id        = aws_eks_cluster.eks_cluster.vpc_config[0].cluster_security_group_id
}

resource "aws_security_group_rule" "karpenter_nodes_from_managed_nodes" {
  description              = "Allow all traffic from managed nodes and the control plane"
  type                     = "ingress"
  from_port                = 0
  to_port                  = 0
  protocol                 = "-1"
  source_security_group_id = aws_eks_cluster.eks_cluster.vpc_config[0].cluster_security_group_id
  security_group_id        = aws_security_group.nodes.id
}

resource "aws_security_group_rule" "karpenter_nodes_to_cluster" {
  type                     = "ingress"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.nodes.id
  security_group_id        = aws_eks_cluster.eks_cluster.vpc_config[0].cluster_security_group_id
  description              = "Allow Karpenter nodes to reach EKS API"

  ##Karpenter nodes → cluster security group on 443.Karpenter runs as a pod
  ##on your nodes and needs to talk to the EKS API to provision new  nodes.
  ##This rile allows Karpenter specifically to reach the cluster's managed secruity group-seperate from the 
  ##custom SG as EKS manages that one internally.
}
