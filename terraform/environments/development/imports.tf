# One-off: adopts resources created by the apply that was interrupted on 2026-12-21.
# Delete this file after the next successful apply.

import {
  to = module.eks.aws_eks_cluster.eks_cluster
  id = "eks-cluster"
}

import {
  to = module.eks.aws_eks_node_group.this["eks-node-group-1"]
  id = "eks-cluster:eks-node-group-1"
}

import {
  to = module.eks.aws_eks_node_group.this["eks-node-group-2"]
  id = "eks-cluster:eks-node-group-2"
}

import {
  to = module.eks.aws_eks_addon.kube-proxy
  id = "eks-cluster:kube-proxy"
}

import {
  to = module.eks.aws_eks_access_entry.terraform_user
  id = "eks-cluster:arn:aws:iam::038774803581:user/terraform-test"
}

import {
  to = module.eks.aws_eks_access_policy_association.terraform_user_admin
  id = "eks-cluster#arn:aws:iam::038774803581:user/terraform-test#arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
}

import {
  to = module.eks.aws_iam_openid_connect_provider.eks
  id = "arn:aws:iam::038774803581:oidc-provider/oidc.eks.eu-west-2.amazonaws.com/id/C22E46A42F7C4C25DC75E20025A109F8"
}

import {
  to = module.eks.aws_iam_role.ebs_csi_driver
  id = "ebs-csi-driver"
}

import {
  to = module.eks.aws_iam_role.vpc_cni
  id = "vpc_cni"
}

import {
  to = module.eks.aws_iam_role_policy_attachment.ebs_csi_driver_attach
  id = "ebs-csi-driver/arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

import {
  to = module.eks.aws_iam_role_policy_attachment.vpc_cni_policy
  id = "vpc_cni/arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

import {
  to = module.eks.aws_security_group.eks-cluster
  id = "sg-03e9a68f497fe9a4a"
}

import {
  to = module.eks.aws_security_group.nodes
  id = "sg-05304dafa5b76d8b6"
}

import {
  to = module.eks.aws_security_group_rule.cluster_ingress_from_nodes
  id = "sg-03e9a68f497fe9a4a_ingress_tcp_443_443_sg-05304dafa5b76d8b6"
}

import {
  to = module.eks.aws_security_group_rule.node_ingress_from_cluster
  id = "sg-05304dafa5b76d8b6_ingress_tcp_1025_65535_sg-03e9a68f497fe9a4a"
}

import {
  to = module.eks.aws_security_group_rule.node_ingress_webhook
  id = "sg-05304dafa5b76d8b6_ingress_tcp_8443_8443_sg-03e9a68f497fe9a4a"
}

import {
  to = module.eks.aws_security_group_rule.karpenter_nodes_to_cluster
  id = "sg-0958810e24f23834d_ingress_tcp_443_443_sg-05304dafa5b76d8b6"
}

import {
  to = module.eks.aws_security_group_rule.node_to_node
  id = "sg-05304dafa5b76d8b6_ingress_all_0_0_self"
}

import {
  to = module.eks.aws_security_group_rule.node_ssh_from_vpc
  id = "sg-05304dafa5b76d8b6_ingress_tcp_22_22_10.0.0.0/16"
}
