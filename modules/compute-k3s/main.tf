# Latest Amazon Linux 2023 AMI, looked up from AWS's public parameter
# so no AMI ID is hardcoded and goes stale

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-${var.architecture}"
}
# Latest Amazon Linux 2023 AMI, looked up from AWS's public parameter

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  ecr_registry = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${data.aws_region.current.region}.amazonaws.com"
}


resource "aws_security_group" "node" {
  name        = "${var.name}-k3s-node"
  description = "k3s node: web traffic in, everything out"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-k3s-node" }
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  #checkov:skip=CKV_AWS_260: Public web endpoint; port 80 only redirects to HTTPS and serves certificate validation
  security_group_id = aws_security_group.node.id
  description       = "HTTP from the internet"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.node.id
  description       = "HTTPS from the internet"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.node.id
  description       = "Outbound for k3s, image and package downloads (no NAT gateway)"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "node" {
  #checkov:skip=CKV_AWS_126: Detailed monitoring adds a per-instance monthly cost; Prometheus provides fine-grained metrics
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = var.subnet_id
  iam_instance_profile   = var.instance_profile_name
  vpc_security_group_ids = [aws_security_group.node.id]
  ebs_optimized          = true
  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    k3s_version            = var.k3s_version
    argocd_version         = var.argocd_version
    gitops_raw_url         = var.gitops_raw_url
    region                 = data.aws_region.current.region
    ecr_registry           = local.ecr_registry
    db_host                = var.db_host
    db_master_secret_arn   = var.db_master_secret_arn
    app_raw_url            = var.app_raw_url
    queue_url              = var.queue_url
    sender_email           = var.sender_email
    audit_table            = var.audit_table_name
    queue_arn              = var.queue_arn
    schedule_group         = var.schedule_group_name
    scheduler_role_arn     = var.scheduler_role_arn
    migration_files        = join(" ", var.migration_files)
    service_account_issuer = var.service_account_issuer
    oidc_bucket            = var.oidc_bucket
  })
  user_data_replace_on_change          = true
  instance_initiated_shutdown_behavior = "terminate"


  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_gb
    encrypted             = true
    delete_on_termination = true
  }

  tags = { Name = "${var.name}-k3s-node" }
}
