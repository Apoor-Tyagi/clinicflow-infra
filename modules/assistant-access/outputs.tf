output "role_arn" {
  description = "Role the clinicflow-api service account assumes (AWS_ROLE_ARN in the gitops overlay)"
  value       = aws_iam_role.api.arn
}

output "inference_profile_id" {
  description = "Model id to set as AI_MODEL_ID in the API deployment"
  value       = var.inference_profile_id
}
