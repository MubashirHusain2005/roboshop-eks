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

data "aws_caller_identity" "current" {}


#Acts as the dead letter queue, so if the message fails to send after 5 attempts it goes here for debugging
resource "aws_sqs_queue" "karpenter_interruption_dlq" {
  name = "karpenter-spot-events-dlq"

  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true

  tags = {
    "karpenter.sh/discovery" = var.cluster_id
  }

  depends_on = [var.cluster_id]

}

##Acts as the main queue, karpenter picks a message from the main queue and deletes it when done, if message failed to send goes to dead letter queue
resource "aws_sqs_queue" "karpenter_interruption" {
  name                       = "karpenter-spot-events"
  message_retention_seconds  = 1209600
  visibility_timeout_seconds = 300
  delay_seconds              = 0
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.karpenter_interruption_dlq.arn
    maxReceiveCount     = 5
  })

  tags = {
    "karpenter.sh/discovery" = var.cluster_id
  }

  depends_on = [var.cluster_id]
}

##This policy ensres that only EventBridge is allowed to send messages,without this spot interruption events cant reach the SQS queue
resource "aws_sqs_queue_policy" "karpenter_interruption_policy" {
  queue_url = aws_sqs_queue.karpenter_interruption.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "events.amazonaws.com"
        }
        Action   = "sqs:SendMessage"
        Resource = aws_sqs_queue.karpenter_interruption.arn
        Condition = {
          ArnEquals = {
            "aws:SourceArn" = [
              aws_cloudwatch_event_rule.spot_interruption_rule.arn,
              aws_cloudwatch_event_rule.rebalance_recommendation_rule.arn
            ]
          }
        }
      }
    ]
  })
  depends_on = [
    aws_cloudwatch_event_rule.spot_interruption_rule,
    aws_cloudwatch_event_rule.rebalance_recommendation_rule,
    var.cluster_id
  ]
}

##Watches for specific events happening in AWS and watches for the EC2 Spot interruption warning
resource "aws_cloudwatch_event_rule" "spot_interruption_rule" {
  name          = "karpenter-spot-interruption"
  description   = "Capture EC2 spot interruption warnings"
  event_pattern = <<PATTERN
{
  "source": ["aws.ec2"],
  "detail-type": ["EC2 Spot Instance Interruption Warning"]
}
PATTERN
}

resource "aws_cloudwatch_event_rule" "rebalance_recommendation_rule" {
  name        = "karpenter-rebalance-recommendation"
  description = "Capture EC2 Instance Rebalance Recommendations"

  event_pattern = <<PATTERN
{
  "source": ["aws.ec2"],
  "detail-type": ["EC2 Instance Rebalance Recommendation"]
}
PATTERN
}



##This acts as a target, so that the events can go to SQS
resource "aws_cloudwatch_event_target" "rebalance_to_sqs" {
  rule      = aws_cloudwatch_event_rule.rebalance_recommendation_rule.name
  target_id = "KarpenterRebalance"
  arn       = aws_sqs_queue.karpenter_interruption.arn
}


resource "aws_cloudwatch_event_target" "spot_to_sqs" {
  rule      = aws_cloudwatch_event_rule.spot_interruption_rule.name
  target_id = "KarpenterSpotInterruption"
  arn       = aws_sqs_queue.karpenter_interruption.arn
}


##IAM Instance Profile

resource "aws_iam_instance_profile" "karpenter" {
  name = "karpenter-controller"
  role = aws_iam_role.karpenter_profile_instance_role.name
}

