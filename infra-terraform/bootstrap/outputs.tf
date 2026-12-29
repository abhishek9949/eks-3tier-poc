output "github_variables" {
  description = "Set these as GitHub Actions repository VARIABLES. None of them is a secret."
  value = {
    AWS_ACCOUNT_ID    = var.account_id
    AWS_REGION        = var.region
    TF_STATE_BUCKET   = aws_s3_bucket.state.bucket
    AWS_ROLE_PLAN     = aws_iam_role.github["plan"].arn
    AWS_ROLE_APPLY    = aws_iam_role.github["apply"].arn
    AWS_ROLE_PROMOTE  = aws_iam_role.github["promote"].arn
    AWS_ROLE_ECR_PUSH = aws_iam_role.github["ecr-push"].arn
  }
}
