module "network" {
  source = "../../modules/network"

  name                = "clinicflow-dev"
  vpc_cidr            = "10.0.0.0/16"
  azs                 = ["us-east-1a", "us-east-1b"]
  public_subnet_cidrs = ["10.0.0.0/24", "10.0.1.0/24"]
  data_subnet_cidrs   = ["10.0.10.0/24", "10.0.11.0/24"]
}
module "security" {
  source = "../../modules/security"

  name                = "clinicflow-dev"
  environment         = "dev"
  master_secret_arn   = module.database.master_secret_arn
  audit_table_arn     = module.audit_table.table_arn
  reminders_queue_arn = module.messaging.queue_arn
  sender_identity_arn = module.messaging.sender_identity_arn
  schedule_group_name = module.messaging.schedule_group_name
  scheduler_role_arn  = module.messaging.scheduler_role_arn
  sender_email        = var.reminder_sender_email
}
module "compute_k3s" {
  source = "../../modules/compute-k3s"

  name                  = "clinicflow-dev"
  vpc_id                = module.network.vpc_id
  subnet_id             = module.network.public_subnet_ids[0]
  instance_profile_name = module.security.k3s_instance_profile_name
  instance_type         = "t3.medium"
  architecture          = "x86_64"
  root_volume_gb        = 20
  k3s_version           = "v1.35.5+k3s1"
  argocd_version        = "v3.6.1"
  gitops_raw_url        = "https://raw.githubusercontent.com/Apoor-Tyagi/clinicflow-gitops/main"
  db_host               = module.database.address
  db_master_secret_arn  = module.database.master_secret_arn
  app_raw_url           = "https://raw.githubusercontent.com/Apoor-Tyagi/clinicflow-app/main"
  queue_url             = module.messaging.queue_url
  sender_email          = var.reminder_sender_email
  audit_table_name      = module.audit_table.table_name
  queue_arn             = module.messaging.queue_arn
  schedule_group_name   = module.messaging.schedule_group_name
  scheduler_role_arn    = module.messaging.scheduler_role_arn

  service_account_issuer = module.pod_identity.issuer_url
  oidc_bucket            = module.pod_identity.bucket_name
}

# Pod identity and the front desk assistant's access to one Bedrock model (ADR 0018)
module "pod_identity" {
  source = "../../modules/pod-identity"

  name           = "clinicflow-dev"
  node_role_name = module.security.k3s_role_name
}

module "assistant_access" {
  source = "../../modules/assistant-access"

  name                      = "clinicflow-dev"
  oidc_provider_arn         = module.pod_identity.oidc_provider_arn
  issuer_host               = module.pod_identity.issuer_host
  namespace                 = "clinicflow-dev"
  service_account           = "clinicflow-api"
  inference_profile_id      = var.assistant_inference_profile_id
  model_id                  = var.assistant_model_id
  model_regions             = var.assistant_model_regions
  hourly_output_token_alarm = 50000
  alarm_topic_arn           = module.messaging.alerts_topic_arn
}
module "audit_table" {
  source = "../../modules/data-dynamodb"

  name                = "clinicflow-dev-audit"
  kms_key_arn         = module.security.kms_key_arn
  deletion_protection = false
}
module "database" {
  source = "../../modules/data-rds"

  name                      = "clinicflow-dev"
  vpc_id                    = module.network.vpc_id
  subnet_ids                = module.network.data_subnet_ids
  allowed_security_group_id = module.compute_k3s.security_group_id
  kms_key_arn               = module.security.kms_key_arn
  engine_version            = "17.11"
  parameter_group_family    = "postgres17"
  instance_class            = "db.t4g.micro"
  allocated_storage_gb      = 20
  backup_retention_days     = 1
  multi_az                  = false
  deletion_protection       = false
}

module "messaging" {
  source = "../../modules/messaging"

  name                       = "clinicflow-dev"
  kms_key_arn                = module.security.kms_key_arn
  sender_email               = var.reminder_sender_email
  max_receive_count          = 3
  visibility_timeout_seconds = 60
  alarm_email                = var.alarm_email
}

module "backup" {
  source = "../../modules/backup"

  name                    = "clinicflow-dev"
  kms_key_arn             = module.security.kms_key_arn
  db_arn                  = module.database.instance_arn
  destination_vault_arn   = var.dr_backup_vault_arn
  destination_kms_key_arn = var.dr_kms_key_arn
}
