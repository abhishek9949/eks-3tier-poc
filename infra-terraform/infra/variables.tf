variable "region" {
  type    = string
  default = "us-east-1"
}

variable "project" {
  description = "Must match the bootstrap stack: IAM policies are scoped to this prefix."
  type        = string
  default     = "eks3tier"
}

variable "vpc_cidr" {
  type    = string
  default = "10.40.0.0/16"
}

variable "enable_nat_gateway" {
  description = <<-EOT
    false (default): nodes sit in public subnets with public IPs, and no security group rule
    allows inbound internet traffic. Saves about $33/month plus data processing.
    true: nodes move to private subnets behind one NAT gateway. Use this for production.
  EOT
  type        = bool
  default     = false
}

variable "kubernetes_version" {
  description = "Keep this in STANDARD support. Extended support costs $0.60/hour instead of $0.10."
  type        = string
  default     = "1.36"
}

variable "api_public_access_cidrs" {
  description = <<-EOT
    Networks that may reach the EKS API endpoint. Every request still needs IAM authentication.
    GitHub-hosted runners have no fixed IPs, so restricting this requires a self-hosted runner.
  EOT
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "node_instance_types" {
  description = "Several types of the same size give Spot more pools to draw from."
  type        = list(string)
  default     = ["t3.medium", "t3a.medium"]
}

variable "node_capacity_type" {
  type    = string
  default = "SPOT"
  validation {
    condition     = contains(["SPOT", "ON_DEMAND"], var.node_capacity_type)
    error_message = "Use SPOT or ON_DEMAND."
  }
}

variable "node_count" {
  type    = number
  default = 2
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_deletion_protection" {
  description = "false so the destroy workflow works. Set true for real data; it also turns on a final snapshot."
  type        = bool
  default     = false
}

variable "app_namespace" {
  type    = string
  default = "three-tier"
}

variable "devops_breakglass_admin" {
  description = "Temporarily gives the human DevOps role cluster-admin. Turn on through a reviewed PR, then off."
  type        = bool
  default     = false
}

variable "extra_principal_arns" {
  description = "IAM role ARNs per team role, for accounts that do not use IAM Identity Center."
  type = object({
    devops    = optional(set(string), [])
    developer = optional(set(string), [])
    qa        = optional(set(string), [])
  })
  default = {}
}
