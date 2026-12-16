module "network" {
  source              = "./modules/network"
  name_prefix         = var.name_prefix
  vpc_cidr            = var.vpc_cidr
  azs                 = var.azs
  public_subnet_cidrs = var.public_subnet_cidrs
  app_subnet_cidrs    = var.app_subnet_cidrs
  db_subnet_cidrs     = var.db_subnet_cidrs
  aws_region          = var.aws_region
}

module "security" {
  source             = "./modules/security"
  name_prefix        = var.name_prefix
  vpc_id             = module.network.vpc_id
  notification_email = var.notification_email
  monthly_budget_usd = var.monthly_budget_usd
}

module "storage" {
  source                = "./modules/storage"
  name_prefix           = var.name_prefix
  backup_retention_days = var.backup_retention_days
}

module "database" {
  source                = "./modules/database"
  name_prefix           = var.name_prefix
  vpc_id                = module.network.vpc_id
  db_subnet_ids         = module.network.db_subnet_ids
  sg_db_id              = module.security.sg_db_id
  instance_type         = var.db_instance_type
  secrets_arn           = module.security.secrets_arn
  secrets_name          = module.security.secrets_name
  bucket_name           = module.storage.bucket_name
  bucket_arn            = module.storage.bucket_arn
  rpo_hours             = var.rpo_hours
  backup_retention_days = var.backup_retention_days
  aws_region            = var.aws_region
  password_min_length   = var.password_min_length
}

module "cluster" {
  source               = "./modules/cluster"
  name_prefix          = var.name_prefix
  vpc_id               = module.network.vpc_id
  public_subnet_ids    = module.network.public_subnet_ids
  app_subnet_ids       = module.network.app_subnet_ids
  sg_alb_id            = module.security.sg_alb_id
  sg_k3s_id            = module.security.sg_k3s_id
  secrets_name         = module.security.secrets_name
  ssm_k3s_token        = module.security.ssm_k3s_token
  server_instance_type = var.k3s_server_instance_type
  worker_instance_type = var.k3s_worker_instance_type
  worker_min           = var.k3s_worker_min
  worker_desired       = var.k3s_worker_desired
  worker_max           = var.k3s_worker_max
  hpa_cpu_target       = var.hpa_cpu_target
  aws_region           = var.aws_region
  bucket_name          = module.storage.bucket_name
  db_primary_ip        = module.database.primary_private_ip
  ecr_repository_url   = module.storage.ecr_repository_url
  app_name             = var.app_name
  app_owner            = var.app_owner
  github_org_repo      = var.github_org_repo
  github_owner_id      = var.github_owner_id
  github_repo_id       = var.github_repo_id
}

module "monitoring" {
  source                 = "./modules/monitoring"
  name_prefix            = var.name_prefix
  aws_region             = var.aws_region
  sns_topic_arn          = module.security.sns_topic_arn
  alb_arn_suffix         = trimprefix(module.cluster.alb_arn, "arn:aws:elasticloadbalancing:${var.aws_region}:${data.aws_caller_identity.current.account_id}:loadbalancer/")
  tg_arn_suffix          = trimprefix(module.cluster.target_group_arn, "arn:aws:elasticloadbalancing:${var.aws_region}:${data.aws_caller_identity.current.account_id}:")
  asg_name               = module.cluster.worker_asg_name
  db_primary_instance_id = module.database.primary_instance_id
  db_replica_instance_id = module.database.replica_instance_id
  alarm_cpu_threshold    = var.alarm_cpu_threshold
  alarm_5xx_per_minute   = var.alarm_5xx_per_minute
}

data "aws_caller_identity" "current" {}
