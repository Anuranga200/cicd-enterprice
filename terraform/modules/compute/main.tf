# terraform/modules/compute/main.tf
#
# EC2 Launch Template, Auto Scaling Group, and CodeDeploy Blue/Green setup.
#
# Architecture:
#   Launch Template → Auto Scaling Group → CodeDeploy Deployment Group
#
# Blue/Green with CodeDeploy:
#   - CodeDeploy creates new (Green) instances from the Launch Template
#   - Applies the deployment to Green instances
#   - Validates service via /ping
#   - Shifts ALB traffic from Blue to Green target group
#   - Terminates Blue instances after a configurable wait
#
# User data:
#   Installs Docker and the CodeDeploy agent on Amazon Linux 2023.

# ── Get latest Amazon Linux 2023 AMI ───────────────────────────────────────
data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ── Security Group: EC2 instances ──────────────────────────────────────────
resource "aws_security_group" "ec2" {
  name        = "${var.app_name}-${var.environment}-ec2-sg"
  description = "EC2: allow traffic from ALB only"
  vpc_id      = var.vpc_id

  # Only accept traffic from the ALB security group
  ingress {
    description     = "App port from ALB"
    from_port       = 3000
    to_port         = 3000
    protocol        = "tcp"
    security_groups = [var.alb_security_group_id]
  }

  egress {
    description = "All outbound (ECR, SSM, RDS)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.app_name}-${var.environment}-ec2-sg"
  }
}

# ── EC2 Launch Template ─────────────────────────────────────────────────────
resource "aws_launch_template" "app" {
  name_prefix   = "${var.app_name}-${var.environment}-"
  description   = "Launch template for ${var.app_name} ${var.environment}"
  image_id      = data.aws_ami.amazon_linux_2023.id
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.ec2_instance_profile_name
  }

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [aws_security_group.ec2.id]
    delete_on_termination       = true
  }

  # Install Docker + CodeDeploy agent on first boot
  user_data = base64encode(<<-EOF
    #!/bin/bash
    set -e

    # Update system packages
    dnf update -y

    # Install and start Docker
    dnf install -y docker
    systemctl enable docker
    systemctl start docker
    usermod -aG docker ec2-user

    # Install CodeDeploy agent
    dnf install -y ruby wget
    cd /tmp
    wget -q https://aws-codedeploy-${var.aws_region}.s3.${var.aws_region}.amazonaws.com/latest/install
    chmod +x ./install
    ./install auto
    systemctl enable codedeploy-agent
    systemctl start codedeploy-agent

    echo "Bootstrap complete" > /var/log/bootstrap-complete
  EOF
  )

  metadata_options {
    http_tokens                 = "required"   # Require IMDSv2 (security best practice)
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  monitoring {
    enabled = true  # Enable detailed CloudWatch monitoring
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name        = "${var.app_name}-${var.environment}-ec2"
      Environment = var.environment
      App         = var.app_name
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ── Auto Scaling Group ──────────────────────────────────────────────────────
resource "aws_autoscaling_group" "blue" {
  name                = "${var.app_name}-${var.environment}-blue"
  vpc_zone_identifier = var.private_subnet_ids
  target_group_arns   = [var.blue_target_group_arn]

  min_size         = var.asg_min_size
  max_size         = var.asg_max_size
  desired_capacity = var.asg_desired_capacity

  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }

  health_check_type         = "ELB"   # Use ALB health check (/ping) for ASG health
  health_check_grace_period = 120     # Give the container time to start

  # Do not propagate Terraform tags — CodeDeploy manages instance tags
  tag {
    key                 = "Name"
    value               = "${var.app_name}-${var.environment}-blue"
    propagate_at_launch = true
  }
  tag {
    key                 = "Environment"
    value               = var.environment
    propagate_at_launch = true
  }

  # Prevent Terraform from resetting desired_capacity after CodeDeploy changes it
  lifecycle {
    ignore_changes = [desired_capacity, target_group_arns]
  }
}

# ── CodeDeploy Application ─────────────────────────────────────────────────
resource "aws_codedeploy_app" "app" {
  name             = "${var.app_name}-${var.environment}"
  compute_platform = "Server"  # EC2/On-Premises
}

# ── CodeDeploy Deployment Group (Blue/Green) ────────────────────────────────
resource "aws_codedeploy_deployment_group" "bg" {
  app_name               = aws_codedeploy_app.app.name
  deployment_group_name  = "${var.app_name}-${var.environment}-bg"
  service_role_arn       = var.codedeploy_service_role_arn
  deployment_config_name = "CodeDeployDefault.OneAtATime"

  # Blue/Green configuration
  deployment_style {
    deployment_option = "WITH_TRAFFIC_CONTROL"  # Use ALB for traffic shifting
    deployment_type   = "BLUE_GREEN"
  }

  blue_green_deployment_config {
    # Provision new (Green) instances from the launch template
    green_fleet_provisioning_option {
      action = "COPY_AUTO_SCALING_GROUP"
    }

    # Terminate Blue instances after traffic shift succeeds
    terminate_blue_instances_on_deployment_success {
      action                           = "TERMINATE"
      termination_wait_time_in_minutes = 5  # 5 min wait before terminating Blue
    }

    # How to handle deployment failures
    deployment_ready_option {
      action_on_timeout    = "CONTINUE_DEPLOYMENT"
      wait_time_in_minutes = 0
    }
  }

  # ALB routing for traffic shift
  load_balancer_info {
    target_group_pair_info {
      prod_traffic_route {
        listener_arns = [var.alb_listener_arn]
      }
      target_group {
        name = var.blue_target_group_name
      }
      target_group {
        name = var.green_target_group_name
      }
    }
  }

  # Reference the ASG so CodeDeploy can clone it for Green instances
  autoscaling_groups = [aws_autoscaling_group.blue.name]

  # Automatic rollback on deployment failure
  auto_rollback_configuration {
    enabled = true
    events  = ["DEPLOYMENT_FAILURE"]
  }
}
