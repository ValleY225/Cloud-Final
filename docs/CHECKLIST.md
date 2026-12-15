# Verification checklist — CSS4005 Final (Research datasets)

Variant prefix: `ci-yerassyl-kaiypov-4069` · AWS account `018326345020` · Region `us-east-1`  
Notification email: `yerak3128@gmail.com` · **Do not run `terraform destroy`.**

**Live ALB:** https://ci-yerassyl-kaiypov-4069-alb-1975724848.us-east-1.elb.amazonaws.com  
(use `curl -k` — self-signed cert)

---

## Status summary

| Area | Status |
|------|--------|
| Local app | **Done** |
| Budget $40 + SNS wiring | **Done** (confirm mail in inbox) |
| Terraform Stage 1 (network/storage/security) | **Done** |
| Terraform Stage 2 (PostgreSQL) | **Mostly done** — replica stream + S3 dump need your verify |
| Terraform Stage 3 (k3s + ALB + app) | **Done** |
| CI/CD workflow in repo | **Done** — GitHub secret + first green run left |
| Monitoring alarms | **Done** — alert drill / Logs Insights left |
| Formal report / failure drills | **Report done** — destructive drills still deferred |

---

## Done

### Local app

- [x] `docker compose up --build` from `Cloud-Final`
- [x] `GET /healthz` → `{"status":"ok"}`
- [x] `GET /readyz` → ready with db + storage
- [x] `GET /metrics` exposes Prometheus metrics
- [x] `POST /api/admin/check-password` rejects weak / short (&lt;15) passwords
- [x] `POST /api/admin/check-password` accepts ≥15 chars with symbol
- [x] Home page shows `Research datasets` and owner `Yerassyl Kaiypov (4069)`  
  Evidence: [`screenshots/local-verify.txt`](screenshots/local-verify.txt)

### AWS Budget & cost

- [x] AWS Budget exists with $40 monthly cap
- [x] Budget notification subscribed to `yerak3128@gmail.com`  
  Evidence: [`screenshots/aws-budget.json`](screenshots/aws-budget.json)
- [x] SNS topic `ci-yerassyl-kaiypov-4069-alerts` subscribed to that email

### Terraform Stage 1 — network / storage / security

- [x] VPC `10.68.0.0/16` with 6 subnets (public/app/db × 2 AZs)
- [x] Single NAT Gateway in `10.68.1.0/24` (ADR-001)
- [x] SG chain: alb → k3s → db; no public SSH (EIC-only exception for ops)
- [x] DB NACL: 5432 from app+db CIDRs + ephemeral returns
- [x] S3 bucket `ci-yerassyl-kaiypov-4069-assets` (BPA, SSE, versioning, 7d lifecycle)
- [x] Secrets in Secrets Manager / SSM (not in git)
- [x] ECR repository with scan-on-push  
  Evidence: [`screenshots/terraform-outputs.json`](screenshots/terraform-outputs.json)

### Terraform Stage 2 — PostgreSQL (core)

- [x] Primary in AZ-a, replica EC2 in AZ-b, encrypted EBS under `/var/lib/postgresql`
- [x] DLM snapshot policies (4h / 7d retention) created
- [x] Roles created on primary: admin, app_rw, app_ro, replicator  
  Primary marked `PRIMARY_READY` via SSM after PGDATA fix

### Terraform Stage 3 — k3s + ALB + app

- [x] k3s server + ASG workers (min/desired 2, max 4, CPU target 60%)
- [x] ASG instance refresh completed (workers healthy on TG)
- [x] ALB HTTPS (self-signed ACM) + HTTP→HTTPS redirect
- [x] Target group health check `/readyz` — **3/3 targets healthy**
- [x] Deployment 2 replicas + HPA CPU 60%
- [x] App reachable: ALB `/readyz` → ready (db + storage)
- [x] Research dataset item created via API (`Climate Survey 2024`, id=1)  
  Evidence: [`screenshots/alb-live.txt`](screenshots/alb-live.txt), [`alb-readyz.json`](screenshots/alb-readyz.json), [`alb-home.html`](screenshots/alb-home.html)

