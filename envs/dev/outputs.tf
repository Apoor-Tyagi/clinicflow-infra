output "vpc_id" {
  description = "ID of the dev VPC"
  value       = module.network.vpc_id
}

output "public_subnet_ids" {
  description = "IDs of the public subnets"
  value       = module.network.public_subnet_ids
}

output "data_subnet_ids" {
  description = "IDs of the private data subnets"
  value       = module.network.data_subnet_ids
}
output "k3s_instance_id" {
  description = "ID of the k3s node"
  value       = module.compute_k3s.instance_id
}

output "k3s_public_ip" {
  description = "Public IP of the k3s node"
  value       = module.compute_k3s.public_ip
}

output "k3s_ssm_connect_command" {
  description = "Command to open a shell on the node without SSH"
  value       = module.compute_k3s.ssm_connect_command
}
output "audit_table_name" {
  description = "Name of the audit table"
  value       = module.audit_table.table_name
}

output "api_role_arn" {
  description = "Role for the clinicflow-api service account; matches AWS_ROLE_ARN in the gitops aws-dev overlay"
  value       = module.assistant_access.role_arn
}

output "service_account_issuer" {
  description = "Issuer the k3s node signs service account tokens for"
  value       = module.pod_identity.issuer_url
}
