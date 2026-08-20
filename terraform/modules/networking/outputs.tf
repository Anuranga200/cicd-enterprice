output "vpc_id" {
  description = "VPC ID"
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "IDs of public subnets (used by ALB)"
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "IDs of private subnets (used by EC2 ASG)"
  value       = aws_subnet.private[*].id
}

output "db_subnet_ids" {
  description = "IDs of database subnets (used by RDS)"
  value       = aws_subnet.database[*].id
}

output "vpc_cidr" {
  description = "VPC CIDR block"
  value       = aws_vpc.main.cidr_block
}
