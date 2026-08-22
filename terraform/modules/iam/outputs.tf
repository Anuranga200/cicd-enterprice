output "ec2_instance_profile_name" {
  description = "EC2 instance profile name (passed to the compute module)"
  value       = aws_iam_instance_profile.ec2.name
}

output "ec2_role_arn" {
  description = "EC2 IAM role ARN"
  value       = aws_iam_role.ec2_instance.arn
}

output "codedeploy_service_role_arn" {
  description = "CodeDeploy service role ARN (passed to the compute module)"
  value       = aws_iam_role.codedeploy.arn
}

output "deployment_bucket_name" {
  description = "S3 bucket for deployment bundles and migration locks"
  value       = aws_s3_bucket.deployment.bucket
}

output "deployment_bucket_arn" {
  description = "ARN of the deployment S3 bucket"
  value       = aws_s3_bucket.deployment.arn
}
