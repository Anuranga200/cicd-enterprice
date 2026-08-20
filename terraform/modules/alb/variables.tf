variable "app_name" { type = string }
variable "environment" { type = string }
variable "vpc_id" { type = string }
variable "public_subnet_ids" { type = list(string) }

variable "enable_deletion_protection" {
  description = "Enable ALB deletion protection (use true for prod)"
  type        = bool
  default     = false
}
