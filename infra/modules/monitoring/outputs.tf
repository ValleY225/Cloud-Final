output "dashboard_name" { value = aws_cloudwatch_dashboard.main.dashboard_name }
output "alarm_names" {
  value = [
    aws_cloudwatch_metric_alarm.cpu_high.alarm_name,
    aws_cloudwatch_metric_alarm.alb_5xx.alarm_name,
    aws_cloudwatch_metric_alarm.unhealthy_hosts.alarm_name,
    aws_cloudwatch_metric_alarm.db_disk.alarm_name,
  ]
}
