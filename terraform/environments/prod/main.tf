# terraform/environments/prod/main.tf
#
# Production environment root module.
#
# Differences from dev/qa:
#   - EC2: t3.medium (more headroom for traffic)
#   - RDS: db.t3.small, Multi-AZ enabled (HA), 7-day backup retention
#   - ALB deletion protection: enabled
#   - RDS deletion protection: enabled (a final snapshot is taken on destroy)
#   - Multi-AZ NAT gateway: false (still single for cost, upgrade if needed)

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
      Environment = "prod"
      ManagedBy   = "terraform"
    }
  }
}

module "networking" {
  source = "../../modules/networking"

  app_name    = var.app_name
  environment = "prod"
  vpc_cidr    = "10.2.0.0/16"

  availability_zones   = ["us-east-1a", "us-east-1b"]
  public_subnet_cidrs  = ["10.2.1.0/24", "10.2.2.0/24"]
  private_subnet_cidrs = ["10.2.11.0/24", "10.2.12.0/24"]
  db_subnet_cidrs      = ["10.2.21.0/24", "10.2.22.0/24"]

  single_nat_gateway = true  # Set to false for multi-AZ NAT (higher cost)
}

module "iam" {
  source = "../../modules/iam"

  app_name    = var.app_name
  environment = "prod"
}

module "alb" {
  source = "../../modules/alb"

  app_name                   = var.app_name
  environment                = "prod"
  vpc_id                     = module.networking.vpc_id
  public_subnet_ids          = module.networking.public_subnet_ids
  enable_deletion_protection = true  # Must be disabled manually before destroy
}

module "database" {
  source = "../../modules/database"

  app_name              = var.app_name
  environment           = "prod"
  vpc_id                = module.networking.vpc_id
  db_subnet_ids         = module.networking.db_subnet_ids
  ec2_security_group_id = module.compute.ec2_security_group_id

  instance_class        = "db.t3.small"  # 2 vCPU, 2 GB RAM
  allocated_storage     = 20
  multi_az              = true            # Multi-AZ standby for HA
  backup_retention_days = 7              # 7 days of automated backups
  deletion_protection   = true           # Prevents accidental `terraform destroy`

  depends_on = [module.compute]
}

module "compute" {
  source = "../../modules/compute"

  app_name    = var.app_name
  environment = "prod"
  aws_region  = var.aws_region

  vpc_id             = module.networking.vpc_id
  private_subnet_ids = module.networking.private_subnet_ids

  alb_security_group_id   = module.alb.alb_security_group_id
  blue_target_group_arn   = module.alb.blue_target_group_arn
  green_target_group_arn  = module.alb.green_target_group_arn
  blue_target_group_name  = module.alb.blue_target_group_name
  green_target_group_name = module.alb.green_target_group_name
  alb_listener_arn        = module.alb.http_listener_arn

  ec2_instance_profile_name   = module.iam.ec2_instance_profile_name
  codedeploy_service_role_arn = module.iam.codedeploy_service_role_arn

  instance_type        = "t3.medium"
  asg_min_size         = 1
  asg_max_size         = 4          # More headroom for prod traffic spikes
  asg_desired_capacity = 2          # 2 instances by default for redundancy

  depends_on = [module.iam, module.alb]
}

module "frontend" {
  source = "../../modules/frontend"

  app_name       = var.app_name
  environment    = "prod"
  s3_bucket_name = "${var.app_name}-prod-frontend"
}
