locals {
  managed_role_arn = "arn:aws:iam::${var.account_id}:role/${var.project}/*"
  state_objects = [
    "${aws_s3_bucket.state.arn}/infra/*",
    "${aws_s3_bucket.state.arn}/platform/*",
  ]
}

# ---------- Shared: what `terraform plan` needs to refresh. Never reads secret values.
data "aws_iam_policy_document" "read" {
  statement {
    sid = "DescribeOnly"
    actions = [
      "autoscaling:Describe*",
      "ec2:Describe*",
      "ec2:GetLaunchTemplateData",
      "ecr:Describe*",
      "ecr:GetLifecyclePolicy",
      "ecr:GetRepositoryPolicy",
      "ecr:ListTagsForResource",
      "eks:Describe*",
      "eks:List*",
      "elasticloadbalancing:Describe*",
      "iam:Get*",
      "iam:List*",
      "kms:DescribeKey",
      "kms:ListAliases",
      "logs:Describe*",
      "logs:ListTagsForResource",
      "rds:Describe*",
      "rds:ListTagsForResource",
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetResourcePolicy",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "ListState"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = local.state_objects
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "read"
  role   = aws_iam_role.github["plan"].id
  policy = data.aws_iam_policy_document.read.json
}

resource "aws_iam_role_policy" "apply_read" {
  name   = "read"
  role   = aws_iam_role.github["apply"].id
  policy = data.aws_iam_policy_document.read.json
}

# ---------- apply / destroy
data "aws_iam_policy_document" "apply" {
  statement {
    sid       = "WriteState"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = local.state_objects
  }

  statement {
    sid = "Network"
    actions = [
      "ec2:AllocateAddress",
      "ec2:AssociateRouteTable",
      "ec2:AttachInternetGateway",
      "ec2:AuthorizeSecurityGroup*",
      "ec2:CreateInternetGateway",
      "ec2:CreateLaunchTemplate*",
      "ec2:CreateNatGateway",
      "ec2:CreateRoute",
      "ec2:CreateRouteTable",
      "ec2:CreateSecurityGroup",
      "ec2:CreateSubnet",
      "ec2:CreateTags",
      "ec2:CreateVpc",
      "ec2:DeleteInternetGateway",
      "ec2:DeleteLaunchTemplate*",
      "ec2:DeleteNatGateway",
      "ec2:DeleteNetworkInterface",
      "ec2:DeleteRoute",
      "ec2:DeleteRouteTable",
      "ec2:DeleteSecurityGroup",
      "ec2:DeleteSubnet",
      "ec2:DeleteTags",
      "ec2:DeleteVpc",
      "ec2:DetachInternetGateway",
      "ec2:DetachNetworkInterface",
      "ec2:DisassociateAddress",
      "ec2:DisassociateRouteTable",
      "ec2:ModifyLaunchTemplate",
      "ec2:ModifySecurityGroupRules",
      "ec2:ModifySubnetAttribute",
      "ec2:ModifyVpcAttribute",
      "ec2:ReleaseAddress",
      "ec2:ReplaceRoute",
      "ec2:ReplaceRouteTableAssociation",
      "ec2:RevokeSecurityGroup*",
      "ec2:RunInstances", # EKS checks this when a node group uses a launch template
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
  }

  statement {
    sid       = "Eks"
    actions   = ["eks:*"]
    resources = ["arn:aws:eks:${var.region}:${var.account_id}:*/${var.project}*"]
  }

  statement {
    sid     = "Rds"
    actions = ["rds:AddTagsToResource", "rds:CreateDB*", "rds:DeleteDB*", "rds:ModifyDB*", "rds:RebootDBInstance", "rds:RemoveTagsFromResource"]
    resources = [
      for t in ["db", "subgrp", "snapshot"] : "arn:aws:rds:${var.region}:${var.account_id}:${t}:${var.project}*"
    ]
  }

  # CreateDBInstance also authorizes against the default parameter/option groups.
  statement {
    sid     = "RdsDefaults"
    actions = ["rds:CreateDBInstance", "rds:ModifyDBInstance"]
    resources = [
      "arn:aws:rds:${var.region}:${var.account_id}:pg:default.*",
      "arn:aws:rds:${var.region}:${var.account_id}:og:default:*",
    ]
  }

  # Needed by RDS "manage master user password". No GetSecretValue here.
  statement {
    sid       = "RdsManagedSecret"
    actions   = ["secretsmanager:CreateSecret", "secretsmanager:TagResource"]
    resources = ["arn:aws:secretsmanager:${var.region}:${var.account_id}:secret:rds!*"]
  }

  statement {
    sid = "AppSecretContainer"
    actions = [
      "secretsmanager:CreateSecret", "secretsmanager:DeleteSecret", "secretsmanager:TagResource",
      "secretsmanager:UntagResource", "secretsmanager:UpdateSecret",
    ]
    resources = ["arn:aws:secretsmanager:${var.region}:${var.account_id}:secret:${var.project}/*"]
  }

  statement {
    sid = "Ecr"
    actions = [
      "ecr:BatchDeleteImage", "ecr:CreateRepository", "ecr:DeleteLifecyclePolicy", "ecr:DeleteRepository", "ecr:ListImages",
      "ecr:PutImageScanningConfiguration", "ecr:PutImageTagMutability", "ecr:PutLifecyclePolicy", "ecr:TagResource", "ecr:UntagResource",
    ]
    resources = ["arn:aws:ecr:${var.region}:${var.account_id}:repository/${var.project}/*"]
  }

  statement {
    sid     = "ControlPlaneLogs"
    actions = ["logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy", "logs:TagResource", "logs:UntagResource"]
    resources = [
      "arn:aws:logs:${var.region}:${var.account_id}:log-group:/aws/eks/${var.project}/*",
    ]
  }

  # Roles may only be created or given permissions while the boundary is attached,
  # so this role cannot mint itself an administrator.
  statement {
    sid       = "IamWriteOnlyWithBoundary"
    actions   = ["iam:AttachRolePolicy", "iam:CreateRole", "iam:PutRolePolicy", "iam:PutRolePermissionsBoundary"]
    resources = [local.managed_role_arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary.arn]
    }
  }
  statement {
    sid = "IamMaintain"
    actions = [
      "iam:DeleteRole", "iam:DeleteRolePolicy", "iam:DetachRolePolicy", "iam:TagRole",
      "iam:UntagRole", "iam:UpdateAssumeRolePolicy", "iam:UpdateRole",
    ]
    resources = [local.managed_role_arn]
  }
  statement {
    sid       = "PassRoleToEksOnly"
    actions   = ["iam:PassRole"]
    resources = [local.managed_role_arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["eks.amazonaws.com", "ec2.amazonaws.com", "pods.eks.amazonaws.com"]
    }
  }
  statement {
    sid       = "ServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::*:role/aws-service-role/*"]
    condition {
      test     = "StringEquals"
      variable = "iam:AWSServiceName"
      values = [
        "eks.amazonaws.com", "eks-nodegroup.amazonaws.com", "autoscaling.amazonaws.com",
        "spot.amazonaws.com", "rds.amazonaws.com", "elasticloadbalancing.amazonaws.com",
      ]
    }
  }
}

# A managed policy, because inline policies share a 10,240-character role limit.
resource "aws_iam_policy" "apply" {
  name   = "${var.project}-gha-apply"
  path   = "/bootstrap/"
  policy = data.aws_iam_policy_document.apply.json
}

resource "aws_iam_role_policy_attachment" "apply" {
  role       = aws_iam_role.github["apply"].name
  policy_arn = aws_iam_policy.apply.arn
}

# ---------- image push
data "aws_iam_policy_document" "ecr_push" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload", "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = ["arn:aws:ecr:${var.region}:${var.account_id}:repository/${var.project}/*"]
  }
}

