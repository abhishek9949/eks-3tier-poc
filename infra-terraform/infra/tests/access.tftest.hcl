# Runs offline against a mocked provider: who gets which access, and the NAT trade-off.
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_availability_zones" {
    defaults = {
      names    = ["us-east-1a", "us-east-1b", "us-east-1c"]
      zone_ids = ["use1-az3", "use1-az1", "use1-az2"]
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_iam_roles" {
    defaults = { arns = [] }
  }
}

override_data {
  target = data.aws_iam_roles.sso["developer"]
  values = { arns = ["arn:aws:iam::111122223333:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_eks3tier-Developer_0a1b2c"] }
}

override_data {
  target = data.aws_iam_roles.sso["devops"]
  values = { arns = ["arn:aws:iam::111122223333:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_eks3tier-DevOps_0a1b2c"] }
}

variables {
  extra_principal_arns = { qa = ["arn:aws:iam::111122223333:role/qa"] }
}

run "team_is_read_only" {
  command = plan

  assert {
    condition = { for k, v in aws_eks_access_policy_association.human : k => basename(v.policy_arn) } == {
      "devops/AWSReservedSSO_eks3tier-DevOps_0a1b2c"       = "AmazonEKSAdminViewPolicy"
      "developer/AWSReservedSSO_eks3tier-Developer_0a1b2c" = "AmazonEKSViewPolicy"
      "qa/qa"                                              = "AmazonEKSViewPolicy"
    }
    error_message = "Every human must have a view-only policy."
  }
  assert {
    condition     = aws_eks_access_policy_association.human["developer/AWSReservedSSO_eks3tier-Developer_0a1b2c"].access_scope[0].namespaces == toset(["three-tier", "argocd"])
    error_message = "Developers must be limited to the app and argocd namespaces."
  }
  assert {
    condition     = aws_eks_access_policy_association.human["qa/qa"].access_scope[0].namespaces == toset(["three-tier"])
    error_message = "QA must be limited to the app namespace."
  }
  assert {
    condition     = !aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions
    error_message = "The cluster creator must not get implicit admin."
  }
}

run "breakglass_only_affects_devops" {
  command = plan
  variables {
    devops_breakglass_admin = true
  }
  assert {
    condition     = [for k, v in aws_eks_access_policy_association.human : k if endswith(v.policy_arn, "/AmazonEKSClusterAdminPolicy")] == ["devops/AWSReservedSSO_eks3tier-DevOps_0a1b2c"]
    error_message = "Only DevOps may get break-glass admin."
  }
}

run "network" {
  command = plan
  assert {
    condition     = length(aws_nat_gateway.this) == 0 && toset(keys(aws_subnet.public)) == toset(["us-east-1b", "us-east-1c"])
    error_message = "The default is no NAT gateway, and must skip the AZ that cannot host EKS."
  }
}

run "nat_moves_nodes_private" {
  command = plan
  variables {
    enable_nat_gateway = true
  }
  assert {
    condition     = length(aws_nat_gateway.this) == 1 && length(aws_subnet.private) == 2 && alltrue([for s in aws_subnet.public : !s.map_public_ip_on_launch])
    error_message = "With NAT, nodes must be private and public IPs off."
  }
}
