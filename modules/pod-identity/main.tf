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

# The discovery document depends only on the issuer URL, not on the node's key, so
# Terraform writes it. IAM reads it when the OIDC provider is created, which happens
# before any node has booted.
resource "aws_s3_object" "discovery" {
  bucket       = aws_s3_bucket.oidc.id
  key          = local.discovery_key
  content_type = "application/json"
  content = jsonencode({
    issuer                                = local.issuer_url
    jwks_uri                              = "${local.issuer_url}/${local.jwks_key}"
    response_types_supported              = ["id_token"]
    subject_types_supported               = ["public"]
    id_token_signing_alg_values_supported = ["RS256"]
  })
}

# The keys come from the node: k3s creates its signing key at first start. Terraform
# only writes an empty key set so the document exists, and never overwrites the node's.
resource "aws_s3_object" "jwks" {
  bucket       = aws_s3_bucket.oidc.id
  key          = local.jwks_key
  content_type = "application/json"
  content      = jsonencode({ keys = [] })

  lifecycle {
    ignore_changes = [content, etag, source_hash, metadata]
  }
}

# The node replaces the key set at boot, after k3s has generated its signing key.
data "aws_iam_policy_document" "publish" {
  statement {
    sid       = "PublishSigningKeys"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.oidc.arn}/${local.jwks_key}"]
  }
}

resource "aws_iam_role_policy" "publish" {
  name   = "publish-oidc-keys"
  role   = var.node_role_name
  policy = data.aws_iam_policy_document.publish.json
}

# STS trusts tokens from this issuer for the sts.amazonaws.com audience only.
# No thumbprint: AWS validates S3's certificate through its own trusted CAs. IAM
# fetches the discovery document on creation, so it must already be public.
resource "aws_iam_openid_connect_provider" "k3s" {
  url            = local.issuer_url
  client_id_list = ["sts.amazonaws.com"]

  depends_on = [aws_s3_object.discovery, aws_s3_object.jwks, aws_s3_bucket_policy.oidc]
}
