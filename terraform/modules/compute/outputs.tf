output "blue_asg_name" { value = aws_autoscaling_group.blue.name }
output "codedeploy_app_name" { value = aws_codedeploy_app.app.name }
output "codedeploy_deployment_group_name" { value = aws_codedeploy_deployment_group.bg.deployment_group_name }
output "ec2_security_group_id" { value = aws_security_group.ec2.id }
output "launch_template_id" { value = aws_launch_template.app.id }
