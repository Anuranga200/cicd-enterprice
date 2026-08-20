# terraform/shared/ecr/backend.tf
#
# Terraform S3 backend for the SHARED ECR state.
# ECR repositories are shared across all environments — the same repo
# stores dev, QA, and prod images, differentiated by image tags.
# Managing ECR in a separate shared state prevents accidental deletion
# when tearing down dev/qa environments.

terraform {
  backend "s3" {
    bucket       = "<YOUR_TF_STATE_BUCKET>"   # Replace with your actual bucket name
    key          = "shared/ecr/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true  # S3-native locking — requires Terraform >= 1.10
  }
}
