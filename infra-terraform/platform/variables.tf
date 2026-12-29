variable "region" {
  type    = string
  default = "us-east-1"
}

variable "state_bucket" {
  type = string
}

variable "gitops_repo_url" {
  description = "https:// URL for a public repo, or git@github.com:OWNER/REPO.git for a private one."
  type        = string
}

variable "gitops_branch" {
  type    = string
  default = "env/prod"
}

variable "ingress" {
  description = <<-EOT
    Off by default: an ALB costs about $16/month plus public IPs. Use port-forward until you need it.
    With certificate_arn: HTTPS, and HTTP redirects to it.
    Without: plain HTTP, which the chart only allows for specific inbound_cidrs.
  EOT
  type = object({
    enabled         = optional(bool, false)
    host            = optional(string, "")
    certificate_arn = optional(string, "")
    inbound_cidrs   = optional(list(string), [])
  })
  default = {}
}
