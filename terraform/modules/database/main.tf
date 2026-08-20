# terraform/modules/database/main.tf
#
# Amazon RDS MySQL 8.0 instance.
#
# Security:
#   - Database resides in isolated DB subnets with no internet access
#   - Only EC2 security group is allowed to connect on port 3306
#   - Password is randomly generated and stored in SSM Parameter Store (SecureString)
#   - Connection string format: mysql://user:pass@host:3306/database
#   - Deletion protection enabled for production (controlled by variable)
#
# Cost notes:
#   - db.t3.micro  ≈ $15/month (dev/qa) — 2 vCPU, 1 GB RAM
#   - db.t3.small  ≈ $30/month (prod)   — 2 vCPU, 2 GB RAM
#   - Storage: gp3 ≈ $0.115/GB/month

resource "random_password" "db" {
  length  = 32
  special = false  # Avoid URL-unsafe characters in the connection string
}

# ── DB Subnet Group ─────────────────────────────────────────────────────────
resource "aws_db_subnet_group" "main" {
  name       = "${var.app_name}-${var.environment}-db-subnet-group"
  subnet_ids = var.db_subnet_ids

  tags = {
    Name = "${var.app_name}-${var.environment}-db-subnet-group"
  }
}

# ── Security Group: RDS ─────────────────────────────────────────────────────
resource "aws_security_group" "rds" {
  name        = "${var.app_name}-${var.environment}-rds-sg"
  description = "RDS MySQL: allow connections from EC2 only"
  vpc_id      = var.vpc_id

  ingress {
    description     = "MySQL from EC2"
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [var.ec2_security_group_id]
  }

  # No outbound rules needed for RDS
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.app_name}-${var.environment}-rds-sg"
  }
}

# ── MySQL Parameter Group ───────────────────────────────────────────────────
resource "aws_db_parameter_group" "mysql8" {
  name        = "${var.app_name}-${var.environment}-mysql8"
  family      = "mysql8.0"
  description = "Custom MySQL 8.0 parameters for ${var.app_name} ${var.environment}"

  parameter {
    name  = "slow_query_log"
    value = "1"
  }
  parameter {
    name  = "long_query_time"
    value = "2"
  }
  parameter {
    name  = "character_set_server"
    value = "utf8mb4"
  }
  parameter {
    name  = "collation_server"
    value = "utf8mb4_unicode_ci"
  }

  tags = {
    Name = "${var.app_name}-${var.environment}-mysql8-pg"
  }
}

# ── RDS MySQL Instance ──────────────────────────────────────────────────────
resource "aws_db_instance" "main" {
  identifier = "${var.app_name}-${var.environment}"

  # Engine
  engine               = "mysql"
  engine_version       = "8.0"
  instance_class       = var.instance_class
  parameter_group_name = aws_db_parameter_group.mysql8.name

  # Storage
  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.allocated_storage * 2  # Allow autoscaling up to 2x
  storage_type          = "gp3"
  storage_encrypted     = true

  # Credentials
  db_name  = var.db_name
  username = var.db_username
  password = random_password.db.result

  # Network
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false

  # Availability
  multi_az = var.multi_az

  # Backup
  backup_retention_period   = var.backup_retention_days
  backup_window             = "03:00-04:00"   # UTC — low-traffic window
  maintenance_window        = "mon:04:00-mon:05:00"
  delete_automated_backups  = !var.deletion_protection  # Keep backups if protected

  # Protection
  deletion_protection = var.deletion_protection
  skip_final_snapshot = !var.deletion_protection  # Take final snapshot for prod

  final_snapshot_identifier = var.deletion_protection ? "${var.app_name}-${var.environment}-final-snapshot" : null

  # Performance Insights (free for 7-day retention)
  performance_insights_enabled          = true
  performance_insights_retention_period = 7

  tags = {
    Name = "${var.app_name}-${var.environment}-rds"
  }
}

# ── SSM Parameter: Database connection string ───────────────────────────────
# Stored as a SecureString so EC2 instances can retrieve it at runtime
# without the password ever appearing in plaintext in logs or GitHub.
resource "aws_ssm_parameter" "database_url" {
  name        = "/${var.app_name}/${var.environment}/database-url"
  description = "MySQL connection string for ${var.app_name} ${var.environment}"
  type        = "SecureString"
  value       = "mysql://${var.db_username}:${random_password.db.result}@${aws_db_instance.main.address}:3306/${var.db_name}"

  tags = {
    Name = "${var.app_name}-${var.environment}-database-url"
  }

  lifecycle {
    # Prevent Terraform from overwriting the value if someone rotates the password manually
    ignore_changes = [value]
  }
}
