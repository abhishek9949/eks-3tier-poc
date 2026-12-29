# state_bucket and gitops_repo_url are supplied by the workflow.
region = "us-east-1"

ingress = {
  enabled = false
  # To publish the app, set enabled = true plus ONE of these:
  # host = "app.example.com", certificate_arn = "arn:aws:acm:...", inbound_cidrs = ["0.0.0.0/0"]   # HTTPS
  # inbound_cidrs = ["203.0.113.10/32"]                                                            # HTTP, office IP only
}
