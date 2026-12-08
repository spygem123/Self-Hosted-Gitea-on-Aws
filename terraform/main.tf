terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0" # Always pin versions in production!
    }
  }
}

# Configure the AWS Provider
provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "Gitea-Portfolio"
      Environment = var.environment
      ManagedBy   = "Terraform"
    }
  }
}