### CI/CD & monitoring (in place)

- [x] `.github/workflows/deploy.yml`: lint, tests, password policy, gitleaks, tf validate, Trivy, ECR + deploy path
- [x] GitHub OIDC IAM role created (`ci-yerassyl-kaiypov-4069-gha-role`)
- [x] ≥4 CloudWatch alarms → SNS (CPU, 5xx, unhealthy hosts, DB status)

---

## Left for you

### Confirm / verify ops

- [x] Confirm SNS / Budget email in **yerak3128@gmail.com** (ALARM→OK screenshots in `gmail/` / report figs 10–13)
- [x] Streaming replication: replica `pg_is_in_recovery=t`, primary sees `streaming` client  
  Evidence: [`screenshots/drills/09-primary-stat-replication.json`](screenshots/drills/09-primary-stat-replication.json)
- [x] `pg_dump` → S3 `db-backups/` + 4h timer  
  Evidence: [`screenshots/drills/07-pg-backup-timer.json`](screenshots/drills/07-pg-backup-timer.json)
- [x] Pods across zones (labels + topologySpread)  
  Evidence: [`screenshots/drills/22-rollout-undo.json`](screenshots/drills/22-rollout-undo.json)
- [x] GitHub secret `AWS_ROLE_ARN` set; pushed `main` (CI re-run after workflow harden)

### Drills already captured (CLI evidence in `screenshots/drills/`)

- [x] DLM policies + EBS snapshot with timestamp
- [x] passwordcheck rejects short password; `app_ro` INSERT denied; `app_rw` DROP denied
- [x] Restore drill from S3 (~2s << RTO 4h)
- [x] 5432 not reachable from internet / via ALB:5432 timeout
- [x] `systemctl` / `ss` on DB + k3s nodes
- [x] Rolling update + `kubectl rollout undo` + history
- [x] CloudWatch dashboard resource + 4 alarms exist; log *groups* exist  
- [x] JSON app (+ sample PG) logs shipped to CloudWatch log groups  
  Evidence: [`screenshots/drills/26-pod-logs-ssm.json`](screenshots/drills/26-pod-logs-ssm.json), [`27-logs-insights-request-id.json`](screenshots/drills/27-logs-insights-request-id.json)
- [x] Spiky load: HPA rose to **~50%/60%**; replicas stayed at 2 (threshold not crossed long enough for scale-out)  
  Evidence: [`screenshots/drills/28-load-hpa.txt`](screenshots/drills/28-load-hpa.txt), [`30-load-after-cpu-patch.txt`](screenshots/drills/30-load-after-cpu-patch.txt)
- [x] Presigned URL: HTTP 200 then after 5s expiry **403 Request has expired**  
  Evidence: [`screenshots/drills/25-presigned-url.txt`](screenshots/drills/25-presigned-url.txt)
- [x] Alert email ALARM→OK from Gmail (report figs 10–13)
- [x] Logs Insights query by `request_id=drill-07ae12825d75`  
  Evidence: [`screenshots/drills/27-logs-insights-request-id.json`](screenshots/drills/27-logs-insights-request-id.json)
- [x] Pod self-heal (delete pod → replacement Running)  
  Evidence: [`screenshots/drills/29-pod-self-heal.json`](screenshots/drills/29-pod-self-heal.json)
- [ ] Zone-failure drill (destructive — deferred for live defence)
- [ ] DB failover drill (destructive — deferred for live defence)

### Report

- [x] Formal report: [`REPORT.md`](REPORT.md) + [`REPORT.pdf`](REPORT.pdf) (figures from your Opera/Gmail photos)
- [ ] Write-ups for zone / DB failover once drills run

### Keep until defence

- [ ] **Do not run `terraform destroy`** until you finish checking and the report
