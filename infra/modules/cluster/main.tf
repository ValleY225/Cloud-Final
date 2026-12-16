data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  # Non-minimal AL2023 (includes SSM agent). Avoid al2023-ami-minimal-*.
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-*-x86_64"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "k3s" {
  name               = "${var.name_prefix}-k3s-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "k3s_ssm" {
  role       = aws_iam_role.k3s.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "k3s_access" {
  name = "${var.name_prefix}-k3s-access"
  role = aws_iam_role.k3s.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "ssm:GetParameter",
          "ssm:GetParameters",
          "ecr:GetAuthorizationToken",
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage",
          "s3:GetObject",
          "s3:PutObject",
          "s3:ListBucket",
          "cloudwatch:PutMetricData",
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents",
          "elasticloadbalancing:RegisterTargets",
          "elasticloadbalancing:DeregisterTargets",
          "elasticloadbalancing:Describe*"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_instance_profile" "k3s" {
  name = "${var.name_prefix}-k3s-profile"
  role = aws_iam_role.k3s.name
}

# Self-signed TLS for ACM (ADR: browser warning expected)
resource "tls_private_key" "alb" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "alb" {
  private_key_pem = tls_private_key.alb.private_key_pem
  subject {
    common_name  = "${var.name_prefix}.local"
    organization = "CSS4005 Final"
  }
  validity_period_hours = 8760
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]
  dns_names             = ["${var.name_prefix}.local", "localhost"]
}

resource "aws_acm_certificate" "self_signed" {
  private_key      = tls_private_key.alb.private_key_pem
  certificate_body = tls_self_signed_cert.alb.cert_pem
}

resource "aws_lb" "app" {
  name               = substr("${var.name_prefix}-alb", 0, 32)
  internal           = false
  load_balancer_type = "application"
  security_groups    = [var.sg_alb_id]
  subnets            = var.public_subnet_ids
  tags               = { Name = "${var.name_prefix}-alb" }
}

