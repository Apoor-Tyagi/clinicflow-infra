variable "name" {
  type        = string
  description = "Name prefix, for example clinicflow-dev"
}

variable "node_role_name" {
  type        = string
  description = "IAM role of the k3s node, allowed to publish the OIDC documents at boot"
}
