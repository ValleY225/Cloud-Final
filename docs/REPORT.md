# CSS4005 Final Project Report

**Research datasets** — AWS track (own account)

Every claim below is backed by a screenshot under `screenshots/report-figures/`, a drill log under `screenshots/drills/`, or a file path in the public repo. Resource names use prefix `ci-yerassyl-kaiypov-4069`.

---

## 0. Cover

| Field | Value |
| --- | --- |
| Student | Yerassyl Kaiypov, **4069** |
| Course / stream | CSS4005 |
| Track | **AWS** (own account `018326345020`) |
| Region / zones | `us-east-1` · `us-east-1a`, `us-east-1b` |
| Repository | https://github.com/ValleY225/Cloud-Final |
| Demo video | n/a — platform left running (no teardown) |
| Notification email | `yerak3128@gmail.com` |
| Submission date | 2026-12-15 |
| Live ALB | https://ci-yerassyl-kaiypov-4069-alb-1975724848.us-east-1.elb.amazonaws.com |

**Figure 1 — Live app home (ALB)**

![App home](screenshots/report-figures/fig-01-app-home.png)

Home page shows theme **Research datasets**, owner **Yerassyl Kaiypov (4069)**, served by a k3s pod (`research-datasets-…`).

---

## 1. Variant applied

Values from the personal lab extract (`docs/_lab_extract.txt`). Applied in `Cloud-Final/infra/terraform.tfvars` and app defaults.

| Field | My value | Where applied |
| --- | --- | --- |
| theme | Research datasets (catalog items = research datasets) | `APP_NAME`, home copy, `infra/terraform.tfvars` `app_name` |
| resource_prefix | `ci-yerassyl-kaiypov-4069` | all AWS names/tags, ECR, S3, alarms, ASG |
| vpc_cidr | `10.68.0.0/16` | `infra/modules/network`, tfvars |
| traffic_pattern | spiky | HPA 60% CPU, ASG workers min2/max4, CPU target tracking |
| rpo | 4 h | DLM every 4h + `pg-backup.timer` → S3 `db-backups/` |
| rto | 4 h | restore drill **2 s** ≪ 14400 s (Fig. 7) |
| monthly_budget_usd | 40 | AWS Budget + SNS → `yerak3128@gmail.com` |
| db_engine | PostgreSQL (self-hosted on EC2) | `infra/modules/database` |
| clickhouse_required | **no** | not deployed |
| cluster | k3s-on-autoscaled-vms | server EC2 + worker ASG |
| hpa_cpu_target | 60 | `deploy/k8s/deployment.yaml` HPA |
| password_min_length | 15 | app checker, CI test, PG `passwordcheck` |
| password_require_symbol | yes | app + CI |
| alert_cpu_pct | 60 | alarm `…-cpu-gt-60` |
| alert_5xx_per_min | 20 | alarm `…-5xx-gt-20` |
| backup_retention_days | 7 | S3 lifecycle + DLM retention |

---

## 2. Architecture

### 2.1 Diagram

```
Internet
   │
   ▼
┌──────────────── ALB (HTTPS self-signed ACM) ────────────────┐
│  public 10.68.1.0/24 (1a)     public 10.68.2.0/24 (1b)     │
│  NAT GW (single, ADR-001)                                   │
└───────────────┬───────────────────────────────┬─────────────┘
                │                               │
     app 10.68.11.0/24 (1a)          app 10.68.12.0/24 (1b)
     k3s server + worker             k3s worker (ASG)
     Deployment research-datasets (2 pods, topologySpread)
                │                               │
     db 10.68.21.0/24 (1a)           db 10.68.22.0/24 (1b)
     PG primary 10.68.21.125         PG replica 10.68.22.58
                │ streaming async               │
                └────────── Secrets Manager / SSM / S3 / ECR / CW ──┘
```

Supporting services: S3 `ci-yerassyl-kaiypov-4069-assets`, ECR `…-app`, Secrets Manager `ci-yerassyl-kaiypov-4069/app`, SNS `…-alerts`, CloudWatch dashboard `…-platform`, GitHub Actions OIDC role `…-gha-role`.

### 2.2 Shared responsibility

| Area | AWS | Student (this design) |
| --- | --- | --- |
| Physical / hypervisor / AZ | AWS | — |
| VPC, SG, NACL, ALB, ASG APIs | AWS provides | Terraform defines |
| OS patching on EC2 | AMI base | user_data, SSM access |
| PostgreSQL HA / backups | — (self-hosted) | primary+replica, DLM, pg_dump→S3, restore drill |
| k3s control plane | — | install + deploy manifests |
| App image / CI | ECR host | Dockerfile, Actions, OIDC |

