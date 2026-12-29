# Who can do what inside the cluster. This file is the whole answer: there is no
# aws-auth ConfigMap, and the cluster creator gets no implicit admin.
#
#   principal                     policy             scope
#   GitHub apply role (gated)     ClusterAdmin       cluster
#   DevOps engineer (1)           AdminView          cluster          (+ port-forward, platform chart)
#   Developers (2)                View               app + argocd ns  (+ read Argo CD apps, platform chart)
#   QA (1)                        View               app ns
#
# View covers workloads, events and pod logs. It excludes Secrets and all writes.

data "aws_iam_roles" "sso" {
  for_each    = { devops = "DevOps", developer = "Developer", qa = "QA" }
  name_regex  = "^AWSReservedSSO_${var.project}-${each.value}_[0-9a-f]+$"
  path_prefix = "/aws-reserved/sso.amazonaws.com/"
}

locals {
  access_policy = "arn:aws:eks::aws:cluster-access-policy"

  team = {
    devops = {
      policy     = var.devops_breakglass_admin ? "AmazonEKSClusterAdminPolicy" : "AmazonEKSAdminViewPolicy"
      namespaces = [] # empty = whole cluster
      groups     = ["poc:devops"]
    }
    developer = {
      policy     = "AmazonEKSViewPolicy"
      namespaces = [var.app_namespace, "argocd"]
      groups     = ["poc:developers"]
    }
    qa = {
      policy     = "AmazonEKSViewPolicy"
      namespaces = [var.app_namespace]
      groups     = ["poc:qa"]
    }
  }

  # One entry per human IAM role, keyed "<team role>/<IAM role name>".
  human_entries = merge([
    for role, cfg in local.team : {
      for arn in setunion(data.aws_iam_roles.sso[role].arns, var.extra_principal_arns[role]) :
      "${role}/${element(split("/", arn), length(split("/", arn)) - 1)}" => merge(cfg, { arn = arn })
    }
  ]...)
}

resource "aws_eks_access_entry" "human" {
  for_each          = local.human_entries
  cluster_name      = aws_eks_cluster.this.name
  principal_arn     = each.value.arn
  kubernetes_groups = each.value.groups
}

resource "aws_eks_access_policy_association" "human" {
  for_each      = local.human_entries
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.human[each.key].principal_arn
  policy_arn    = "${local.access_policy}/${each.value.policy}"
  access_scope {
    type       = length(each.value.namespaces) == 0 ? "cluster" : "namespace"
    namespaces = length(each.value.namespaces) == 0 ? null : each.value.namespaces
  }
}

resource "aws_eks_access_entry" "ci_apply" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = "arn:aws:iam::${local.account_id}:role/bootstrap/${var.project}-gha-apply"
}

resource "aws_eks_access_policy_association" "ci_apply" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.ci_apply.principal_arn
  policy_arn    = "${local.access_policy}/AmazonEKSClusterAdminPolicy"
  access_scope {
    type = "cluster"
  }
}
