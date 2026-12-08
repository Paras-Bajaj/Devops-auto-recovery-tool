terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.4"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

variable "key_name" {
  type = string
}

variable "my_ip_cidr" {
  type    = string
  default = "0.0.0.0/0"
}

resource "aws_default_vpc" "default" {}

resource "aws_security_group" "self_heal_sg" {
  name        = "nagios-self-heal-sg"
  description = "Allow SSH, Nagios HTTP UI, and App HTTP"
  vpc_id      = aws_default_vpc.default.id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr, "10.0.0.0/8", "172.31.0.0/16"]
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "monitor_node" {
  ami                    = "ami-055190852d0d98467"
  instance_type          = "c7i-flex.large"
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.self_heal_sg.id]

  tags = {
    Name = "nagios-monitor-node"
    Role = "monitor"
  }
}

resource "aws_instance" "app_node" {
  ami                    = "ami-055190852d0d98467"
  instance_type          = "c7i-flex.large"
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.self_heal_sg.id]

  tags = {
    Name = "nagios-app-node"
    Role = "app"
  }
}

resource "local_file" "ansible_inventory" {
  content = templatefile("${path.module}/templates/inventory.tftpl", {
    monitor_ip = aws_instance.monitor_node.public_ip
    app_ip     = aws_instance.app_node.public_ip
  })
  filename = "${path.module}/../ansible/inventory.ini"
}

output "monitor_public_ip" {
  value = aws_instance.monitor_node.public_ip
}

output "app_public_ip" {
  value = aws_instance.app_node.public_ip
}