resource "aws_iam_policy" "instance_profile_policy" {
  name        = "instance_profile-karpenter-policy"
  description = "instance profile for karpenter policy"

  policy = jsonencode({
    "Version" : "2012-10-17",
    "Statement" : [
      {
        "Effect" : "Allow",
        "Action" : [
          "ec2:DescribeInstances",
          "ec2:DescribeInstanceTypes",
          "ec2:DescribeRouteTables",
          "ec2:DescribeSecurityGroups",
          "ec2:DescribeSubnets",
          "ec2:DescribeVolumes",
          "ec2:DescribeVolumesModifications",
          "ec2:DescribeVpcs",
          "eks:DescribeCluster"
        ],
        "Resource" : "*"
      },
      {
        "Effect" : "Allow",
        "Action" : [
          "ec2:AssignPrivateIpAddresses",
          "ec2:AttachNetworkInterface",
          "ec2:CreateNetworkInterface",
          "ec2:DeleteNetworkInterface",
          "ec2:DescribeInstances",
          "ec2:DescribeTags",
          "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeInstanceTypes",
          "ec2:DetachNetworkInterface",
          "ec2:ModifyNetworkInterfaceAttribute",
          "ec2:UnassignPrivateIpAddresses"
        ],
        "Resource" : "*"
      },
      {
        "Effect" : "Allow",
        "Action" : [
          "ec2:CreateTags"
        ],
        "Resource" : [
          "arn:aws:ec2:*:*:network-interface/*"
        ]
      },
      {
        "Effect" : "Allow",
        "Action" : [
          "ecr:GetAuthorizationToken",
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer",
          "ecr:GetRepositoryPolicy",
          "ecr:DescribeRepositories",
          "ecr:ListImages",
          "ecr:DescribeImages",
          "ecr:BatchGetImage",
          "ecr:GetLifecyclePolicy",
          "ecr:GetLifecyclePolicyPreview",
          "ecr:ListTagsForResource",
          "ecr:DescribeImageScanFindings"
        ],
        "Resource" : "*"
      },
      {
        "Effect" : "Allow",
        "Action" : [
          "ssm:DescribeAssociation",
          "ssm:GetDeployablePatchSnapshotForInstance",
          "ssm:GetDocument",
          "ssm:DescribeDocument",
          "ssm:GetManifest",
          "ssm:GetParameter",
          "ssm:GetParameters",
          "ssm:ListAssociations",
          "ssm:ListInstanceAssociations",
          "ssm:PutInventory",
          "ssm:PutComplianceItems",
          "ssm:PutConfigurePackageResult",
          "ssm:UpdateAssociationStatus",
          "ssm:UpdateInstanceAssociationStatus",
          "ssm:UpdateInstanceInformation"
        ],
        "Resource" : "*"
      },
      {
        "Effect" : "Allow",
        "Action" : [
          "ssmmessages:CreateControlChannel",
          "ssmmessages:CreateDataChannel",
          "ssmmessages:OpenControlChannel",
          "ssmmessages:OpenDataChannel"
        ],
        "Resource" : "*"
      },
      {
        "Effect" : "Allow",
        "Action" : [
          "ec2messages:AcknowledgeMessage",
          "ec2messages:DeleteMessage",
          "ec2messages:FailMessage",
          "ec2messages:GetEndpoint",
          "ec2messages:GetMessages",
          "ec2messages:SendReply"
        ],
        "Resource" : "*"
      }
    ]
  })
}

##IAM Instance Profile Role

resource "aws_iam_role" "karpenter_profile_instance_role" {
  name = "karpenter-profile-instance"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Sid    = ""
        Principal = {
          "Service" : "ec2.amazonaws.com"
        },
      }
    ]
  })
}

##IAM Policy attachment

resource "aws_iam_role_policy_attachment" "instance-profile-attach" {
  role       = aws_iam_role.karpenter_profile_instance_role.name
  policy_arn = aws_iam_policy.instance_profile_policy.arn
}


#Iam Role for Karpenter Controller

resource "aws_iam_role" "karpenter_controller_role" {
  name = "karpenter-controller-role"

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
            "${replace(var.oidc_issuer_url, "https://", "")}:sub" = "system:serviceaccount:karpenter:karpenter",
            "${replace(var.oidc_issuer_url, "https://", "")}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]

  })
}

