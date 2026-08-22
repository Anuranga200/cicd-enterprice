output "alb_dns_name" {
  description = "ALB DNS name — set as PROD_ALB_DNS GitHub Environment Variable"
  value       = module.alb.alb_dns_name
}

output "s3_bucket_name" {
  description = "Frontend S3 bucket — set as PROD_S3_BUCKET"
  value       = module.frontend.s3_bucket_name
}

output "cloudfront_distribution_id" {
  description = "CloudFront distribution ID — set as PROD_CLOUDFRONT_ID"
  value       = module.frontend.cloudfront_distribution_id
}

output "cloudfront_domain_name" {
  description = "CloudFront domain name for the production frontend"
  value       = module.frontend.cloudfront_domain_name
}

output "codedeploy_app_name" {
  value = module.compute.codedeploy_app_name
}

output "codedeploy_deployment_group" {
  value = module.compute.codedeploy_deployment_group_name
}

output "deployment_bucket" {
  description = "Deployment S3 bucket — set as PROD_DEPLOYMENT_BUCKET"
  value       = module.iam.deployment_bucket_name
}

output "db_address" {
  description = "RDS instance endpoint (internal only)"
  value       = module.database.db_address
}

output "db_ssm_parameter" {
  description = "SSM parameter name for the DATABASE_URL SecureString"
  value       = module.database.ssm_parameter_name
}