Self-hosting PostgreSQL moves patching, replication, backups, and failover ownership onto the student (vs RDS).

### 2.3 Architecture Decision Records (≥ 4)

**ADR-001 — Single NAT Gateway**  
Context: $40/mo budget; dual NAT ≈ $64+/mo alone.  
Decision: one NAT in `10.68.1.0/24` (us-east-1a); all private routes via it.  
Alternatives: dual NAT (HA, over budget); no NAT + public app nodes (rejects least privilege).  
Consequences: cheaper; AZ-a NAT failure blocks private egress until replaced (accepted).  
Evidence: `docs/adr/ADR-001-single-nat.md`, `infra/modules/network/main.tf`.

**ADR-002 — Self-signed TLS on ALB**  
Context: HTTPS required; no paid domain / Route53 for ACM public cert.  
Decision: Terraform `tls` self-signed → ACM import → HTTPS listener; HTTP→HTTPS redirect.  
Alternatives: skip HTTPS (fails requirement); buy domain (cost/time).  
Consequences: browser warning; demos use Proceed or `curl -k`.  
Evidence: `docs/adr/ADR-002-self-signed-tls.md`.

**ADR-003 — SSM instead of public SSH**  
Context: no public SSH; DB/app in private subnets.  
Decision: IAM instance profiles + SSM Session Manager for all admin access.  
Alternatives: bastion with SSH (extra host + open 22); public SSH (rejected).  
Consequences: needs SSM agent + non-minimal AMI; zero inbound SSH.  
Evidence: Fig. 2 (SSM Connected on `…-pg-primary`).

**ADR-004 — Async streaming replica + 4h logical dumps**  
Context: RPO 4h, budget t3.micro DB, spiky traffic.  
Decision: async streaming replica in other AZ + `pg_dump` timer every 4h to S3 + DLM EBS snapshots every 4h / 7d retention.  
Alternatives: sync replication (write latency); RDS Multi-AZ (budget/effort).  
Consequences: RPO covered by dumps/snapshots; small async lag window accepted.  
Evidence: Fig. 3–4, Fig. 7.

**Figure 2 — SSM Session Manager on PostgreSQL primary**

![SSM PG primary](screenshots/report-figures/fig-02-ssm-pg-primary.png)

Instance `ci-yerassyl-kaiypov-4069-pg-primary`, account `yerassyl (018326345020)`, SSM Agent Online / Connected.

---

## 3. Networking

### Subnet plan

| Tier | Zone | CIDR | Route |
| --- | --- | --- | --- |
| Public | us-east-1a | 10.68.1.0/24 | IGW |
| Public | us-east-1b | 10.68.2.0/24 | IGW |
| App (private) | us-east-1a | 10.68.11.0/24 | NAT (1a) |
| App (private) | us-east-1b | 10.68.12.0/24 | NAT (1a) |
| DB (private) | us-east-1a | 10.68.21.0/24 | NAT (1a) |
| DB (private) | us-east-1b | 10.68.22.0/24 | NAT (1a) |

### Security groups (summary)

| Rule | Source | Port | Why |
| --- | --- | --- | --- |
| ALB ← Internet | 0.0.0.0/0 | 80/443 | public HTTP(S) |
| k3s ← ALB SG | ALB SG | nodePort / app | only LB reaches workers |
| DB ← app SG | k3s SG | 5432 | app → Postgres |
| DB ← DB SG | DB SG | 5432 | primary ↔ replica |
| No public SSH | — | 22 closed | SSM only |

### Second layer — DB NACL

DB NACL allows 5432 from app+db CIDRs and ephemeral return traffic; denies other inbound. Evidence that **5432 is unreachable from the internet / ALB**: primary has **no public IP**; `curl` to ALB:5432 **timed out** (`screenshots/drills/12-network-5432.txt`).

---

## 4. Compute, Linux and the Kubernetes cluster

- **DB nodes:** Amazon Linux 2023, encrypted EBS data volume under PostgreSQL data path, `postgresql` systemd unit, roles bootstrapped via user_data + SSM fix scripts.
- **k3s:** server on private app subnet; workers via ASG (min/desired 2, max 4, CPU target ~60%).
- **Hardening:** services non-root where applicable; remote access via SSM (Fig. 2); no public SSH.
- **Cluster evidence:** three Ready nodes on k3s `v1.37.3+k3s1`, zones labeled `us-east-1a` / `us-east-1b`; pods on both worker AZs; HPA `cpu: 4%/60%`, min 2 / max 6; rollout history with undo (Fig. 5).
- **Workload:** Deployment `research-datasets` in namespace `campus`, 2 replicas, probes on `/healthz`/`/readyz`, topologySpreadConstraints, ConfigMap + secrets from Secrets Manager at deploy time.

