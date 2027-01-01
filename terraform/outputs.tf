output "instance_id" {
  description = "Instance ID of the EC2 instance"
  value       = aws_instance.budget_server.id
  sensitive   = false
}

output "distribution_domain" {
  description = "Domain name of the Cloudfront distribution"
  value       = aws_cloudfront_distribution.budget_dist.domain_name
}