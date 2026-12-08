# outputs.tf

output "elastic_ip" {
  description = "Public Elastic IP to point the Namecheap A record at"
  value       = aws_eip.gitea_eip.public_ip
}

output "instance_id" {
  description = "EC2 instance ID (for SSM Session Manager target)"
  value       = aws_instance.gitea_server.id
}

output "instance_az" {
  description = "Availability zone of the instance"
  value       = aws_instance.gitea_server.availability_zone
}

output "ssm_instance_profile" {
  description = "IAM instance profile attached for SSM access"
  value       = aws_iam_instance_profile.ec2_ssm_profile.name
}