**Figure 5 — k3s zones, HPA, rollout**

![k3s](screenshots/report-figures/fig-05-k3s-zones-hpa-rollout.png)

Pods `…-cl4g4` on `…11-132` (1a) and `…-sfthx` on `…12-196` (1b).

**Node / zone failure drill:** destructive AZ terminate not executed before report deadline (infra left running for defence). Zone spread + dual workers reduce single-AZ pod loss risk; documented as planned drill in checklist.

---

## 5. Load balancing and auto scaling

- **ALB:** HTTPS (self-signed ACM) + HTTP→HTTPS; target group health check **`/readyz`**; 3/3 healthy after deploy (dashboard Fig. 9).
- **Pod scaling:** HPA target **60%** CPU — fits **spiky** traffic (scale on CPU surge).
- **Node scaling:** ASG target tracking CPU ~60%, capacity 2–4.
- **Load observation:** dashboard shows request spike (~294) near 11:30 with **0** 5xx (Fig. 9). Controlled curl load drove HPA from ~4% to **~50%/60%** CPU target with ~2900 successful `/readyz` hits and zero failures (`drills/28-load-hpa.txt`). Replicas stayed at 2 (did not sustain >60% long enough to scale out); ASG node CPU stayed low.
- **Self-healing:** ALB unhealthy-hosts alarm fired then recovered to OK (Figs. 10–13). Pod delete → replacement Running within ~25s (`drills/29-pod-self-heal.json`).
- **HTTPS:** ADR-002 self-signed.
- **Presigned URL:** S3 object download returned **200**, then **403 Request has expired** after 5s (`drills/25-presigned-url.txt`).

**Figure 9 — CloudWatch platform dashboard**

![Dashboard](screenshots/report-figures/fig-09-cloudwatch-dashboard.png)

---

## 6. Storage

- **S3** `ci-yerassyl-kaiypov-4069-assets`: Block Public Access, SSE, versioning, lifecycle retention **7 days** for backups path.
- **App attachments:** S3-backed; app supports **presigned download URLs** (`app` storage helper).
- **DB data disk:** separate encrypted EBS; **DLM** policy every **4 hours** (Fig. 4: `snap-044bb1389b57fb9bd` @ 2026-12-15T10:15:50Z for `policy-011d449c7c3d79e83`).

**Figure 4 — DLM / EBS snapshot**

![DLM](screenshots/report-figures/fig-04-dlm-snapshot.png)

---

## 7. Self-hosted database

- **Engine:** PostgreSQL on EC2; primary **10.68.21.125** (us-east-1a), replica **10.68.22.58** (us-east-1b).
- **Replication:** primary `pg_stat_replication` → client `10.68.22.58` state **streaming** async; replica `pg_is_in_recovery()` = **t** (Fig. 3).
- **ClickHouse:** not required.
- **Roles:** `admin`, `app_rw`, `app_ro`, `replicator`. Denied actions: `app_ro` INSERT → permission denied; `app_rw` DROP on admin-owned table → must be owner (Fig. 6).
- **Password policy:** `passwordcheck` loaded; weak password → **password is too short** (Fig. 6). App `/api/admin/check-password` + CI enforce ≥15 + symbol.
- **Backups / RPO:** `pg-backup.timer` + object `s3://…/db-backups/campus-20261215T112420Z.sql.gz` (Fig. 3); DLM every 4h → meets **4 h RPO**.
- **Restore test:** restore dump into `campus_restore`; `restored_items=1`; **RESTORE_SECONDS=2** vs **RTO_TARGET_SECONDS=14400** (Fig. 7).
- **Failover drill:** promote-replica terminate-primary not run (destructive; platform kept for defence). RTO path validated via logical restore.
- **Self-hosted vs managed:**

| Topic | Self-hosted (this project) | RDS Multi-AZ |
| --- | --- | --- |
| Backups | DLM + pg_dump scripts | automated |
| Patching | student | AWS |
| Failover | manual / scripted | automated |
| Monitoring | CW + custom | Enhanced Monitoring |
| Cost @ student scale | t3.micro pair + EBS | higher |
| Effort | high (chosen for learning) | lower |

Conclusion: self-hosted matches the assignment requirement and learning goals under the $40 cap.

**Figure 3 — Streaming replication + S3 backup timer**

![Replication](screenshots/report-figures/fig-03-replication-backups.png)

**Figure 6 — passwordcheck + role denials**

