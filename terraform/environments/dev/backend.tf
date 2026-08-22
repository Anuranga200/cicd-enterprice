# terraform/environments/dev/backend.tf
#
# Remote state backend for the DEV environment.
# Replace <YOUR_TF_STATE_BUCKET> with your actual S3 bucket name.

terraform {
  backend "s3" {
    bucket       = "<YOUR_TF_STATE_BUCKET>"
    key          = "environments/dev/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true  # S3-native state locking — requires Terraform >= 1.10
  }
}
