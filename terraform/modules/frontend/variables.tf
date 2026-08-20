variable "app_name" { type = string }
variable "environment" { type = string }
variable "s3_bucket_name" {
  description = "Globally unique S3 bucket name for frontend assets"
  type        = string
}
