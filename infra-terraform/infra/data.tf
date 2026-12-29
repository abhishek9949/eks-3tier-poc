resource "aws_db_subnet_group" "this" {
  name       = var.project
  subnet_ids = values(aws_subnet.db)[*].id
}

resource "aws_security_group" "db" {
  name        = "${var.project}-db"
  description = "Postgres, reachable from EKS nodes and pods only"
  vpc_id      = aws_vpc.this.id
}

resource "aws_vpc_security_group_ingress_rule" "db_from_cluster" {
  security_group_id            = aws_security_group.db.id
  description                  = "Postgres from the EKS cluster security group"
  referenced_security_group_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_db_instance" "this" {
  identifier     = var.project
  engine         = "postgres"
  engine_version = "17"
  instance_class = var.db_instance_class
  db_name        = "app"

  # RDS generates and rotates the master password in Secrets Manager.
  # It never appears in Terraform code, plans or state.
  username                            = "dbadmin"
  manage_master_user_password         = true
  iam_database_authentication_enabled = true

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  multi_az               = false # a standby doubles the cost

  backup_retention_period    = 1
  auto_minor_version_upgrade = true
  copy_tags_to_snapshot      = true
  apply_immediately          = true
  deletion_protection        = var.db_deletion_protection
  skip_final_snapshot        = !var.db_deletion_protection
  final_snapshot_identifier  = var.db_deletion_protection ? "${var.project}-final" : null
}

# An empty container. The migration job generates the demo password and stores it here,
# so Terraform never knows it.
resource "aws_secretsmanager_secret" "demo_user" {
  name                    = "${var.project}/demo-user"
  description             = "Login for the demo web user"
  recovery_window_in_days = 0
}

resource "aws_ecr_repository" "app" {
  for_each             = toset(["frontend", "backend"])
  name                 = "${var.project}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true # lets the destroy workflow finish
  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = aws_ecr_repository.app
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}
