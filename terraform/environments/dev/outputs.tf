# ── Networking ───────────────────────────────────────────────────────────────
output "vpc_id" {
  description = "VPC ID"
  value       = module.networking.vpc_id
}

# ── ALB ──────────────────────────────────────────────────────────────────────
output "alb_dns_name" {
  description = "ALB DNS name — set as DEV_ALB_DNS GitHub Environment Variable"
  value       = module.alb.alb_dns_name
}

# ── Frontend ─────────────────────────────────────────────────────────────────
output "s3_bucket_name" {
  description = "Frontend S3 bucket — set as DEV_S3_BUCKET GitHub Environment Variable"
  value       = module.frontend.s3_bucket_name
}

output "cloudfront_distribution_id" {
  description = "CloudFront distribution ID — set as DEV_CLOUDFRONT_ID GitHub Environment Variable"
  value       = module.frontend.cloudfront_distribution_id
}

output "cloudfront_domain_name" {
  description = "CloudFront domain name for the dev frontend"
  value       = module.frontend.cloudfront_domain_name
}

# ── CodeDeploy ───────────────────────────────────────────────────────────────
output "codedeploy_app_name" {
  description = "CodeDeploy application name"
  value       = module.compute.codedeploy_app_name
}

output "codedeploy_deployment_group" {
  description = "CodeDeploy deployment group name"
  value       = module.compute.codedeploy_deployment_group_name
}

output "deployment_bucket" {
  description = "Deployment S3 bucket — set as DEV_DEPLOYMENT_BUCKET GitHub Environment Variable"
  value       = module.iam.deployment_bucket_name
}

# ── Database ─────────────────────────────────────────────────────────────────
output "db_address" {
  description = "RDS instance address (private — not directly accessible)"
  value       = module.database.db_address
}

output "db_ssm_parameter" {
  description = "SSM parameter name for DATABASE_URL (used by EC2 instances)"
  value       = module.database.ssm_parameter_name
}
