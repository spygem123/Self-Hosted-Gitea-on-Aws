# ec2.tf

# 1. Find the latest Ubuntu 22.04 LTS AMI
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical's official AWS account ID

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# 2. The EC2 Instance
resource "aws_instance" "gitea_server" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.gitea_sg.id]
  key_name               = aws_key_pair.gitea_key.key_name
  iam_instance_profile   = aws_iam_instance_profile.ec2_ssm_profile.name

  root_block_device {
    volume_size           = var.root_volume_size
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  user_data = file("${path.module}/userdata.sh")

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only - blocks SSRF credential theft
    http_put_response_hop_limit = 1
  }

  tags = {
    Name = "gitea-server"
  }
}

# 3. Elastic IP, attached to the instance
resource "aws_eip" "gitea_eip" {
  instance = aws_instance.gitea_server.id
  domain   = "vpc"

  tags = {
    Name = "gitea-eip"
  }
}