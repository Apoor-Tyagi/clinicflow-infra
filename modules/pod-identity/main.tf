# Pod identity for the k3s cluster (IAM roles for service accounts, self-hosted).
#
# k3s signs service account tokens with this bucket's URL as the issuer. STS checks a
# token by fetching the discovery document and the public keys from the bucket, so
# those two objects must be readable by anyone. Nothing else in the bucket is public,
# and nothing secret is ever written to it: the signing key stays on the node.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  bucket_name   = "${var.name}-oidc-${data.aws_caller_identity.current.account_id}"
  issuer_host   = "${local.bucket_name}.s3.${data.aws_region.current.region}.amazonaws.com"
  issuer_url    = "https://${local.issuer_host}"
  discovery_key = ".well-known/openid-configuration"
  jwks_key      = "openid/v1/jwks"
}

resource "aws_s3_bucket" "oidc" {
  #checkov:skip=CKV_AWS_18: Access logs for two public key documents would cost more than they tell; CloudTrail covers the account
  #checkov:skip=CKV_AWS_144: Cross-region replication is not useful: a new node writes fresh keys at every boot
  #checkov:skip=CKV_AWS_145: STS reads these objects anonymously, which KMS encryption would prevent; they hold public keys only
  #checkov:skip=CKV2_AWS_62: No consumers need event notifications
  #checkov:skip=CKV2_AWS_61: Two small objects overwritten at every boot; no lifecycle rules needed
  #checkov:skip=CKV2_AWS_6: The access block allows only the bucket policy's public read of two documents; ACLs stay blocked
  bucket        = local.bucket_name
  force_destroy = true # the dev stack is destroyed after every session
}

resource "aws_s3_bucket_ownership_controls" "oidc" {
  bucket = aws_s3_bucket.oidc.id
  rule {
    object_ownership = "BucketOwnerEnforced" # no ACLs at all
  }
}

resource "aws_s3_bucket_public_access_block" "oidc" {
  #checkov:skip=CKV_AWS_54: The bucket policy must grant public read on the two OIDC documents
  #checkov:skip=CKV_AWS_56: The bucket policy must grant public read on the two OIDC documents
  bucket                  = aws_s3_bucket.oidc.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = false
  restrict_public_buckets = false
}

resource "aws_s3_bucket_server_side_encryption_configuration" "oidc" {
  bucket = aws_s3_bucket.oidc.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "oidc" {
  bucket = aws_s3_bucket.oidc.id
  versioning_configuration {
    status = "Enabled" # a bad upload can be rolled back to the last good keys
  }
}

data "aws_iam_policy_document" "oidc_bucket" {
  statement {
    sid       = "PublicReadOfOidcDocumentsOnly"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.oidc.arn}/${local.discovery_key}", "${aws_s3_bucket.oidc.arn}/${local.jwks_key}"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.oidc.arn, "${aws_s3_bucket.oidc.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "oidc" {
  bucket = aws_s3_bucket.oidc.id
  policy = data.aws_iam_policy_document.oidc_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.oidc]
}

# The node writes the two documents at boot, after k3s has generated its signing key.
data "aws_iam_policy_document" "publish" {
  statement {
    sid       = "PublishOidcDocuments"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.oidc.arn}/${local.discovery_key}", "${aws_s3_bucket.oidc.arn}/${local.jwks_key}"]
  }
}

resource "aws_iam_role_policy" "publish" {
  name   = "publish-oidc-documents"
  role   = var.node_role_name
  policy = data.aws_iam_policy_document.publish.json
}

# STS trusts tokens from this issuer for the sts.amazonaws.com audience only.
# No thumbprint: AWS validates S3's certificate through its own trusted CAs.
resource "aws_iam_openid_connect_provider" "k3s" {
  url            = local.issuer_url
  client_id_list = ["sts.amazonaws.com"]
}
