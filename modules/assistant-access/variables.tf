variable "name" {
  type        = string
  description = "Name prefix, for example clinicflow-dev"
}

variable "oidc_provider_arn" {
  type        = string
  description = "IAM OIDC provider for the cluster's service account issuer"
}

variable "issuer_host" {
  type        = string
  description = "Issuer host and path without https://, used in the trust policy condition keys"
}

variable "namespace" {
  type        = string
  description = "Namespace of the API service account"
  default     = "clinicflow-dev"
}

variable "service_account" {
  type        = string
  description = "Service account the API pods run as"
  default     = "clinicflow-api"
}

variable "inference_profile_id" {
  type        = string
  description = "Cross-region inference profile the app calls, for example us.anthropic.claude-sonnet-5"
}

variable "model_id" {
  type        = string
  description = "Foundation model behind the profile, for example anthropic.claude-sonnet-5"
}

variable "model_regions" {
  type        = list(string)
  description = "Regions the inference profile may route to from this Region (GetInferenceProfile lists them)"
}

variable "hourly_output_token_alarm" {
  type        = number
  description = "Alarm when the assistant produces more output tokens than this in one hour"
  default     = 50000
}

variable "alarm_topic_arn" {
  type        = string
  description = "SNS topic for the cost alarm. Empty means the alarm notifies nobody"
  default     = ""
}
