# terraform/modules/iam/main.tf
#
# IAM roles for:
#   1. EC2 instance profile — used by app instances (ECR pull, SSM, CloudWatch)
#   2. CodeDeploy service role — used by CodeDeploy to manage instances
#
# GitHub Actions IAM role is ALREADY configured (OIDC exists).
# This module documents the required permissions. Add these policies to
# your existing GitHub Actions OIDC role manually (or via Terraform if
# you import the existing role).
#
# Least-privilege principle applied:
#   Each role has only the permissions it actually needs.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# ── EC2 Instance Role ───────────────────────────────────────────────────────
resource "aws_iam_role" "ec2_instance" {
  name = "${var.app_name}-${var.environment}-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Name = "${var.app_name}-${var.environment}-ec2-role"
  }
}

# ECR: pull images
resource "aws_iam_role_policy" "ecr_pull" {
  name = "ecr-pull"
  role = aws_iam_role.ec2_instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage"
        ]
        Resource = "arn:aws:ecr:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:repository/${var.app_name}-*"
      }
    ]
  })
}

# SSM: read database URL and other parameters
resource "aws_iam_role_policy" "ssm_read" {
  name = "ssm-read"
  role = aws_iam_role.ec2_instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssm:GetParameter",
        "ssm:GetParameters",
        "ssm:GetParametersByPath"
      ]
      Resource = "arn:aws:ssm:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:parameter/${var.app_name}/${var.environment}/*"
    }]
  })
}

# CloudWatch Logs: write container logs
resource "aws_iam_role_policy" "cloudwatch_logs" {
  name = "cloudwatch-logs"
  role = aws_iam_role.ec2_instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "logs:CreateLogGroup",
        "logs:CreateLogStream",
        "logs:PutLogEvents",
        "logs:DescribeLogStreams"
      ]
      Resource = "arn:aws:logs:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:log-group:/${var.app_name}/${var.environment}/*"
    }]
  })
}

# S3: read/write deployment bucket (for migration lock)
resource "aws_iam_role_policy" "s3_deployment" {
  name = "s3-deployment"
  role = aws_iam_role.ec2_instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "s3:GetObject",
        "s3:PutObject",
        "s3:DeleteObject",
        "s3:ListBucket"
      ]
      Resource = [
        "arn:aws:s3:::${var.app_name}-${var.environment}-deployment",
        "arn:aws:s3:::${var.app_name}-${var.environment}-deployment/*"
      ]
    }]
  })
}

# SSM Session Manager (no bastion host needed for debugging)
resource "aws_iam_role_policy_attachment" "ssm_managed" {
  role       = aws_iam_role.ec2_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${var.app_name}-${var.environment}-ec2-profile"
  role = aws_iam_role.ec2_instance.name
}

# ── CodeDeploy Service Role ─────────────────────────────────────────────────
resource "aws_iam_role" "codedeploy" {
  name = "${var.app_name}-${var.environment}-codedeploy-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "codedeploy.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Name = "${var.app_name}-${var.environment}-codedeploy-role"
  }
}

resource "aws_iam_role_policy_attachment" "codedeploy" {
  role       = aws_iam_role.codedeploy.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSCodeDeployRole"
}

# ── S3 Bucket: Deployment artifacts + migration lock ────────────────────────
resource "aws_s3_bucket" "deployment" {
  bucket = "${var.app_name}-${var.environment}-deployment"

  tags = {
    Name = "${var.app_name}-${var.environment}-deployment"
  }
}

resource "aws_s3_bucket_public_access_block" "deployment" {
  bucket                  = aws_s3_bucket.deployment.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "deployment" {
  bucket = aws_s3_bucket.deployment.id
  versioning_configuration { status = "Enabled" }
}

# Lifecycle: remove old deployment bundles after 30 days
resource "aws_s3_bucket_lifecycle_configuration" "deployment" {
  bucket = aws_s3_bucket.deployment.id

  rule {
    id     = "expire-old-deployments"
    status = "Enabled"

    filter { prefix = "deployments/" }
    expiration { days = 30 }
  }

  rule {
    id     = "expire-migration-locks"
    status = "Enabled"

    filter { prefix = "locks/" }
    expiration { days = 1 }  # Stale locks cleaned up daily
  }
}
