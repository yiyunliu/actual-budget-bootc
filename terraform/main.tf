terraform {
  backend "s3" {
    bucket       = "tfstate-875378933444-us-east-2-an"
    key          = "services/actual-budget/terraform.tfstate"
    region       = "us-east-2"
    use_lockfile = true
  }
}

locals {
  az          = data.aws_subnet.n.availability_zone
  domain_name = "budget.electriclam.com"
  budget_port = 5006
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
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_volume_attachment" "a" {
  device_name                    = "/dev/sdh"
  volume_id                      = aws_ebs_volume.v.id
  instance_id                    = aws_instance.budget_server.id
  stop_instance_before_detaching = true
}

resource "aws_instance" "budget_server" {
  ami                    = data.aws_ami.fedora.id
  availability_zone      = local.az
  instance_type          = "t4g.micro"
  iam_instance_profile   = aws_iam_instance_profile.p.name
  vpc_security_group_ids = [aws_security_group.budget_server.id]

  subnet_id = data.aws_subnet.n.id

  root_block_device {
    volume_size = 12
  }

  user_data = templatefile("${path.module}/cloud-init.yaml.tftpl", { volume_id = replace(aws_ebs_volume.v.id, "-", ""), agent_config = filebase64("${path.module}/../image/amazon-ssm-agent.json") })

  user_data_replace_on_change = true

  tags = {
    Name = "actual-budget-server"
  }

  lifecycle {
    ignore_changes = [ami]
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

data "aws_iam_policy_document" "client_secret_ro" {
  statement {
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.google_client_secret.arn]
  }
}

# role for the instance
resource "aws_iam_role" "r" {
  name               = "budget_server_role"
  assume_role_policy = data.aws_iam_policy_document.ec2.json
}

resource "aws_iam_policy" "client_secret_ro" {
  name        = "BudgetOIDCSecretRead"
  path        = "/"
  description = "Policy that grants the budget instance access to the encrypted client secret"
  policy      = data.aws_iam_policy_document.client_secret_ro.json
}

data "aws_iam_policy" "ssmcore" {
  name = "AmazonSSMManagedEC2InstanceDefaultPolicy"
}

resource "aws_iam_role_policy_attachments_exclusive" "p" {
  role_name   = aws_iam_role.r.name
  policy_arns = [data.aws_iam_policy.ssmcore.arn, aws_iam_policy.client_secret_ro.arn]
}

resource "aws_iam_instance_profile" "p" {
  name = "budget_server_profile"
  role = aws_iam_role.r.name
}


resource "aws_security_group" "budget_server" {
  name_prefix = "budget-server-sg-"
  description = "Security group for the actual budget server"
  vpc_id      = data.aws_subnet.n.vpc_id

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    Name = "budget-server-sg"
  }
}

resource "aws_vpc_security_group_egress_rule" "allow_all_traffic_ipv4" {
  security_group_id = aws_security_group.budget_server.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1" # semantically equivalent to all ports
}

resource "aws_vpc_security_group_egress_rule" "allow_all_traffic_ipv6" {
  security_group_id = aws_security_group.budget_server.id
  cidr_ipv6         = "::/0"
  ip_protocol       = "-1" # semantically equivalent to all ports
}

resource "aws_vpc_security_group_ingress_rule" "allow_cloudfront" {
  security_group_id            = aws_security_group.budget_server.id
  from_port                    = local.budget_port
  to_port                      = local.budget_port
  ip_protocol                  = "tcp"
  referenced_security_group_id = data.aws_security_group.cloudfront_sg.id
}

data "aws_cloudfront_cache_policy" "nocache_policy" {
  name = "Managed-CachingDisabled"
}

resource "aws_cloudfront_vpc_origin" "budget_server_origin" {
  vpc_origin_endpoint_config {
    name                   = "budget-server-${aws_instance.budget_server.id}"
    arn                    = aws_instance.budget_server.arn
    http_port              = local.budget_port
    https_port             = 443
    origin_protocol_policy = "http-only"

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }

  lifecycle {
    create_before_destroy = true
    replace_triggered_by  = [aws_instance.budget_server.id]
  }
}

data "aws_security_group" "cloudfront_sg" {
  name       = "CloudFront-VPCOrigins-Service-SG"
  vpc_id     = data.aws_subnet.n.vpc_id
  depends_on = [aws_cloudfront_vpc_origin.budget_server_origin]
}


data "aws_cloudfront_origin_request_policy" "request_policy" {
  name = "Managed-AllViewer"
}

resource "aws_cloudfront_distribution" "budget_dist" {
  origin {
    domain_name = aws_instance.budget_server.private_dns
    origin_id   = "budget-ec2"

    vpc_origin_config {
      vpc_origin_id = aws_cloudfront_vpc_origin.budget_server_origin.id
    }
  }

  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  aliases         = [local.domain_name]

  default_cache_behavior {
    allowed_methods          = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods           = ["GET", "HEAD"]
    target_origin_id         = "budget-ec2"
    viewer_protocol_policy   = "redirect-to-https"
    cache_policy_id          = data.aws_cloudfront_cache_policy.nocache_policy.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.request_policy.id
  }

  restrictions {
    geo_restriction {
      locations        = ["US", "CA"]
      restriction_type = "whitelist"
    }
  }

  tags = {
    Environment = "production"
  }

  viewer_certificate {
    minimum_protocol_version = "TLSv1.2_2021"
    acm_certificate_arn      = aws_acm_certificate_validation.validation.certificate_arn
    ssl_support_method       = "sni-only"
  }
}

data "aws_route53_zone" "electriclam" {
  name = "electriclam.com"
}

resource "aws_route53_record" "a_aaaa_budget" {
  for_each = toset(["A", "AAAA"])
  type     = each.value
  name     = local.domain_name
  zone_id  = data.aws_route53_zone.electriclam.zone_id

  alias {
    name                   = aws_cloudfront_distribution.budget_dist.domain_name
    zone_id                = aws_cloudfront_distribution.budget_dist.hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_acm_certificate" "budget_certificate" {
  region            = "us-east-1"
  domain_name       = local.domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "challenge" {
  for_each = {
    for dvo in aws_acm_certificate.budget_certificate.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  }

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = 60
  type            = each.value.type
  zone_id         = data.aws_route53_zone.electriclam.zone_id
}

resource "aws_acm_certificate_validation" "validation" {
  region                  = "us-east-1"
  certificate_arn         = aws_acm_certificate.budget_certificate.arn
  validation_record_fqdns = [for record in aws_route53_record.challenge : record.fqdn]
}

locals {
  secret_name = "/actual-budget/openid-client-secret"
}

resource "aws_ssm_parameter" "google_client_secret" {
  name             = local.secret_name
  description      = "OpenID client secret for Actual Budget"
  value_wo         = var.google_client_secret
  value_wo_version = 1
  type             = "SecureString"

  tags = {
    environment = "production"
  }
}