# terraform/environments/dev/main.tf
#
# DEV environment root module.
# Composes all shared modules with dev-specific variable values.
#
# Resources created:
#   networking  → VPC, subnets, NAT gateway
#   iam         → EC2 role/profile, CodeDeploy role, deployment S3 bucket
#   alb         → Application Load Balancer, Blue/Green target groups
#   database    → RDS MySQL 8.0 (db.t3.micro, single-AZ)
#   compute     → Launch Template, ASG, CodeDeploy deployment group
#   frontend    → S3 bucket + CloudFront distribution

terraform {
  required_version = "~> 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.app_name
      Environment = "dev"
      ManagedBy   = "terraform"
    }
  }
}

# ── Networking ───────────────────────────────────────────────────────────────
module "networking" {
  source = "../../modules/networking"

  app_name    = var.app_name
  environment = "dev"
  vpc_cidr    = "10.0.0.0/16"

  availability_zones   = ["us-east-1a", "us-east-1b"]
  public_subnet_cidrs  = ["10.0.1.0/24", "10.0.2.0/24"]
  private_subnet_cidrs = ["10.0.11.0/24", "10.0.12.0/24"]
  db_subnet_cidrs      = ["10.0.21.0/24", "10.0.22.0/24"]

  single_nat_gateway = true  # Cost-optimized for dev
}

# ── IAM ──────────────────────────────────────────────────────────────────────
module "iam" {
  source = "../../modules/iam"

  app_name    = var.app_name
  environment = "dev"
}

# ── ALB ──────────────────────────────────────────────────────────────────────
module "alb" {
  source = "../../modules/alb"

  app_name               = var.app_name
  environment            = "dev"
  vpc_id                 = module.networking.vpc_id
  public_subnet_ids      = module.networking.public_subnet_ids
  enable_deletion_protection = false  # Easy teardown in dev
}

# ── Database ─────────────────────────────────────────────────────────────────
module "database" {
  source = "../../modules/database"

  app_name              = var.app_name
  environment           = "dev"
  vpc_id                = module.networking.vpc_id
  db_subnet_ids         = module.networking.db_subnet_ids
  ec2_security_group_id = module.compute.ec2_security_group_id

  instance_class        = "db.t3.micro"
  allocated_storage     = 20
  multi_az              = false
  backup_retention_days = 1
  deletion_protection   = false

  depends_on = [module.compute]
}

# ── Compute ──────────────────────────────────────────────────────────────────
module "compute" {
  source = "../../modules/compute"

  app_name    = var.app_name
  environment = "dev"
  aws_region  = var.aws_region

  vpc_id             = module.networking.vpc_id
  private_subnet_ids = module.networking.private_subnet_ids

  alb_security_group_id   = module.alb.alb_security_group_id
  blue_target_group_arn   = module.alb.blue_target_group_arn
  green_target_group_arn  = module.alb.green_target_group_arn
  blue_target_group_name  = module.alb.blue_target_group_name
  green_target_group_name = module.alb.green_target_group_name
  alb_listener_arn        = module.alb.http_listener_arn

  ec2_instance_profile_name  = module.iam.ec2_instance_profile_name
  codedeploy_service_role_arn = module.iam.codedeploy_service_role_arn

  instance_type        = "t3.micro"
  asg_min_size         = 1
  asg_max_size         = 2
  asg_desired_capacity = 1

  depends_on = [module.iam, module.alb]
}

# ── Frontend ─────────────────────────────────────────────────────────────────
module "frontend" {
  source = "../../modules/frontend"

  app_name       = var.app_name
  environment    = "dev"
  s3_bucket_name = "${var.app_name}-dev-frontend"
}
