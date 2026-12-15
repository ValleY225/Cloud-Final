#!/bin/bash
set -euxo pipefail
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
REGION=us-east-1
PREFIX=ci-yerassyl-kaiypov-4069
ECR=018326345020.dkr.ecr.us-east-1.amazonaws.com/${PREFIX}-app
DB_IP=$(aws ec2 describe-instances --region "$REGION" --filters "Name=tag:Name,Values=${PREFIX}-pg-primary" "Name=instance-state-name,Values=running" --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text)
SECRET_JSON=$(aws secretsmanager get-secret-value --secret-id "${PREFIX}/app" --region "$REGION" --query SecretString --output text)
DB_PW=$(echo "$SECRET_JSON" | jq -r '.DB_APP_RW_PASSWORD')
SECRET_KEY=$(echo "$SECRET_JSON" | jq -r '.SECRET_KEY')
# ECR pull secret for k3s
PASS=$(aws ecr get-login-password --region "$REGION")
kubectl -n campus create secret docker-registry ecr-creds \
  --docker-server=018326345020.dkr.ecr.us-east-1.amazonaws.com \
  --docker-username=AWS \
  --docker-password="$PASS" \
  --dry-run=client -o yaml | kubectl apply -f - || true
kubectl apply -f - <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: campus
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: research-datasets
  namespace: campus
data:
  APP_NAME: "Research datasets"
  APP_OWNER: "Yerassyl Kaiypov (4069)"
  STORAGE_BACKEND: "s3"
  BUCKET: "${PREFIX}-assets"
  LOG_LEVEL: "INFO"
  LOG_FORMAT: "json"
  PASSWORD_MIN_LENGTH: "15"
  DB_URL: "postgresql+psycopg://app_rw:\${DB_PASSWORD}@${DB_IP}:5432/campus"
---
apiVersion: v1
kind: Secret
metadata:
  name: research-datasets
  namespace: campus
type: Opaque
stringData:
  DB_PASSWORD: "${DB_PW}"
  SECRET_KEY: "${SECRET_KEY}"
---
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
      imagePullSecrets:
        - name: ecr-creds
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        fsGroup: 10001
      containers:
        - name: app
          image: ${ECR}:latest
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
          averageUtilization: 60
YAML
kubectl -n campus rollout status deployment/research-datasets --timeout=300s
kubectl -n campus get pods,svc
