output "sg_alb_id" { value = aws_security_group.alb.id }
output "sg_k3s_id" { value = aws_security_group.k3s.id }
output "sg_db_id" { value = aws_security_group.db.id }
output "secrets_arn" { value = aws_secretsmanager_secret.app.arn }
output "secrets_name" { value = aws_secretsmanager_secret.app.name }
output "sns_topic_arn" { value = aws_sns_topic.alerts.arn }
output "ssm_k3s_token" { value = aws_ssm_parameter.k3s_token.name }
output "ssm_secret_key" { value = aws_ssm_parameter.secret_key.name }
output "ssm_db_app_rw" { value = aws_ssm_parameter.db_app_rw.name }
output "k3s_token" {
  value     = random_password.k3s_token.result
  sensitive = true
}
output "db_app_rw_password" {
  value     = random_password.db_app_rw.result
  sensitive = true
}
output "secret_key" {
  value     = random_password.secret_key.result
  sensitive = true
}
