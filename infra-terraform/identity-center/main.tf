data "aws_ssoadmin_instances" "this" {}

locals {
  instance_arn = one(data.aws_ssoadmin_instances.this.arns)
  store_id     = one(data.aws_ssoadmin_instances.this.identity_store_ids)
  roles = {
    devops    = "DevOps"
    developer = "Developer"
    qa        = "QA"
  }
}

resource "aws_identitystore_user" "this" {
  for_each          = var.users
  identity_store_id = local.store_id
  user_name         = each.key
  display_name      = "${each.value.given_name} ${each.value.family_name}"
  name {
    given_name  = each.value.given_name
    family_name = each.value.family_name
  }
  emails {
    value   = each.value.email
    primary = true
  }
}

resource "aws_identitystore_group" "this" {
  for_each          = local.roles
  identity_store_id = local.store_id
  display_name      = "${var.project}-${each.key}"
}

resource "aws_identitystore_group_membership" "this" {
  for_each          = var.users
  identity_store_id = local.store_id
  group_id          = aws_identitystore_group.this[each.value.role].group_id
  member_id         = aws_identitystore_user.this[each.key].user_id
}

# The infra stack finds the resulting AWSReservedSSO_* roles by these names.
resource "aws_ssoadmin_permission_set" "this" {
  for_each         = local.roles
  instance_arn     = local.instance_arn
  name             = "${var.project}-${each.value}"
  session_duration = "PT4H"
}

# AWS-side rights only allow finding the cluster. What each person can do inside it
# is decided by EKS access entries.
data "aws_iam_policy_document" "this" {
  for_each = local.roles
  statement {
    actions   = ["eks:DescribeCluster"]
    resources = ["arn:aws:eks:*:${var.account_id}:cluster/${var.project}*"]
  }
  statement {
    actions   = ["eks:ListClusters"]
    resources = ["*"]
  }
  statement {
    sid       = "DemoLoginOnly"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:*:${var.account_id}:secret:${var.project}/demo-user-*"]
  }
  dynamic "statement" {
    for_each = each.key == "qa" ? [] : [1]
    content {
      actions   = ["ecr:DescribeImages", "ecr:DescribeImageScanFindings", "ecr:DescribeRepositories", "ecr:ListImages"]
      resources = ["arn:aws:ecr:*:${var.account_id}:repository/${var.project}/*"]
    }
  }
}

resource "aws_ssoadmin_permission_set_inline_policy" "this" {
  for_each           = local.roles
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  inline_policy      = data.aws_iam_policy_document.this[each.key].json
}

# DevOps can look around the account. Changes go through the gated workflows.
resource "aws_ssoadmin_managed_policy_attachment" "devops_view" {
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this["devops"].arn
  managed_policy_arn = "arn:aws:iam::aws:policy/job-function/ViewOnlyAccess"
}

resource "aws_ssoadmin_account_assignment" "this" {
  for_each           = local.roles
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  principal_type     = "GROUP"
  principal_id       = aws_identitystore_group.this[each.key].group_id
  target_type        = "AWS_ACCOUNT"
  target_id          = var.account_id
}
