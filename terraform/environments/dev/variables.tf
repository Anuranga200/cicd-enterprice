variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "app_name" {
  description = "Application name prefix used across all resource names"
  type        = string
  default     = "anu-app"
}
