output "issuer_url" {
  description = "Service account token issuer for k3s (https URL of the OIDC bucket)"
  value       = local.issuer_url
}

output "issuer_host" {
  description = "Issuer without the scheme, as used in IAM trust policy condition keys"
  value       = local.issuer_host
}

output "bucket_name" {
  description = "Bucket the node publishes its public keys to"
  value       = aws_s3_bucket.oidc.id

  # The node must boot after Terraform's placeholder key set exists, or Terraform
  # could overwrite the keys the node has just published.
  depends_on = [aws_s3_object.discovery, aws_s3_object.jwks]
}

output "oidc_provider_arn" {
  description = "IAM OIDC provider that STS uses to trust pod service account tokens"
  value       = aws_iam_openid_connect_provider.k3s.arn
}
