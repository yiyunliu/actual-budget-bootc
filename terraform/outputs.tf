output "instance_id" {
  description = "Instance ID of the EC2 instance"
  value       = aws_instance.budget_server.id
  sensitive   = false
}
