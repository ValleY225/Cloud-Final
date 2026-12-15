resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-sg-alb"
  description = "ALB: HTTP/HTTPS from internet"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name_prefix}-sg-alb" }
}

resource "aws_security_group" "k3s" {
  name        = "${var.name_prefix}-sg-k3s"
  description = "k3s nodes: ingress from ALB, full mesh within SG"
  vpc_id      = var.vpc_id

  # NodePort / Ingress from ALB only
  ingress {
    description     = "HTTP NodePort from ALB"
    from_port       = 30000
    to_port         = 32767
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  ingress {
    description     = "App NodePort 30080 from ALB"
    from_port       = 30080
    to_port         = 30080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  # Full traffic between k3s nodes
  ingress {
    description = "k3s mesh"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name_prefix}-sg-k3s" }
}

resource "aws_security_group" "db" {
  name        = "${var.name_prefix}-sg-db"
  description = "PostgreSQL from k3s and within db SG (replication)"
  vpc_id      = var.vpc_id

  ingress {
    description     = "Postgres from k3s"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.k3s.id]
  }

  ingress {
    description = "Postgres replication within db SG"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    self        = true
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name_prefix}-sg-db" }
}

# --- Secrets (no values in git) ---
resource "random_password" "db_admin" {
  length           = 20
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
  min_special      = 1
}

resource "random_password" "db_app_rw" {
  length           = 20
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
  min_special      = 1
}

resource "random_password" "db_app_ro" {
  length           = 20
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
  min_special      = 1
}

resource "random_password" "db_replicator" {
  length           = 20
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
  min_special      = 1
}

resource "random_password" "secret_key" {
  length  = 48
  special = false
}

resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

resource "aws_secretsmanager_secret" "app" {
  name                    = "${var.name_prefix}/app"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id
  secret_string = jsonencode({
    DB_ADMIN_PASSWORD      = random_password.db_admin.result
    DB_APP_RW_PASSWORD     = random_password.db_app_rw.result
    DB_APP_RO_PASSWORD     = random_password.db_app_ro.result
    DB_REPLICATOR_PASSWORD = random_password.db_replicator.result
    SECRET_KEY             = random_password.secret_key.result
    K3S_TOKEN              = random_password.k3s_token.result
  })
}

resource "aws_ssm_parameter" "k3s_token" {
  name  = "/${var.name_prefix}/k3s/token"
  type  = "SecureString"
  value = random_password.k3s_token.result
}

resource "aws_ssm_parameter" "secret_key" {
  name  = "/${var.name_prefix}/app/secret_key"
  type  = "SecureString"
  value = random_password.secret_key.result
}

resource "aws_ssm_parameter" "db_app_rw" {
  name  = "/${var.name_prefix}/db/app_rw_password"
  type  = "SecureString"
  value = random_password.db_app_rw.result
}

# Budget $40
resource "aws_budgets_budget" "monthly" {
  name         = "${var.name_prefix}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.notification_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.notification_email]
  }
}

# SNS for CloudWatch alarms
resource "aws_sns_topic" "alerts" {
  name = "${var.name_prefix}-alerts"
}

resource "aws_sns_topic_subscription" "alerts_email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.notification_email
}
