variable "account_id" {
  type = string
}

variable "region" {
  description = "Region where IAM Identity Center is enabled."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  type    = string
  default = "eks3tier"
}

variable "users" {
  description = "Team members, keyed by sign-in name. role is devops, developer or qa."
  type = map(object({
    given_name  = string
    family_name = string
    email       = string
    role        = string
  }))
  validation {
    condition     = alltrue([for u in values(var.users) : contains(["devops", "developer", "qa"], u.role)])
    error_message = "role must be devops, developer or qa."
  }
}
