variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "app_name" {
  description = "Application name prefix for all resources"
  type        = string
  default     = "anu-app"
}

variable "github_actions_role_name" {
  description = "Name of the GitHub Actions IAM role (without ARN prefix)"
  type        = string
  # Replace with your actual role name
  default = "<YOUR_OIDC_ROLE_NAME>"
}
