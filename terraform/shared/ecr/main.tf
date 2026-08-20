# terraform/shared/ecr/main.tf
#
# Shared ECR resources — managed once, used by all environments.
#
# Why shared ECR?
#   - Images are environment-agnostic artifacts. A single image tagged
#     git-<sha> is deployed to dev, promoted to QA, then to prod.
#   - Creating separate ECR repos per environment would require cross-account
#     image copies, adding complexity with no security benefit in a
#     single-account setup.
#   - ECR costs are per-GB stored. One shared repo is cheaper.
#
# Lifecycle policy:
#   - Keep the last 30 tagged images (prevent unbounded growth)
#   - Untagged images expire after 1 day (dangling layers from failed builds)

terraform {
  required_version = "~> 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = var.app_name
      ManagedBy = "terraform"
      Component = "shared-ecr"
    }
  }
}

# ── ECR Repository: Node.js API ─────────────────────────────────────────────
resource "aws_ecr_repository" "api_node" {
  name                 = "${var.app_name}-api-node"
  image_tag_mutability = "MUTABLE"  # Allow <env>-latest mutable tags alongside immutable SHA tags

  image_scanning_configuration {
    scan_on_push = true  # Free basic scanning — complements Trivy in CI
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

# Lifecycle policy: prevent unbounded ECR growth
resource "aws_ecr_lifecycle_policy" "api_node" {
  repository = aws_ecr_repository.api_node.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep last 30 git-<sha> tagged images"
        selection = {
          tagStatus     = "tagged"
          tagPrefixList = ["git-"]
          countType     = "imageCountMoreThan"
          countNumber   = 30
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Expire untagged images older than 1 day"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 1
        }
        action = { type = "expire" }
      }
    ]
  })
}

# ECR repository policy: allow GitHub Actions role to push/pull
resource "aws_ecr_repository_policy" "api_node" {
  repository = aws_ecr_repository.api_node.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowGitHubActions"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${var.github_actions_role_name}"
        }
        Action = [
          "ecr:GetAuthorizationToken",
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage"
        ]
      }
    ]
  })
}

data "aws_caller_identity" "current" {}