# Controller permissions follow the official Karpenter v1.9 policy:
# https://karpenter.sh/v1.9/reference/cloudformation/
# Split into two policies because the whole thing is close to the 6,144 character IAM limit.
locals {
  ec2_arn          = "arn:aws:ec2:${var.aws_region}"
  cluster_tag      = "kubernetes.io/cluster/${var.cluster_name}"
  instance_profile = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:instance-profile/*"
}

##EC2: launch, tag and terminate nodes. Writes are limited to resources Karpenter created for this cluster
resource "aws_iam_policy" "iam_karpenter_policy" {
  name = "iampolicy-karpenter"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowScopedEC2InstanceAccessActions"
        Effect = "Allow"
        Action = ["ec2:RunInstances", "ec2:CreateFleet"]
        Resource = [
          "${local.ec2_arn}::image/*",
          "${local.ec2_arn}::snapshot/*",
          "${local.ec2_arn}:*:security-group/*",
          "${local.ec2_arn}:*:subnet/*",
          "${local.ec2_arn}:*:capacity-reservation/*"
        ]
      },
      {
        Sid      = "AllowScopedEC2LaunchTemplateAccessActions"
        Effect   = "Allow"
        Action   = ["ec2:RunInstances", "ec2:CreateFleet"]
        Resource = "${local.ec2_arn}:*:launch-template/*"
        Condition = {
          StringEquals = { "aws:ResourceTag/${local.cluster_tag}" = "owned" }
          StringLike   = { "aws:ResourceTag/karpenter.sh/nodepool" = "*" }
        }
      },
      {
        Sid    = "AllowScopedEC2InstanceActionsWithTags"
        Effect = "Allow"
        Action = ["ec2:RunInstances", "ec2:CreateFleet", "ec2:CreateLaunchTemplate"]
        Resource = [
          "${local.ec2_arn}:*:fleet/*",
          "${local.ec2_arn}:*:instance/*",
          "${local.ec2_arn}:*:volume/*",
          "${local.ec2_arn}:*:network-interface/*",
          "${local.ec2_arn}:*:launch-template/*",
          "${local.ec2_arn}:*:spot-instances-request/*",
          "${local.ec2_arn}:*:capacity-reservation/*"
        ]
        Condition = {
          StringEquals = {
            "aws:RequestTag/${local.cluster_tag}" = "owned"
            "aws:RequestTag/eks:eks-cluster-name" = var.cluster_name
          }
          StringLike = { "aws:RequestTag/karpenter.sh/nodepool" = "*" }
        }
      },
      {
        Sid    = "AllowScopedResourceCreationTagging"
        Effect = "Allow"
        Action = "ec2:CreateTags"
        Resource = [
          "${local.ec2_arn}:*:fleet/*",
          "${local.ec2_arn}:*:instance/*",
          "${local.ec2_arn}:*:volume/*",
          "${local.ec2_arn}:*:network-interface/*",
          "${local.ec2_arn}:*:launch-template/*",
          "${local.ec2_arn}:*:spot-instances-request/*"
        ]
        Condition = {
          StringEquals = {
            "aws:RequestTag/${local.cluster_tag}" = "owned"
            "aws:RequestTag/eks:eks-cluster-name" = var.cluster_name
            "ec2:CreateAction"                    = ["RunInstances", "CreateFleet", "CreateLaunchTemplate"]
          }
          StringLike = { "aws:RequestTag/karpenter.sh/nodepool" = "*" }
        }
      },
      {
        Sid      = "AllowScopedResourceTagging"
        Effect   = "Allow"
        Action   = "ec2:CreateTags"
        Resource = "${local.ec2_arn}:*:instance/*"
        Condition = {
          StringEquals                = { "aws:ResourceTag/${local.cluster_tag}" = "owned" }
          StringLike                  = { "aws:ResourceTag/karpenter.sh/nodepool" = "*" }
          StringEqualsIfExists        = { "aws:RequestTag/eks:eks-cluster-name" = var.cluster_name }
          "ForAllValues:StringEquals" = { "aws:TagKeys" = ["eks:eks-cluster-name", "karpenter.sh/nodeclaim", "Name"] }
        }
      },
      {
        Sid    = "AllowScopedDeletion"
        Effect = "Allow"
        Action = ["ec2:TerminateInstances", "ec2:DeleteLaunchTemplate"]
        Resource = [
          "${local.ec2_arn}:*:instance/*",
          "${local.ec2_arn}:*:launch-template/*"
        ]
        Condition = {
          StringEquals = { "aws:ResourceTag/${local.cluster_tag}" = "owned" }
          StringLike   = { "aws:ResourceTag/karpenter.sh/nodepool" = "*" }
        }
      }
    ]
  })
}

##Discovery, instance profiles, interruption queue
resource "aws_iam_policy" "iam_karpenter_support_policy" {
  name = "iampolicy-karpenter-support"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowRegionalReadActions"
        Effect = "Allow"
        Action = [
          "ec2:DescribeCapacityReservations",
          "ec2:DescribeImages",
          "ec2:DescribeInstances",
          "ec2:DescribeInstanceTypeOfferings",
          "ec2:DescribeInstanceTypes",
          "ec2:DescribeLaunchTemplates",
          "ec2:DescribeSecurityGroups",
          "ec2:DescribeSpotPriceHistory",
          "ec2:DescribeSubnets"
        ]
        Resource  = "*"
        Condition = { StringEquals = { "aws:RequestedRegion" = var.aws_region } }
      },
      {
        # AWS publishes the EKS AMI IDs here; needed for the al2023@... alias
        Sid      = "AllowSSMReadActions"
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "arn:aws:ssm:${var.aws_region}::parameter/aws/service/*"
      },
      {
        Sid      = "AllowPricingReadActions"
        Effect   = "Allow"
        Action   = "pricing:GetProducts"
        Resource = "*"
      },
      {
        Sid      = "AllowInterruptionQueueActions"
        Effect   = "Allow"
        Action   = ["sqs:DeleteMessage", "sqs:GetQueueUrl", "sqs:ReceiveMessage"]
        Resource = aws_sqs_queue.karpenter_interruption.arn
      },
      {
        Sid       = "AllowPassingInstanceRole"
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = aws_iam_role.karpenter_profile_instance_role.arn
        Condition = { StringEquals = { "iam:PassedToService" = "ec2.amazonaws.com" } }
      },
      {
        Sid      = "AllowScopedInstanceProfileCreationActions"
        Effect   = "Allow"
        Action   = "iam:CreateInstanceProfile"
        Resource = local.instance_profile
        Condition = {
          StringEquals = {
            "aws:RequestTag/${local.cluster_tag}"          = "owned"
            "aws:RequestTag/eks:eks-cluster-name"          = var.cluster_name
            "aws:RequestTag/topology.kubernetes.io/region" = var.aws_region
          }
          StringLike = { "aws:RequestTag/karpenter.k8s.aws/ec2nodeclass" = "*" }
        }
      },
      {
        Sid      = "AllowScopedInstanceProfileTagActions"
        Effect   = "Allow"
        Action   = "iam:TagInstanceProfile"
        Resource = local.instance_profile
        Condition = {
          StringEquals = {
            "aws:ResourceTag/${local.cluster_tag}"          = "owned"
            "aws:ResourceTag/topology.kubernetes.io/region" = var.aws_region
            "aws:RequestTag/${local.cluster_tag}"           = "owned"
            "aws:RequestTag/eks:eks-cluster-name"           = var.cluster_name
            "aws:RequestTag/topology.kubernetes.io/region"  = var.aws_region
          }
          StringLike = {
            "aws:ResourceTag/karpenter.k8s.aws/ec2nodeclass" = "*"
            "aws:RequestTag/karpenter.k8s.aws/ec2nodeclass"  = "*"
          }
        }
      },
      {
        Sid    = "AllowScopedInstanceProfileActions"
        Effect = "Allow"
        Action = [
          "iam:AddRoleToInstanceProfile",
          "iam:RemoveRoleFromInstanceProfile",
          "iam:DeleteInstanceProfile"
        ]
        Resource = local.instance_profile
        Condition = {
          StringEquals = {
            "aws:ResourceTag/${local.cluster_tag}"          = "owned"
            "aws:ResourceTag/topology.kubernetes.io/region" = var.aws_region
          }
          StringLike = { "aws:ResourceTag/karpenter.k8s.aws/ec2nodeclass" = "*" }
        }
      },
      {
        Sid      = "AllowInstanceProfileReadActions"
        Effect   = "Allow"
        Action   = "iam:GetInstanceProfile"
        Resource = local.instance_profile
      },
      {
        Sid      = "AllowUnscopedInstanceProfileListAction"
        Effect   = "Allow"
        Action   = "iam:ListInstanceProfiles"
        Resource = "*"
      },
      {
        Sid      = "AllowAPIServerEndpointDiscovery"
        Effect   = "Allow"
        Action   = "eks:DescribeCluster"
        Resource = "arn:aws:eks:${var.aws_region}:${data.aws_caller_identity.current.account_id}:cluster/${var.cluster_name}"
      }
    ]
  })
}


resource "aws_iam_role_policy_attachment" "iampolicyattach_karpenter" {
  role       = aws_iam_role.karpenter_controller_role.name
  policy_arn = aws_iam_policy.iam_karpenter_policy.arn
}

resource "aws_iam_role_policy_attachment" "iampolicyattach_karpenter_support" {
  role       = aws_iam_role.karpenter_controller_role.name
  policy_arn = aws_iam_policy.iam_karpenter_support_policy.arn
}


##Service Account for the karpenter pod 

resource "kubernetes_service_account_v1" "karpenter_serviceaact" {
  metadata {
    name      = "karpenter"
    namespace = "karpenter"
    annotations = {
      "eks.amazonaws.com/role-arn" = aws_iam_role.karpenter_controller_role.arn
    }
  }
  depends_on = [
    aws_iam_role_policy_attachment.iampolicyattach_karpenter,
    aws_iam_role.karpenter_controller_role,
    kubectl_manifest.karpenter_namespace
  ]
}

resource "kubectl_manifest" "karpenter_namespace" {
  yaml_body  = <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: karpenter
EOF
  depends_on = [var.cluster_id]
}

#Karpenter Helm Chart

resource "helm_release" "karpenter" {
  name       = "karpenter"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter"
  namespace  = "karpenter"
  version    = "1.9.0"

  create_namespace = false

  set = [
    {
      name  = "settings.clusterName"
      value = var.cluster_name
    },

    {
      name  = "settings.clusterEndpoint"
      value = var.cluster_endpoint
    },

    {
      name  = "settings.interruptionQueue"
      value = aws_sqs_queue.karpenter_interruption.name
    },

    {
      name  = "serviceAccount.create"
      value = "false"
    },

    {
      name  = "serviceAccount.name"
      value = "karpenter"
    },

    {
      name  = "controller.resources.requests.cpu"
      value = "250m"
    },

    {
      name  = "controller.resources.requests.memory"
      value = "256Mi"
    },

    {
      name  = "controller.resources.limits.cpu"
      value = "1"
    },

    {
      name  = "controller.resources.limits.memory"
      value = "1Gi"
    },
  ]
  depends_on = [
    var.cluster_id,
    kubectl_manifest.karpenter_namespace,
    kubernetes_service_account_v1.karpenter_serviceaact,
    aws_sqs_queue.karpenter_interruption,
    aws_iam_role_policy_attachment.iampolicyattach_karpenter,
    aws_iam_role_policy_attachment.iampolicyattach_karpenter_support
  ]
}

resource "kubectl_manifest" "karpenter_node_class" {
  yaml_body = <<EOF

apiVersion: karpenter.k8s.aws/v1
kind: EC2NodeClass
metadata:
  name: default
spec:
  amiSelectorTerms:
    - alias: ${var.ami_alias}
  role: "${aws_iam_role.karpenter_profile_instance_role.name}"
  subnetSelectorTerms:
    - tags:
        karpenter.sh/discovery: "${var.cluster_id}"
  securityGroupSelectorTerms:
    - tags:
        karpenter.sh/discovery: "${var.cluster_id}"
  tags:
    karpenter.sh/discovery: "${var.cluster_id}"
EOF

  # On destroy, wait for Karpenter to delete the instance profile it created
  wait = true

  depends_on = [helm_release.karpenter]
}

resource "kubectl_manifest" "karpenter_nodepool" {
  yaml_body = <<EOF
apiVersion: karpenter.sh/v1
kind: NodePool
metadata:
  name: default
spec:
  template:
    metadata:
      labels:
        workload: app # same label as the managed node groups; the databases' node affinity requires it
    spec:
      # Longest a node may take to drain; after this, pod disruption budgets can't hold it up
      terminationGracePeriod: 10m
      nodeClassRef:
        group: karpenter.k8s.aws
        kind: EC2NodeClass
        name: default
      requirements:
        - key: karpenter.sh/capacity-type
          operator: In
          values: ${jsonencode(var.capacity_types)}
        - key: kubernetes.io/arch
          operator: In
          values: ["amd64"]
        - key: karpenter.k8s.aws/instance-category
          operator: In
          values: ["c", "m", "r"]
        - key: karpenter.k8s.aws/instance-generation
          operator: Gt
          values: ["2"]
  limits:
    cpu: ${var.cpu_limit}
    memory: ${var.memory_limit}
  disruption:
    consolidationPolicy: WhenEmptyOrUnderutilized
    consolidateAfter: ${var.consolidate_after}
EOF

  # On destroy, wait for Karpenter to terminate its EC2 instances. Otherwise they keep
  # running after the cluster is gone and block deletion of the security groups and subnets.
  wait = true

  # The nodes need their access entry and IAM permissions until they have shut down
  depends_on = [
    helm_release.karpenter,
    kubectl_manifest.karpenter_node_class,
    aws_eks_access_entry.karpenter_node,
    aws_iam_role_policy_attachment.instance-profile-attach
  ]
}


resource "kubernetes_config_map_v1" "aws_auth" {
  metadata {
    name      = "aws-auth"
    namespace = "kube-system"
  }

  data = {
    mapRoles = yamlencode([

      {
        rolearn  = var.nodegroup_role_arn
        username = "system:node:{{EC2PrivateDNSName}}"
        groups   = ["system:bootstrappers", "system:nodes"]
      },

      {
        rolearn  = aws_iam_role.karpenter_profile_instance_role.arn
        username = "system:node:{{EC2PrivateDNSName}}"
        groups   = ["system:bootstrappers", "system:nodes"]
      }
    ])
  }
}


resource "aws_eks_access_entry" "karpenter_node" {
  cluster_name  = var.cluster_name
  principal_arn = aws_iam_role.karpenter_profile_instance_role.arn
  type          = "EC2_LINUX"
}


