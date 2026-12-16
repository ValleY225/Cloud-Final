#!/usr/bin/env bash
# Deploy app manifests onto the k3s server via AWS SSM.
# Usage: IMAGE=<ecr/repo:tag> ./deploy/scripts/deploy-to-k3s.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PREFIX="${NAME_PREFIX:-ci-yerassyl-kaiypov-4069}"
REGION="${AWS_REGION:-us-east-1}"
IMAGE="${IMAGE:?IMAGE is required}"

SERVER_ID=$(aws ec2 describe-instances \
  --region "$REGION" \
  --filters "Name=tag:Name,Values=${PREFIX}-k3s-server" "Name=instance-state-name,Values=running" \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)

DB_IP=$(aws ec2 describe-instances \
  --region "$REGION" \
  --filters "Name=tag:Name,Values=${PREFIX}-pg-primary" "Name=instance-state-name,Values=running" \
  --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text)

SECRET_JSON=$(aws secretsmanager get-secret-value \
  --secret-id "${PREFIX}/app" --region "$REGION" --query SecretString --output text)
DB_PW=$(echo "$SECRET_JSON" | jq -r '.DB_APP_RW_PASSWORD')
SECRET_KEY=$(echo "$SECRET_JSON" | jq -r '.SECRET_KEY')

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cp "$ROOT/deploy/k8s/"*.yaml "$TMP/"
sed -i.bak "s|IMAGE_PLACEHOLDER|${IMAGE}|g" "$TMP/deployment.yaml"
sed -i.bak "s|DB_PRIMARY_IP|${DB_IP}|g" "$TMP/configmap.yaml"

# Passwords can contain :, #, $, and quotes. Write Kubernetes data:
# fields as base64 so the shell and YAML cannot rewrite the value.
export DB_PW SECRET_KEY TMP
python3 - <<'PY'
import base64
import os
from pathlib import Path

def b64(name: str) -> str:
    return base64.b64encode(os.environ[name].encode()).decode()

Path(os.environ["TMP"], "secret.yaml").write_text(
    "apiVersion: v1\n"
    "kind: Secret\n"
    "metadata:\n"
    "  name: research-datasets\n"
    "  namespace: campus\n"
    "type: Opaque\n"
    "data:\n"
    f"  DB_PASSWORD: {b64('DB_PW')}\n"
    f"  SECRET_KEY: {b64('SECRET_KEY')}\n",
    encoding="utf-8",
)
PY
unset DB_PW SECRET_KEY

# ECR tokens last 12 hours. The nodes have no registry credential helper,
# so each deploy refreshes a pull secret the pods can use.
ECR_PW=$(aws ecr get-login-password --region "$REGION")
REGISTRY_HOST="${IMAGE%%/*}"
DOCKERCFG=$(jq -n --arg host "$REGISTRY_HOST" --arg pw "$ECR_PW" \
  '{auths: {($host): {username: "AWS", password: $pw, auth: ("AWS:" + $pw | @base64)}}}')
DOCKERCFG_B64=$(printf '%s' "$DOCKERCFG" | base64 -w0 2>/dev/null || printf '%s' "$DOCKERCFG" | base64 | tr -d '\n')
cat > "$TMP/ecr-secret.yaml" <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: ecr-pull
  namespace: campus
type: kubernetes.io/dockerconfigjson
data:
  .dockerconfigjson: ${DOCKERCFG_B64}
EOF
unset ECR_PW DOCKERCFG DOCKERCFG_B64

# Pack and send via SSM
ARCHIVE="$TMP/manifests.tgz"
tar -C "$TMP" -czf "$ARCHIVE" namespace.yaml configmap.yaml secret.yaml ecr-secret.yaml deployment.yaml

B64=$(base64 -w0 "$ARCHIVE" 2>/dev/null || base64 "$ARCHIVE" | tr -d '\n')

CMD_ID=$(aws ssm send-command \
  --region "$REGION" \
  --instance-ids "$SERVER_ID" \
  --document-name "AWS-RunShellScript" \
  --parameters "commands=[
    \"set -euo pipefail\",
    \"echo $B64 | base64 -d > /tmp/manifests.tgz\",
    \"mkdir -p /tmp/campus-deploy && tar -xzf /tmp/manifests.tgz -C /tmp/campus-deploy\",
    \"export KUBECONFIG=/etc/rancher/k3s/k3s.yaml\",
    \"k3s kubectl apply -f /tmp/campus-deploy/namespace.yaml\",
    \"k3s kubectl apply -f /tmp/campus-deploy/configmap.yaml\",
    \"k3s kubectl apply -f /tmp/campus-deploy/secret.yaml\",
    \"k3s kubectl apply -f /tmp/campus-deploy/ecr-secret.yaml\",
    \"k3s kubectl apply -f /tmp/campus-deploy/deployment.yaml\",
    \"k3s kubectl -n campus rollout status deployment/research-datasets --timeout=300s\"
  ]" \
  --query 'Command.CommandId' --output text)

echo "SSM CommandId=$CMD_ID on $SERVER_ID"
STATUS="Pending"
for _ in $(seq 1 60); do
  STATUS=$(aws ssm get-command-invocation --region "$REGION" --command-id "$CMD_ID" --instance-id "$SERVER_ID" --query Status --output text 2>/dev/null || echo "Pending")
  case "$STATUS" in
    Pending|InProgress|Delayed) sleep 10 ;;
    *) break ;;
  esac
done
aws ssm get-command-invocation --region "$REGION" --command-id "$CMD_ID" --instance-id "$SERVER_ID" \
  --query '{Status:Status,Out:StandardOutputContent,Err:StandardErrorContent}' --output json
test "$STATUS" = "Success"
