variable "account_id" {
  description = "AWS account to deploy into. A guard against applying to the wrong account."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be 12 digits."
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "project" {
  description = "Name prefix. IAM policies are scoped to it, so keep it identical in every stack."
  type        = string
  default     = "eks3tier"
}

variable "github_subject_prefix" {
  description = <<-EOT
    The repo part of the GitHub OIDC `sub` claim, without a trailing colon.
    Repos created (or renamed/transferred) after 2026-07-15: repo:OWNER@OWNER_ID/REPO@REPO_ID
    Older repos that have not opted in:                      repo:OWNER/REPO
    scripts/github-subject.sh prints the right value.
  EOT
  type        = string
  validation {
    condition     = can(regex("^repo:[^/*:]+/[^/*:]+$", var.github_subject_prefix))
    error_message = "Expected repo:OWNER/REPO or repo:OWNER@ID/REPO@ID, with no wildcards."
  }
}

variable "budget_email" {
  description = "Address for budget alerts. Empty disables the budget."
  type        = string
  default     = ""
}

variable "monthly_budget_usd" {
  type    = number
  default = 25
}
