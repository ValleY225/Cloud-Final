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

resource "aws_iam_role" "db" {
  name               = "${var.name_prefix}-db-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "db_ssm" {
  role       = aws_iam_role.db.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "db_access" {
  name = "${var.name_prefix}-db-access"
  role = aws_iam_role.db.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "ssm:GetParameter",
          "ssm:GetParameters"
        ]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"]
        Resource = [var.bucket_arn, "${var.bucket_arn}/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["cloudwatch:PutMetricData", "logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_instance_profile" "db" {
  name = "${var.name_prefix}-db-profile"
  role = aws_iam_role.db.name
}

resource "aws_ebs_volume" "primary" {
  availability_zone = data.aws_subnet.db_a.availability_zone
  size              = 20
  type              = "gp3"
  encrypted         = true
  tags              = { Name = "${var.name_prefix}-pg-primary-data" }
}

resource "aws_ebs_volume" "replica" {
  availability_zone = data.aws_subnet.db_b.availability_zone
  size              = 20
  type              = "gp3"
  encrypted         = true
  tags              = { Name = "${var.name_prefix}-pg-replica-data" }
}

data "aws_subnet" "db_a" { id = var.db_subnet_ids[0] }
data "aws_subnet" "db_b" { id = var.db_subnet_ids[1] }

locals {
  common_userdata_header = <<-EOT
    #!/bin/bash
    set -euxo pipefail
    exec > >(tee /var/log/user-data.log) 2>&1
    dnf install -y postgresql15-server postgresql15 awscli jq amazon-cloudwatch-agent amazon-ssm-agent
    systemctl enable --now amazon-ssm-agent || true

    mkdir -p /var/lib/postgresql /etc/campus-secrets
    # Attach & mount data volume (device discovery)
    DATA_DEV=""
    for i in $(seq 1 30); do
      for d in /dev/nvme1n1 /dev/xvdf /dev/sdf; do
        if [ -b "$d" ]; then DATA_DEV="$d"; break 2; fi
      done
      sleep 5
    done
    if [ -n "$DATA_DEV" ]; then
      if ! blkid "$DATA_DEV"; then mkfs.xfs "$DATA_DEV"; fi
      UUID=$(blkid -s UUID -o value "$DATA_DEV")
      grep -q "$UUID" /etc/fstab || echo "UUID=$UUID /var/lib/postgresql xfs defaults,nofail 0 2" >> /etc/fstab
      mount -a || mount "$DATA_DEV" /var/lib/postgresql
    fi
    chown -R postgres:postgres /var/lib/postgresql || true
    SECRET_JSON=$(aws secretsmanager get-secret-value --secret-id "${var.secrets_name}" --region ${var.aws_region} --query SecretString --output text)
    echo "$SECRET_JSON" | jq -r '.DB_ADMIN_PASSWORD' > /etc/campus-secrets/admin_pw
    echo "$SECRET_JSON" | jq -r '.DB_APP_RW_PASSWORD' > /etc/campus-secrets/app_rw_pw
    echo "$SECRET_JSON" | jq -r '.DB_APP_RO_PASSWORD' > /etc/campus-secrets/app_ro_pw
    echo "$SECRET_JSON" | jq -r '.DB_REPLICATOR_PASSWORD' > /etc/campus-secrets/replicator_pw
    chmod 0400 /etc/campus-secrets/*
    chown root:root /etc/campus-secrets/*
    ADMIN_PW=$(cat /etc/campus-secrets/admin_pw)
    APP_RW_PW=$(cat /etc/campus-secrets/app_rw_pw)
    APP_RO_PW=$(cat /etc/campus-secrets/app_ro_pw)
    REPL_PW=$(cat /etc/campus-secrets/replicator_pw)
  EOT
}

resource "aws_instance" "primary" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = var.db_subnet_ids[0]
  vpc_security_group_ids = [var.sg_db_id]
  iam_instance_profile   = aws_iam_instance_profile.db.name
  # No SSH key — SSM only

  user_data = base64encode(<<-EOT
    ${local.common_userdata_header}
    PGDATA=/var/lib/postgresql/data
    mkdir -p "$PGDATA" /var/lib/pgsql
    chown -R postgres:postgres /var/lib/postgresql
    if [ ! -f "$PGDATA/PG_VERSION" ]; then
      sudo -u postgres initdb -D "$PGDATA"
    fi
    # systemd unit expects /var/lib/pgsql/data — use symlink to mounted volume
    rm -rf /var/lib/pgsql/data
    ln -sfn "$PGDATA" /var/lib/pgsql/data
    cat > "$PGDATA/pg_hba.conf" <<HBA
    local all all peer
    host all all 127.0.0.1/32 scram-sha-256
    host all all ::1/128 scram-sha-256
    host all all 10.68.0.0/16 scram-sha-256
    host replication replicator 10.68.0.0/16 scram-sha-256
    HBA
    grep -q "wal_level = replica" "$PGDATA/postgresql.conf" || cat >> "$PGDATA/postgresql.conf" <<CONF
    listen_addresses = '*'
    wal_level = replica
    max_wal_senders = 10
    hot_standby = on
    password_encryption = scram-sha-256
    CONF
    sed -i "s/^#listen_addresses.*/listen_addresses = '*'/" "$PGDATA/postgresql.conf" || true
    sed -i "s/^listen_addresses.*/listen_addresses = '*'/" "$PGDATA/postgresql.conf" || true
    chown postgres:postgres "$PGDATA/pg_hba.conf" "$PGDATA/postgresql.conf"
    systemctl enable postgresql
    systemctl restart postgresql || systemctl start postgresql
    sleep 5
    sudo -u postgres psql -c "ALTER USER postgres WITH PASSWORD '$ADMIN_PW';" || true
    sudo -u postgres psql <<SQL
    DO \$\$ BEGIN
      CREATE ROLE admin LOGIN PASSWORD '$ADMIN_PW' CREATEROLE;
    EXCEPTION WHEN duplicate_object THEN NULL; END \$\$;
    DO \$\$ BEGIN
      CREATE ROLE app_rw LOGIN PASSWORD '$APP_RW_PW' CONNECTION LIMIT 50;
    EXCEPTION WHEN duplicate_object THEN
      ALTER ROLE app_rw PASSWORD '$APP_RW_PW';
    END \$\$;
    DO \$\$ BEGIN
      CREATE ROLE app_ro LOGIN PASSWORD '$APP_RO_PW' CONNECTION LIMIT 10;
    EXCEPTION WHEN duplicate_object THEN
      ALTER ROLE app_ro PASSWORD '$APP_RO_PW';
    END \$\$;
    DO \$\$ BEGIN
      CREATE ROLE replicator LOGIN REPLICATION PASSWORD '$REPL_PW';
    EXCEPTION WHEN duplicate_object THEN
      ALTER ROLE replicator PASSWORD '$REPL_PW';
    END \$\$;
    SELECT 'CREATE DATABASE campus OWNER admin' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'campus')\gexec
    SQL
    sudo -u postgres psql -d campus <<SQL
    REVOKE ALL ON DATABASE campus FROM PUBLIC;
    GRANT CONNECT ON DATABASE campus TO admin, app_rw, app_ro;
    REVOKE CREATE ON SCHEMA public FROM PUBLIC;
    GRANT USAGE, CREATE ON SCHEMA public TO admin, app_rw;
    GRANT USAGE ON SCHEMA public TO app_ro;
    GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO app_rw;
    GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO app_rw;
    GRANT SELECT ON ALL TABLES IN SCHEMA public TO app_ro;
    ALTER DEFAULT PRIVILEGES FOR ROLE app_rw IN SCHEMA public GRANT SELECT ON TABLES TO app_ro;
    SQL
    # Logical backups every ${var.rpo_hours} hours → S3
    cat > /usr/local/bin/pg-backup-s3.sh <<'BACKUP'
    #!/bin/bash
    set -euo pipefail
    TS=$(date -u +%Y%m%dT%H%M%SZ)
    FILE="/tmp/campus-$TS.sql.gz"
    sudo -u postgres pg_dump campus | gzip > "$FILE"
    aws s3 cp "$FILE" "s3://${var.bucket_name}/db-backups/campus-$TS.sql.gz" --region ${var.aws_region}
    rm -f "$FILE"
    BACKUP
    chmod +x /usr/local/bin/pg-backup-s3.sh
    cat > /etc/systemd/system/pg-backup.service <<'SVC'
    [Unit]
    Description=PostgreSQL dump to S3
    [Service]
    Type=oneshot
    ExecStart=/usr/local/bin/pg-backup-s3.sh
    SVC
    cat > /etc/systemd/system/pg-backup.timer <<TIMER
    [Unit]
    Description=Run pg backup every ${var.rpo_hours}h
    [Timer]
    OnBootSec=10min
    OnUnitActiveSec=${var.rpo_hours}h
    Persistent=true
    [Install]
    WantedBy=timers.target
    TIMER
    systemctl daemon-reload
    systemctl enable --now pg-backup.timer
    /usr/local/bin/pg-backup-s3.sh || true
    echo "PRIMARY_READY" > /var/log/pg-bootstrap.status
  EOT
  )

  tags = {
    Name = "${var.name_prefix}-pg-primary"
    Role = "postgres-primary"
  }
}