resource "aws_iam_role_policy" "ecr_push" {
  name   = "ecr-push"
  role   = aws_iam_role.github["ecr-push"].id
  policy = data.aws_iam_policy_document.ecr_push.json
}

# ---------- Git deploy keys. scripts/setup-github.sh creates them in Secrets Manager, outside the
# prefix the apply role manages. Each role can read only the key its own gated job needs.
locals {
  deploy_key_readers = {
    promote = "gitops-write-key"
    apply   = "argocd-read-key"
  }
}

data "aws_iam_policy_document" "deploy_key" {
  for_each = local.deploy_key_readers
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:${var.region}:${var.account_id}:secret:${var.project}-github/${each.value}-*"]
  }
}

resource "aws_iam_role_policy" "deploy_key" {
  for_each = local.deploy_key_readers
  name     = "deploy-key"
  role     = aws_iam_role.github[each.key].id
  policy   = data.aws_iam_policy_document.deploy_key[each.key].json
}

# ---------- Permissions boundary: the ceiling for every role the infra stack creates.
data "aws_iam_policy_document" "boundary" {
  statement {
    sid = "WorkloadCeiling"
    actions = [
      "acm:DescribeCertificate", "acm:ListCertificates",
      "autoscaling:Describe*", "autoscaling:UpdateAutoScalingGroup",
      "cognito-idp:DescribeUserPoolClient",
      "ec2:*",
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:BatchImportUpstreamImage", "ecr:Describe*",
      "ecr:Get*", "ecr:List*",
      "eks:Describe*", "eks:List*", "eks-auth:AssumeRoleForPodIdentity",
      "elasticloadbalancing:*",
      "kms:DescribeKey",
      "shield:*Protection", "shield:GetSubscriptionState",
      "waf-regional:*WebACL*", "wafv2:*WebACL*",
    ]
    resources = ["*"]
  }
  statement {
    sid     = "OwnSecrets"
    actions = ["secretsmanager:DescribeSecret", "secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue"]
    resources = [
      "arn:aws:secretsmanager:${var.region}:${var.account_id}:secret:${var.project}/*",
      "arn:aws:secretsmanager:${var.region}:${var.account_id}:secret:rds!*",
    ]
  }
  statement {
    sid       = "OwnDatabaseUser"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.region}:${var.account_id}:dbuser:*/app_user"]
  }
  statement {
    sid       = "LoadBalancerOnlyIam"
    actions   = ["iam:GetServerCertificate", "iam:ListServerCertificates", "iam:CreateServiceLinkedRole"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name   = "${var.project}-boundary"
  path   = "/bootstrap/"
  policy = data.aws_iam_policy_document.boundary.json
}
