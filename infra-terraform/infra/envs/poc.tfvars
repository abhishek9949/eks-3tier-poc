# Cheapest settings that still show the real patterns. No secrets belong here.
region              = "us-east-1"
enable_nat_gateway  = false
kubernetes_version  = "1.36"
node_instance_types = ["t3.medium", "t3a.medium"]
node_capacity_type  = "SPOT"
node_count          = 2
db_instance_class   = "db.t4g.micro"