resource "aws_volume_attachment" "primary" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.primary.id
  instance_id = aws_instance.primary.id
}

resource "aws_instance" "replica" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = var.db_subnet_ids[1]
  vpc_security_group_ids = [var.sg_db_id]
  iam_instance_profile   = aws_iam_instance_profile.db.name
  depends_on             = [aws_instance.primary]

  user_data = base64encode(<<-EOT
    ${local.common_userdata_header}
    PRIMARY_IP="${aws_instance.primary.private_ip}"
    # Wait for primary
    for i in $(seq 1 60); do
      if pg_isready -h "$PRIMARY_IP" -p 5432; then break; fi
      sleep 10
    done
    systemctl stop postgresql || true
    rm -rf /var/lib/postgresql/data/*
    export PGPASSWORD="$REPL_PW"
    until pg_basebackup -h "$PRIMARY_IP" -D /var/lib/postgresql/data -U replicator -Fp -Xs -P -R; do
      sleep 15
    done
    chown -R postgres:postgres /var/lib/postgresql/data
    systemctl enable postgresql
    systemctl start postgresql
    echo "REPLICA_READY" > /var/log/pg-bootstrap.status
  EOT
  )

  tags = {
    Name = "${var.name_prefix}-pg-replica"
    Role = "postgres-replica"
  }
}

resource "aws_volume_attachment" "replica" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.replica.id
  instance_id = aws_instance.replica.id
}

resource "aws_dlm_lifecycle_policy" "pg_data" {
  description        = "${var.name_prefix} PG data snapshots every ${var.rpo_hours}h"
  execution_role_arn = aws_iam_role.dlm.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]
    target_tags = {
      Name = "${var.name_prefix}-pg-primary-data"
    }
    schedule {
      name = "every-${var.rpo_hours}h"
      create_rule {
        interval      = var.rpo_hours
        interval_unit = "HOURS"
        times         = ["00:00"]
      }
      retain_rule {
        count = max(1, ceil(24 / var.rpo_hours) * var.backup_retention_days)
      }
      copy_tags = true
    }
  }
  tags = { Name = "${var.name_prefix}-dlm-pg" }
}

# Also snapshot replica volume
resource "aws_dlm_lifecycle_policy" "pg_replica_data" {
  description        = "${var.name_prefix} PG replica snapshots"
  execution_role_arn = aws_iam_role.dlm.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]
    target_tags = {
      Name = "${var.name_prefix}-pg-replica-data"
    }
    schedule {
      name = "every-${var.rpo_hours}h"
      create_rule {
        interval      = var.rpo_hours
        interval_unit = "HOURS"
        times         = ["02:00"]
      }
      retain_rule {
        count = max(1, ceil(24 / var.rpo_hours) * var.backup_retention_days)
      }
      copy_tags = true
    }
  }
}

resource "aws_iam_role" "dlm" {
  name = "${var.name_prefix}-dlm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "dlm.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "dlm" {
  role       = aws_iam_role.dlm.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}