![Roles](screenshots/report-figures/fig-06-passwordcheck-roles.png)

**Figure 7 — Restore drill (RTO)**

![Restore](screenshots/report-figures/fig-07-restore-drill.png)

---

## 8. Identity and secrets

| Principal | Access |
| --- | --- |
| `…-db-role` | Secrets/SSM read for DB bootstrap, S3 backup put, SSM |
| k3s / deploy role | ECR pull, Secrets read, SSM |
| `…-gha-role` (OIDC) | ECR push, limited deploy via SSM — **no long-lived AWS keys in GitHub** |
| Human | Console + SSM; no SSH keys in repo |

- Secrets live in **Secrets Manager** `ci-yerassyl-kaiypov-4069/app` (+ SSM parameters). Injected at boot/deploy — not committed.
- Proof: `terraform.tfvars` has email/config only (no DB password); `.gitignore` covers `.env`; Terraform sensitive outputs for secret name; gitleaks in CI.
- **Rotation plan:** rotate DB password in Secrets Manager → restart PG/app pods; rotate GitHub OIDC trust if repo moves. Stretch rotation not executed in this window.

---

## 9. Containers and CI/CD

- **Image:** multi-stage Dockerfile → ECR `018326345020.dkr.ecr.us-east-1.amazonaws.com/ci-yerassyl-kaiypov-4069-app`, scan-on-push.
- **Pipeline** (`.github/workflows/deploy.yml`): lint, unit tests, password-policy test (≥15+symbol), gitleaks, `terraform fmt/validate`, Trivy, build/push ECR, deploy path on `main` via OIDC role `arn:aws:iam::018326345020:role/ci-yerassyl-kaiypov-4069-gha-role`.
- **Auth:** GitHub OIDC → assume role (no static keys).
- **Deploy / rollback:** `kubectl rollout` + `rollout undo` evidenced in Fig. 5 / `drills/22-rollout-undo.json`.
- Repo secret `AWS_ROLE_ARN` set; workflow pushed on `main`. First run: lint-test + secret-scan **green**; parallel iac/container hit runner “Set up job” flake — workflow hardened to serial jobs + `docker run aquasec/trivy` (see latest Actions run).

---

## 10. Security checks — findings table

| Check | Tool | Finding | Severity | Status |
| --- | --- | --- | --- | --- |
| Secret scan | gitleaks (CI) | none committed in workflow path | — | fixed process |
| Image scan | ECR scan-on-push / Trivy | base CVEs may appear | medium | accepted for course image; rebuild on patch |
| IaC scan | terraform validate (+ Trivy config in CI) | single-NAT / open ALB 80-443 expected | low | accepted (ADR-001/public web) |
| Password policy | DB passwordcheck + app + CI | short pw rejected | — | fixed |
| Network review | manual | 5432 not on internet; ALB:5432 timeout | — | ok |
| Storage review | manual | BPA + SSE + versioning | — | ok |
| IAM review | manual | OIDC GHA; instance roles least-ish | — | ok |
| TLS | manual | self-signed ACM | medium | accepted ADR-002 |

---

## 11. Infrastructure as Code

```
Cloud-Final/infra/
  main.tf  variables.tf  outputs.tf  versions.tf  terraform.tfvars
  modules/
    network/   storage/   security/
    database/  cluster/   monitoring/
```

- State: local Terraform state on operator machine for this course build (bucket backend optional stretch). State file not committed.
- CI: `terraform fmt` / `validate` in Actions.
- Reproducibility: `terraform apply` built VPC→DB→k3s→monitoring end-to-end; **destroy intentionally not run** so defence can use the live stack. Apply logs: `docs/screenshots/terraform-apply.log`, outputs: `terraform-outputs.json`.

---

## 12. Monitoring and logging

### Dashboard

`ci-yerassyl-kaiypov-4069-platform`: ALB requests/5xx, latency/healthy hosts, ASG CPU, DB primary/replica CPU (Fig. 9).

### Alerts (≥ 4) — Fig. 8

| Alarm | Threshold | Observed |
| --- | --- | --- |
| `…-cpu-gt-60` | CPU > 60% | OK |
| `…-5xx-gt-20` | 5xx > 20/min | OK |
| `…-unhealthy-hosts` | UnHealthyHostCount > 0 | fired then **ALARM→OK** (email) |
| `…-db-disk-gt-80` | status-check proxy | In alarm (review metric wiring) |

**Figure 8 — CloudWatch Alarms console**

![Alarms](screenshots/report-figures/fig-08-cloudwatch-alarms.png)

**Figure 10 — Email OK→ALARM**

![Email ALARM](screenshots/report-figures/fig-10-alarm-email-to-alarm.jpg)

