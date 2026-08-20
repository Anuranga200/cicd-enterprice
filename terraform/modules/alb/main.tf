# terraform/modules/alb/main.tf
#
# Application Load Balancer with Blue and Green target groups.
#
# Two target groups are required for CodeDeploy Blue/Green:
#   Blue  — the currently active target group (receives production traffic)
#   Green — the new target group (receives deployments first, then traffic shifts)
#
# CodeDeploy manages the traffic shift between Blue and Green.
# After a successful deployment, Blue and Green swap roles.

# ── Security Group: ALB ─────────────────────────────────────────────────────
resource "aws_security_group" "alb" {
  name        = "${var.app_name}-${var.environment}-alb-sg"
  description = "ALB: allow HTTP from internet"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP from internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.app_name}-${var.environment}-alb-sg"
  }
}

# ── Application Load Balancer ───────────────────────────────────────────────
resource "aws_lb" "main" {
  name               = "${var.app_name}-${var.environment}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.public_subnet_ids

  # Enable deletion protection for production; disable for dev/qa (easy teardown)
  enable_deletion_protection = var.enable_deletion_protection

  # Access logs (optional — can enable for auditing)
  # access_logs { ... }

  tags = {
    Name = "${var.app_name}-${var.environment}-alb"
  }
}

# ── Blue Target Group ───────────────────────────────────────────────────────
resource "aws_lb_target_group" "blue" {
  name        = "${var.app_name}-${var.environment}-blue"
  port        = 3000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  health_check {
    enabled             = true
    path                = "/ping"
    port                = "traffic-port"
    protocol            = "HTTP"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 15
    matcher             = "200"
  }

  deregistration_delay = 30  # Seconds to wait before removing a deregistered target

  tags = {
    Name  = "${var.app_name}-${var.environment}-blue-tg"
    Color = "blue"
  }
}

# ── Green Target Group ──────────────────────────────────────────────────────
resource "aws_lb_target_group" "green" {
  name        = "${var.app_name}-${var.environment}-green"
  port        = 3000
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  health_check {
    enabled             = true
    path                = "/ping"
    port                = "traffic-port"
    protocol            = "HTTP"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 15
    matcher             = "200"
  }

  deregistration_delay = 30

  tags = {
    Name  = "${var.app_name}-${var.environment}-green-tg"
    Color = "green"
  }
}

# ── HTTP Listener — forwards to Blue target group (initial state) ───────────
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.blue.arn
  }

  # CodeDeploy modifies this listener to switch traffic to Green during deployment
  lifecycle {
    ignore_changes = [default_action]
  }
}