resource "aws_lb_target_group" "app" {
  name        = substr("${var.name_prefix}-tg", 0, 32)
  port        = 30080
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  health_check {
    path                = "/readyz"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = { Name = "${var.name_prefix}-tg" }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.app.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate.self_signed.arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

resource "aws_lb_listener" "http_redirect" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_instance" "k3s_server" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.server_instance_type
  subnet_id              = var.app_subnet_ids[0]
  vpc_security_group_ids = [var.sg_k3s_id]
  iam_instance_profile   = aws_iam_instance_profile.k3s.name

  user_data = base64encode(<<-EOT
    #!/bin/bash
    set -euxo pipefail
    exec > >(tee /var/log/user-data.log) 2>&1
    dnf install -y awscli jq amazon-ssm-agent
    systemctl enable --now amazon-ssm-agent
    TOKEN=$(aws ssm get-parameter --name "${var.ssm_k3s_token}" --with-decryption --region ${var.aws_region} --query Parameter.Value --output text)
    curl -sfL https://get.k3s.io | K3S_TOKEN="$TOKEN" sh -s - server \
      --disable traefik \
      --write-kubeconfig-mode 644 \
      --tls-san $(hostname -I | awk '{print $1}')
    mkdir -p /opt/campus
    cat > /opt/campus/env.sh <<ENV
    export DB_HOST=${var.db_primary_ip}
    export BUCKET=${var.bucket_name}
    export ECR=${var.ecr_repository_url}
    export APP_NAME='${var.app_name}'
    export APP_OWNER='${var.app_owner}'
    ENV
    # Wait for Postgres then deploy app from ECR
    for i in $(seq 1 60); do
      if timeout 1 bash -c "cat < /dev/null > /dev/tcp/${var.db_primary_ip}/5432" 2>/dev/null; then break; fi
      sleep 10
    done
    SECRET_JSON=$(aws secretsmanager get-secret-value --secret-id ${var.name_prefix}/app --region ${var.aws_region} --query SecretString --output text)
    DB_PW=$(echo "$SECRET_JSON" | jq -r '.DB_APP_RW_PASSWORD')
    SECRET_KEY=$(echo "$SECRET_JSON" | jq -r '.SECRET_KEY')
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    aws ecr get-login-password --region ${var.aws_region} | k3s ctr images pull --user AWS:$(aws ecr get-login-password --region ${var.aws_region}) ${var.ecr_repository_url}:latest || true
    # Configure k3s to pull from ECR via node credentials (instance role)
    mkdir -p /etc/rancher/k3s
    cat > /tmp/ns.yaml <<'YAML'
    apiVersion: v1
    kind: Namespace
    metadata:
      name: campus
    YAML
    cat > /tmp/cm.yaml <<YAML
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: research-datasets
      namespace: campus
    data:
      APP_NAME: "${var.app_name}"
      APP_OWNER: "${var.app_owner}"
      STORAGE_BACKEND: "s3"
      BUCKET: "${var.bucket_name}"
      LOG_LEVEL: "INFO"
      LOG_FORMAT: "json"
      PASSWORD_MIN_LENGTH: "15"
      DB_URL: "postgresql+psycopg://app_rw:$${DB_PASSWORD}@${var.db_primary_ip}:5432/campus"
    YAML
    cat > /tmp/secret.yaml <<YAML
    apiVersion: v1
    kind: Secret
    metadata:
      name: research-datasets
      namespace: campus
    type: Opaque
    stringData:
      DB_PASSWORD: "$DB_PW"
      SECRET_KEY: "$SECRET_KEY"
    YAML
    cat > /tmp/deploy.yaml <<YAML
    apiVersion: apps/v1
    kind: Deployment
    metadata:
      name: research-datasets
      namespace: campus
    spec:
      replicas: 2
      selector:
        matchLabels:
          app: research-datasets
      template:
        metadata:
          labels:
            app: research-datasets
        spec:
          securityContext:
            runAsNonRoot: true
            runAsUser: 10001
            fsGroup: 10001
          containers:
            - name: app
              image: ${var.ecr_repository_url}:latest
              imagePullPolicy: Always
              ports:
                - containerPort: 8000
                  name: http
              envFrom:
                - configMapRef:
                    name: research-datasets
              env:
                - name: DB_PASSWORD_FILE
                  value: /secrets/DB_PASSWORD
                - name: SECRET_KEY_FILE
                  value: /secrets/SECRET_KEY
              volumeMounts:
                - name: secrets
                  mountPath: /secrets
                  readOnly: true
              resources:
                requests:
                  cpu: "100m"
                  memory: "128Mi"
                limits:
                  cpu: "500m"
                  memory: "512Mi"
              livenessProbe:
                httpGet:
                  path: /healthz
                  port: http
                initialDelaySeconds: 15
                periodSeconds: 15
              readinessProbe:
                httpGet:
                  path: /readyz
                  port: http
                initialDelaySeconds: 10
                periodSeconds: 10
          volumes:
            - name: secrets
              secret:
                secretName: research-datasets
                defaultMode: 0400
    ---
    apiVersion: v1
    kind: Service
    metadata:
      name: research-datasets
      namespace: campus
    spec:
      type: NodePort
      selector:
        app: research-datasets
      ports:
        - name: http
          port: 80
          targetPort: http
          nodePort: 30080
    ---
    apiVersion: autoscaling/v2
    kind: HorizontalPodAutoscaler
    metadata:
      name: research-datasets
      namespace: campus
    spec:
      scaleTargetRef:
        apiVersion: apps/v1
        kind: Deployment
        name: research-datasets
      minReplicas: 2
      maxReplicas: 6
      metrics:
        - type: Resource
          resource:
            name: cpu
            target:
              type: Utilization
              averageUtilization: ${var.hpa_cpu_target}
    YAML
    kubectl apply -f /tmp/ns.yaml
    kubectl apply -f /tmp/cm.yaml
    kubectl apply -f /tmp/secret.yaml
    kubectl apply -f /tmp/deploy.yaml
    kubectl -n campus rollout status deployment/research-datasets --timeout=300s || true
    echo "K3S_SERVER_READY" > /var/log/k3s-bootstrap.status
  EOT
  )

  tags = {
    Name = "${var.name_prefix}-k3s-server"
    Role = "k3s-server"
  }
}

resource "aws_lb_target_group_attachment" "server" {
  target_group_arn = aws_lb_target_group.app.arn
  target_id        = aws_instance.k3s_server.id
  port             = 30080
}

resource "aws_launch_template" "k3s_worker" {
  name_prefix   = "${var.name_prefix}-k3s-worker-"
  image_id      = data.aws_ami.al2023.id
  instance_type = var.worker_instance_type

  iam_instance_profile {
    name = aws_iam_instance_profile.k3s.name
  }

  vpc_security_group_ids = [var.sg_k3s_id]

  user_data = base64encode(<<-EOT
    #!/bin/bash
    set -euxo pipefail
    exec > >(tee /var/log/user-data.log) 2>&1
    dnf install -y awscli jq amazon-ssm-agent
    systemctl enable --now amazon-ssm-agent
    TOKEN=$(aws ssm get-parameter --name "${var.ssm_k3s_token}" --with-decryption --region ${var.aws_region} --query Parameter.Value --output text)
    SERVER_IP="${aws_instance.k3s_server.private_ip}"
    for i in $(seq 1 60); do
      if curl -sk https://$SERVER_IP:6443 >/dev/null 2>&1; then break; fi
      sleep 10
    done
    curl -sfL https://get.k3s.io | K3S_URL="https://$SERVER_IP:6443" K3S_TOKEN="$TOKEN" sh -s - agent
    echo "K3S_AGENT_READY" > /var/log/k3s-bootstrap.status
  EOT
  )

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.name_prefix}-k3s-worker"
      Role = "k3s-worker"
    }
  }
}

