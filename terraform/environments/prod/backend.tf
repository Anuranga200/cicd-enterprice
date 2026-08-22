# terraform/environments/prod/backend.tf

terraform {
  backend "s3" {
    bucket       = "<YOUR_TF_STATE_BUCKET>"
    key          = "environments/prod/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
