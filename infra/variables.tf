variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "name_prefix" {
  type    = string
  default = "ci-yerassyl-kaiypov-4069"
}

variable "app_name" {
  type    = string
  default = "Research datasets"
}

variable "app_owner" {
  type    = string
  default = "Yerassyl Kaiypov (4069)"
}

variable "vpc_cidr" {
  type    = string
  default = "10.68.0.0/16"
}

variable "azs" {
  type    = list(string)
  default = ["us-east-1a", "us-east-1b"]
}

variable "public_subnet_cidrs" {
  type    = list(string)
  default = ["10.68.1.0/24", "10.68.2.0/24"]
}

variable "app_subnet_cidrs" {
  type    = list(string)
  default = ["10.68.11.0/24", "10.68.12.0/24"]
}

variable "db_subnet_cidrs" {
  type    = list(string)
  default = ["10.68.21.0/24", "10.68.22.0/24"]
}

variable "notification_email" {
  type        = string
  description = "Email for AWS Budget and SNS alerts"
}

variable "monthly_budget_usd" {
  type    = number
  default = 40
}

variable "password_min_length" {
  type    = number
  default = 15
}

variable "hpa_cpu_target" {
  type    = number
  default = 60
}

variable "alarm_cpu_threshold" {
  type    = number
  default = 60
}

variable "alarm_5xx_per_minute" {
  type    = number
  default = 20
}

variable "backup_retention_days" {
  type    = number
  default = 7
}

variable "rpo_hours" {
  type    = number
  default = 4
}

variable "db_instance_type" {
  type    = string
  default = "t3.micro"
}

variable "k3s_server_instance_type" {
  type    = string
  default = "t3.small"
}

variable "k3s_worker_instance_type" {
  type    = string
  default = "t3.small"
}

variable "k3s_worker_min" {
  type    = number
  default = 2
}

variable "k3s_worker_desired" {
  type    = number
  default = 2
}

variable "k3s_worker_max" {
  type    = number
  default = 4
}

variable "github_org_repo" {
  type        = string
  description = "GitHub org/repo for OIDC (e.g. ValleY225/Cloud-Final)"
  default     = "ValleY225/Cloud-Final"
}

variable "github_owner_id" {
  type        = string
  description = "GitHub user/org numeric id. Included in the OIDC sub claim."
  default     = "196594583"
}

variable "github_repo_id" {
  type        = string
  description = "GitHub repository numeric id. Included in the OIDC sub claim."
  default     = "1497482195"
}
