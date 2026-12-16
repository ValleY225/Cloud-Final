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

cat > "$TMP/secret.yaml" <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: research-datasets
  namespace: campus
type: Opaque
stringData:
  DB_PASSWORD: $(printf '%s' "$DB_PW" | sed 's/"/\\"/g')
  SECRET_KEY: $(printf '%s' "$SECRET_KEY" | sed 's/"/\\"/g')
EOF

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
aws ssm wait command-executed --region "$REGION" --command-id "$CMD_ID" --instance-id "$SERVER_ID" || true
aws ssm get-command-invocation --region "$REGION" --command-id "$CMD_ID" --instance-id "$SERVER_ID" \
  --query '{Status:Status,Out:StandardOutputContent,Err:StandardErrorContent}' --output json
STATUS=$(aws ssm get-command-invocation --region "$REGION" --command-id "$CMD_ID" --instance-id "$SERVER_ID" --query Status --output text)
test "$STATUS" = "Success"
