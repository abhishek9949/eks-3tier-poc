locals {
  account_id   = data.aws_caller_identity.this.account_id
  role_path    = "/${var.project}/"
  boundary_arn = "arn:aws:iam::${local.account_id}:policy/bootstrap/${var.project}-boundary"
}

data "aws_iam_policy_document" "cluster_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "node_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name                 = "${var.project}-cluster"
  path                 = local.role_path
  assume_role_policy   = data.aws_iam_policy_document.cluster_trust.json
  permissions_boundary = local.boundary_arn
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_iam_role" "node" {
  name                 = "${var.project}-node"
  path                 = local.role_path
  assume_role_policy   = data.aws_iam_policy_document.node_trust.json
  permissions_boundary = local.boundary_arn
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",          # includes the Pod Identity agent permission
    "AmazonEC2ContainerRegistryPullOnly", # pull, never push
    "AmazonEKS_CNI_Policy",
  ])
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/${each.value}"
}

# ---------- Workload roles, bound to service accounts with EKS Pod Identity
locals {
  workloads = {
    backend = {
      namespace       = var.app_namespace
      service_account = "backend"
      policy          = data.aws_iam_policy_document.backend.json
    }
    migrate = {
      namespace       = var.app_namespace
      service_account = "migrate"
      policy          = data.aws_iam_policy_document.migrate.json
    }
    smoke = {
      namespace       = var.app_namespace
      service_account = "smoke"
      policy          = data.aws_iam_policy_document.smoke.json
    }
    alb-controller = {
      namespace       = "kube-system"
      service_account = "aws-load-balancer-controller"
      policy          = file("${path.module}/policies/alb-controller-v3.8.0.json")
    }
  }
}

# The running API can log in to Postgres as app_user, and nothing else.
data "aws_iam_policy_document" "backend" {
  statement {
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.region}:${local.account_id}:dbuser:${aws_db_instance.this.resource_id}/app_user"]
  }
}

# Only the short-lived migration job can read the master password.
data "aws_iam_policy_document" "migrate" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_db_instance.this.master_user_secret[0].secret_arn]
  }
  statement {
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue"]
    resources = [aws_secretsmanager_secret.demo_user.arn]
  }
}

# The post-release smoke test signs in as the demo user, like a person would.
data "aws_iam_policy_document" "smoke" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.demo_user.arn]
  }
}

data "aws_iam_policy_document" "pod_identity_trust" {
  for_each = local.workloads
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-namespace"
      values   = [each.value.namespace]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-service-account"
      values   = [each.value.service_account]
    }
  }
}

resource "aws_iam_role" "workload" {
  for_each             = local.workloads
  name                 = "${var.project}-${each.key}"
  path                 = local.role_path
  assume_role_policy   = data.aws_iam_policy_document.pod_identity_trust[each.key].json
  permissions_boundary = local.boundary_arn
}

resource "aws_iam_role_policy" "workload" {
  for_each = local.workloads
  name     = each.key
  role     = aws_iam_role.workload[each.key].id
  policy   = each.value.policy
}

resource "aws_eks_pod_identity_association" "workload" {
  for_each        = local.workloads
  cluster_name    = aws_eks_cluster.this.name
  namespace       = each.value.namespace
  service_account = each.value.service_account
  role_arn        = aws_iam_role.workload[each.key].arn
}