**Figure 11 — Email ALARM→OK**

![Email OK](screenshots/report-figures/fig-11-alarm-email-to-ok.jpg)

**Figure 13 — Unhealthy hosts metric (recovery)**

![Graph](screenshots/report-figures/fig-13-unhealthy-hosts-graph.jpg)

SNS topic `arn:aws:sns:us-east-1:018326345020:ci-yerassyl-kaiypov-4069-alerts` → `yerak3128@gmail.com`.

### Logs

CloudWatch log groups `/ci-yerassyl-kaiypov-4069/app` and `…/postgres` receive JSON lines (pod stdout shipped + PG sample). Logs Insights filter `request_id = "drill-07ae12825d75"` returned path `/readyz` status 200 (`drills/27-logs-insights-request-id.json`). App exposes Prometheus `/metrics` for RED-style signals. Continuous Fluent Bit DaemonSet is a follow-up hardening item.

---

## 13. High availability, Well-Architected and cost

### Zone / HA posture

- Dual-AZ subnets; k3s workers in 1a+1b; PG primary/replica split; ALB multi-AZ.
- Destructive zone-failure / DB promote drills deferred (platform left up). Mitigations already proven: zone-spread pods, streaming replica, 2 s logical restore, alarm recovery email.

### Well-Architected (one paragraph each)

**Operational Excellence.** IaC modules, SSM runbooks, CHECKLIST/COMPLETED evidence, CI gates. Gaps: finish green Actions push; ship log agents.

**Security.** SG+NACL defence in depth, Secrets Manager, OIDC, passwordcheck, no public SSH, BPA S3. Trade-off: self-signed TLS.

**Reliability.** Multi-AZ compute/DB, HPA/ASG, backups meeting RPO/RTO on restore drill, ALB health checks. Single NAT is the main AZ egress SPOF (ADR-001).

**Performance Efficiency.** t3 sizes for budget; HPA 60% for spiky pattern; metrics-server enabled.

**Cost Optimization.** $40 Budget + SNS; single NAT; t3.micro/small; 7-day retention; no ClickHouse; teardown deferred only until after defence.

### Cost

- Budget alert at **$40** to `yerak3128@gmail.com`.
- Optimizations: (1) single NAT, (2) t3.micro DB / t3.small k3s, (3) 7-day backup retention, (4) ASG max 4.
- Actual spend: monitor Billing console before exam; infra still running by design.
- Teardown proof: **not destroyed** — required for live demo; destroy after defence.

---

## 14. Reflection

**Hardest problem.** PostgreSQL on AL2023 landed with a split data directory after volume mount; primary never became fully ready for replica `pg_basebackup` until a PGDATA symlink + SSM repair. Separately, AL2023 *Minimal* AMI lacked a working SSM agent — switched AMI filter and refreshed ASG instances.

**What I would do differently.** (1) Push CI early for a green Actions screenshot. (2) Ship Fluent Bit with the first cluster apply. (3) Script the failover drill in a disposable clone VPC. (4) Consider ACM with a free dynamic DNS if time allows.

**Sources and tools.** AWS Console/CLI, Terraform 1.17, k3s, Docker, GitHub Actions, CloudWatch, SSM Session Manager, course materials (`final-project.pdf`, report template), personal variant extract, AI coding assistant (Cursor) for IaC scaffolding, drill automation, and report drafting — all design decisions and AWS account actions reviewed/owned by the student.

---

## Appendix — Evidence index

| Fig | File | Topic |
| --- | --- | --- |
| 1 | `fig-01-app-home.png` | Live app |
| 2 | `fig-02-ssm-pg-primary.png` | SSM / no SSH |
| 3 | `fig-03-replication-backups.png` | Replication + S3 dumps |
| 4 | `fig-04-dlm-snapshot.png` | DLM |
| 5 | `fig-05-k3s-zones-hpa-rollout.png` | Cluster / HPA / undo |
| 6 | `fig-06-passwordcheck-roles.png` | DB security |
| 7 | `fig-07-restore-drill.png` | RTO |
| 8 | `fig-08-cloudwatch-alarms.png` | ≥4 alarms |
| 9 | `fig-09-cloudwatch-dashboard.png` | Dashboard |
| 10–12 | `fig-10…12-*.jpg` | SNS alert emails |
| 13 | `fig-13-unhealthy-hosts-graph.jpg` | Alarm recovery graph |

Additional CLI JSON: `docs/screenshots/drills/`, summary `DRILLS-SUMMARY.md`. ADRs: `docs/adr/`. Outputs: `docs/screenshots/terraform-outputs.json`.