resource "aws_autoscaling_group" "k3s_workers" {
  name                = "${var.name_prefix}-k3s-workers"
  min_size            = var.worker_min
  desired_capacity    = var.worker_desired
  max_size            = var.worker_max
  vpc_zone_identifier = var.app_subnet_ids
  health_check_type   = "EC2"

  launch_template {
    id      = aws_launch_template.k3s_worker.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${var.name_prefix}-k3s-worker"
    propagate_at_launch = true
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Register workers with TG via ASG attachment
resource "aws_autoscaling_attachment" "workers_tg" {
  autoscaling_group_name = aws_autoscaling_group.k3s_workers.name
  lb_target_group_arn    = aws_lb_target_group.app.arn
}

resource "aws_autoscaling_policy" "cpu_target" {
  name                   = "${var.name_prefix}-k3s-cpu-tt"
  autoscaling_group_name = aws_autoscaling_group.k3s_workers.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.hpa_cpu_target
  }
}

# GitHub Actions OIDC
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  # Include current + legacy GitHub Actions OIDC CA thumbprints
  thumbprint_list = [
    "6938fd4d98bab031d840452a8f4a29f5e4e6e8c3",
    "1c58aeb5c5c63dfdab68ba1705b578e4e7d6d2d8",
  ]
}

locals {
  # GitHub's OIDC subject includes immutable owner and repository ids:
  # repo:OWNER@OWNER_ID/REPO@REPO_ID:ref:refs/heads/main
  github_oidc_sub = "repo:${split("/", var.github_org_repo)[0]}@${var.github_owner_id}/${split("/", var.github_org_repo)[1]}@${var.github_repo_id}"
}

resource "aws_iam_role" "github_actions" {
  name = "${var.name_prefix}-gha-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = aws_iam_openid_connect_provider.github.arn
      }
      Action = [
        "sts:AssumeRoleWithWebIdentity",
        "sts:TagSession",
      ]
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
        }
        StringLike = {
          "token.actions.githubusercontent.com:sub" = [
            "${local.github_oidc_sub}:ref:refs/heads/main",
            "${local.github_oidc_sub}:ref:refs/tags/*",
            "${local.github_oidc_sub}:pull_request",
          ]
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github_actions" {
  name = "${var.name_prefix}-gha-policy"
  role = aws_iam_role.github_actions.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ecr:GetAuthorizationToken",
          "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer",
          "ecr:BatchGetImage",
          "ecr:PutImage",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:DescribeRepositories"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ssm:SendCommand",
          "ssm:GetCommandInvocation",
          "ssm:GetParameter",
          "ec2:DescribeInstances",
          "secretsmanager:GetSecretValue"
        ]
        Resource = "*"
      }
    ]
  })
}
