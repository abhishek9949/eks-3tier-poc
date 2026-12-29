output "cluster_name" {
  value = aws_eks_cluster.this.name
}

output "cluster_endpoint" {
  value = aws_eks_cluster.this.endpoint
}

output "cluster_ca" {
  value = aws_eks_cluster.this.certificate_authority[0].data
}

output "vpc_id" {
  value = aws_vpc.this.id
}

output "vpc_cidr" {
  value = var.vpc_cidr
}

output "app_namespace" {
  value = var.app_namespace
}

output "ecr_registry" {
  value = "${local.account_id}.dkr.ecr.${var.region}.amazonaws.com/${var.project}"
}

output "db_host" {
  value = aws_db_instance.this.address
}

output "db_master_secret_arn" {
  description = "An ARN, not a secret value."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}

output "demo_user_secret_arn" {
  value = aws_secretsmanager_secret.demo_user.arn
}

output "access_entries" {
  description = "Human IAM roles that were found and mapped. An empty map means Identity Center is not set up yet."
  value       = { for k, v in local.human_entries : k => v.policy }
}
