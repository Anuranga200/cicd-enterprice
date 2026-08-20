# terraform/versions.tf
#
# Global Terraform and provider version constraints.
# Pinned to exact ranges to prevent surprise upgrades.
#
# Terraform >= 1.10 is REQUIRED for S3-native state locking (use_lockfile = true).
# This feature eliminates the need for a DynamoDB table for state locking.

terraform {
  required_version = "~> 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
