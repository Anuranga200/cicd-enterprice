variable "app_name" { type = string }
variable "environment" { type = string }
variable "vpc_id" { type = string }
variable "db_subnet_ids" { type = list(string) }
variable "ec2_security_group_id" { type = string }

variable "instance_class" {
  description = "RDS instance class"
  type        = string
  default     = "db.t3.micro"
}

variable "allocated_storage" {
  description = "Initial storage in GB"
  type        = number
  default     = 20
}

variable "db_name" {
  description = "MySQL database name"
  type        = string
  default     = "anu_app"
}

variable "db_username" {
  description = "MySQL master username"
  type        = string
  default     = "anu_app_user"
}

variable "multi_az" {
  description = "Enable Multi-AZ for high availability"
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Days to retain automated backups"
  type        = number
  default     = 1
}

variable "deletion_protection" {
  description = "Enable deletion protection (recommended for prod)"
  type        = bool
  default     = false
}
