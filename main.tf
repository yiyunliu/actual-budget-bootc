terraform {
  backend "s3" {
    bucket       = "tfstate-875378933444-us-east-2-an"
    key          = "services/actual-budget/terraform.tfstate"
    region       = "us-east-2"
    use_lockfile = true
  }
}

locals {
  az = data.aws_subnet.n.availability_zone
}

data "aws_ami" "fedora" {
  most_recent = true
  owners      = ["125523088429"]

  filter {
    name   = "name"
    values = ["Fedora-Cloud-Base-AmazonEC2.aarch64-45-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

data "aws_subnet" "n" {
  filter {
    name   = "tag:Name"
    values = ["services-v6internet"]
  }
}

# volume for storing budget sqlite file
resource "aws_ebs_volume" "v" {
  availability_zone = local.az
  size              = 1
}

resource "aws_volume_attachment" "a" {
  device_name = "/dev/sdh"
  volume_id   = aws_ebs_volume.v.id
  instance_id = aws_instance.budget_server.id
}

resource "aws_instance" "budget_server" {
  ami                  = data.aws_ami.fedora.id
  availability_zone    = local.az
  instance_type        = "t4g.micro"
  iam_instance_profile = aws_iam_instance_profile.p.name

  subnet_id = data.aws_subnet.n.id

  root_block_device {
    volume_size = 12
  }

  user_data = templatefile("${path.module}/cloud-init.yaml.tftpl", { volume_id = replace(aws_ebs_volume.v.id, "-", "") })

  user_data_replace_on_change = true

  tags = {
    Name = "actual-budget-server"
  }
}

data "aws_iam_policy_document" "ec2" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# role for the instance
resource "aws_iam_role" "r" {
  name               = "budget_server_role"
  assume_role_policy = data.aws_iam_policy_document.ec2.json
}

resource "aws_iam_role_policy_attachments_exclusive" "p" {
  role_name   = aws_iam_role.r.name
  policy_arns = ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"]
}

resource "aws_iam_instance_profile" "p" {
  name = "budget_server_profile"
  role = aws_iam_role.r.name
}
