resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  # Which workflow context may assume which role. Exact matches only.
  # The environment subjects are what tie a role to an approval gate: GitHub only
  # issues that subject to a job that has passed the environment's rules.
  github_roles = {
    plan = [
      "${var.github_subject_prefix}:pull_request",
      "${var.github_subject_prefix}:ref:refs/heads/main",
    ]
    ecr-push = ["${var.github_subject_prefix}:ref:refs/heads/main"]
    promote  = ["${var.github_subject_prefix}:environment:app-production"]
    apply = [
      "${var.github_subject_prefix}:environment:infra-production",
      "${var.github_subject_prefix}:environment:infra-destroy",
    ]
  }
}

data "aws_iam_policy_document" "github_trust" {
  for_each = local.github_roles
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value
    }
  }
}

resource "aws_iam_role" "github" {
  for_each             = local.github_roles
  name                 = "${var.project}-gha-${each.key}"
  path                 = "/bootstrap/" # outside the path the apply role may manage
  assume_role_policy   = data.aws_iam_policy_document.github_trust[each.key].json
  max_session_duration = 3600
}
