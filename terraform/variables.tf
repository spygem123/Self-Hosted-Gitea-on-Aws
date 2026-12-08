variable "aws_region" {
  description = "The AWS region to deploy the infrastructure"
  type        = string
  default     = "eu-central-1"
}

variable "instance_type" {
  description = "The size of the EC2 instance"
  type        = string
  default     = "t3.micro"
}

variable "public_key_path" {
  description = "Path to the SSH public key"
  type        = string
  default     = "~/.ssh/gitea_aws_key.pub"
}

variable "vpc_cidr" {
  description = "The IP address range for the entire VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "subnet_cidr" {
  description = "The IP address range for the public subnet"
  type        = string
  default     = "10.0.1.0/24"
}

variable "availability_zone" {
  description = "The availability zone for the public subnet"
  type        = string
  default     = "eu-central-1a"
}

variable "environment" {
  description = "Deployment environment tag"
  type        = string
  default     = "Dev"
}

variable "root_volume_size" {
  description = "Size in GB of the root EBS volume"
  type        = number
  default     = 30
}