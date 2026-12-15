#!/bin/bash
set -euxo pipefail
journalctl -u postgresql -n 30 --no-pager || true
systemctl stop postgresql || true
rm -rf /var/lib/pgsql/data
mkdir -p /var/lib/pgsql
ln -sfn /var/lib/postgresql/data /var/lib/pgsql/data
chown -R postgres:postgres /var/lib/postgresql
cat > /var/lib/postgresql/data/pg_hba.conf <<'HBA'
local all all peer
host all all 127.0.0.1/32 scram-sha-256
host all all ::1/128 scram-sha-256
host all all 10.68.0.0/16 scram-sha-256
host replication replicator 10.68.0.0/16 scram-sha-256
HBA
sed -i "s/^#listen_addresses.*/listen_addresses = '*'/" /var/lib/postgresql/data/postgresql.conf || true
sed -i "s/^listen_addresses.*/listen_addresses = '*'/" /var/lib/postgresql/data/postgresql.conf || true
grep -q "^listen_addresses" /var/lib/postgresql/data/postgresql.conf || echo "listen_addresses = '*'" >> /var/lib/postgresql/data/postgresql.conf
grep -q "wal_level = replica" /var/lib/postgresql/data/postgresql.conf || cat >> /var/lib/postgresql/data/postgresql.conf <<'CONF'
wal_level = replica
max_wal_senders = 10
hot_standby = on
password_encryption = scram-sha-256
CONF
chown postgres:postgres /var/lib/postgresql/data/pg_hba.conf /var/lib/postgresql/data/postgresql.conf
systemctl start postgresql
sleep 3
systemctl is-active postgresql
ss -lntp | grep 5432 || true
ADMIN_PW=$(cat /etc/campus-secrets/admin_pw)
APP_RW_PW=$(cat /etc/campus-secrets/app_rw_pw)
APP_RO_PW=$(cat /etc/campus-secrets/app_ro_pw)
REPL_PW=$(cat /etc/campus-secrets/replicator_pw)
sudo -u postgres psql -c "ALTER USER postgres WITH PASSWORD '$ADMIN_PW';" || true
sudo -u postgres psql <<SQL
DO \$\$ BEGIN CREATE ROLE admin LOGIN PASSWORD '$ADMIN_PW' CREATEROLE; EXCEPTION WHEN duplicate_object THEN NULL; END \$\$;
DO \$\$ BEGIN CREATE ROLE app_rw LOGIN PASSWORD '$APP_RW_PW' CONNECTION LIMIT 50; EXCEPTION WHEN duplicate_object THEN ALTER ROLE app_rw PASSWORD '$APP_RW_PW'; END \$\$;
DO \$\$ BEGIN CREATE ROLE app_ro LOGIN PASSWORD '$APP_RO_PW' CONNECTION LIMIT 10; EXCEPTION WHEN duplicate_object THEN ALTER ROLE app_ro PASSWORD '$APP_RO_PW'; END \$\$;
DO \$\$ BEGIN CREATE ROLE replicator LOGIN REPLICATION PASSWORD '$REPL_PW'; EXCEPTION WHEN duplicate_object THEN ALTER ROLE replicator PASSWORD '$REPL_PW'; END \$\$;
SELECT 'CREATE DATABASE campus OWNER admin' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'campus')\gexec
SQL
sudo -u postgres psql -d campus -c "GRANT CONNECT ON DATABASE campus TO admin, app_rw, app_ro; GRANT USAGE, CREATE ON SCHEMA public TO admin, app_rw; GRANT USAGE ON SCHEMA public TO app_ro;"
echo PRIMARY_READY > /var/log/pg-bootstrap.status
cat /var/log/pg-bootstrap.status
