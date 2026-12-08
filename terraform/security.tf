# 1. Upload the Public SSH Key
resource "aws_key_pair" "gitea_key" {
  key_name   = "gitea-admin-key"
  public_key = file(var.public_key_path)
}

# 2. Create the Security Group
resource "aws_security_group" "gitea_sg" {
  name        = "gitea-web-sg"
  description = "Allow HTTP and HTTPS traffic only (admin via SSM)"
  vpc_id      = aws_vpc.main.id

  # HTTPS: For the Gitea Web UI securely routed through Caddy
  ingress {
    description = "HTTPS from anywhere"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # HTTP: Required by Caddy to fetch Let's Encrypt SSL certificates automatically
  ingress {
    description = "HTTP from anywhere (for Lets Encrypt)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Egress: Allow the server to reach the internet (to download Docker, updates, etc.)
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1" # -1 means all protocols
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "gitea-sg"
  }
}

# 3. Create the IAM Role for SSM Session Manager (The Pro Flex)
resource "aws_iam_role" "ec2_ssm_role" {
  name = "gitea-ec2-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })
}

# Attach the AWS-managed SSM policy to our new role
resource "aws_iam_role_policy_attachment" "ssm_policy" {
  role       = aws_iam_role.ec2_ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Create the Instance Profile (this is how we actually attach the role to the EC2 instance later)
resource "aws_iam_instance_profile" "ec2_ssm_profile" {
  name = "gitea-ec2-ssm-profile"
  role = aws_iam_role.ec2_ssm_role.name
}