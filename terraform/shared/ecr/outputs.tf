output "api_node_repository_url" {
  description = "Full ECR repository URL for the Node.js API"
  value       = aws_ecr_repository.api_node.repository_url
}

output "api_node_repository_name" {
  description = "ECR repository name"
  value       = aws_ecr_repository.api_node.name
}

output "ecr_registry" {
  description = "ECR registry URL (account.dkr.ecr.region.amazonaws.com)"
  value       = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com"
}
