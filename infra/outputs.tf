output "vpc_id" { value = module.network.vpc_id }
output "bucket_name" { value = module.storage.bucket_name }
output "ecr_repository_url" { value = module.storage.ecr_repository_url }
output "alb_dns_name" { value = module.cluster.alb_dns_name }
output "alb_url" { value = "https://${module.cluster.alb_dns_name}" }
output "db_primary_private_ip" { value = module.database.primary_private_ip }
output "db_replica_private_ip" { value = module.database.replica_private_ip }
output "k3s_server_id" { value = module.cluster.k3s_server_id }
output "k3s_server_private_ip" { value = module.cluster.k3s_server_private_ip }
output "github_actions_role_arn" { value = module.cluster.oidc_role_arn }
output "sns_topic_arn" { value = module.security.sns_topic_arn }
output "dashboard_name" { value = module.monitoring.dashboard_name }
output "alarm_names" { value = module.monitoring.alarm_names }
output "secrets_name" {
  value     = module.security.secrets_name
  sensitive = true
}
