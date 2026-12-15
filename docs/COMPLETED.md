# Completed items log

Short evidence log for the Research datasets final platform. Screenshots/logs live in [`screenshots/`](screenshots/).

## 2026-12-15

### Auth & tooling
- AWS CLI identity verified: account `018326345020`, region `us-east-1`
- Notification email set to **`yerak3128@gmail.com`** (Budget + SNS)
- Confirm any remaining SNS “Subscription Confirmation” mail in that inbox
- Terraform installed (1.17.3)

### Local app
- Adapted `APP_NAME=Research datasets`, owner `Yerassyl Kaiypov (4069)`, password min **15**
- S3 presigned download URL support added
- `docker compose up --build` verified: `/healthz`, `/readyz`, `/metrics`, password policy
- Evidence: `screenshots/local-verify.txt`

### Terraform / AWS (left running — no destroy)
- Modules: `network`, `storage`, `security`, `database`, `cluster`, `monitoring`
- VPC `10.68.0.0/16`, single NAT (ADR-001), SG chain, DB NACL, S3 + ECR, Budget $40
- Self-hosted PostgreSQL primary + replica EC2, DLM policies, secrets in Secrets Manager/SSM
- k3s server + ASG workers, ALB HTTPS (self-signed ACM, ADR-002), HPA 60%, 4 CloudWatch alarms
- Evidence: `screenshots/terraform-outputs.json`, `terraform-apply.log`, `aws-budget.json`

### Live app on ALB
- Image in ECR: `018326345020.dkr.ecr.us-east-1.amazonaws.com/ci-yerassyl-kaiypov-4069-app`
- Deployed to k3s (`campus/research-datasets`), 2 pods Running
- **ALB:** https://ci-yerassyl-kaiypov-4069-alb-1975724848.us-east-1.elb.amazonaws.com  
  (`curl -k` — self-signed cert)
- `/healthz` → ok · `/readyz` → ready (db + storage)
- Sample item created: `Climate Survey 2024` (id=1)
- Evidence: `screenshots/alb-live.txt`, `alb-readyz.json`, `alb-home.html`

### CI/CD
- `.github/workflows/deploy.yml` added (lint/tests/password policy, gitleaks, tf validate, Trivy, ECR push + SSM deploy on main)
- GitHub OIDC role: `ci-yerassyl-kaiypov-4069-gha-role` — set repo secret `AWS_ROLE_ARN` to that ARN when pushing

### Notes / follow-ups for you
- [ ] Confirm SNS email for `yerak3128@gmail.com` if a new pending subscription arrived
- [ ] ASG instance refresh started so workers use non-minimal AMI + SSM
- [ ] Replica bootstrap / `pg_basebackup` may need a re-check after primary fix
- [ ] Report PDF deferred (per plan)
- [ ] **Do not `terraform destroy`** until you finish checking

### Drills batch (2026-12-15 afternoon)
- Streaming replication active (replica recovery=t, primary sees streaming client)
- pg_dump timer + S3 backup object present; restore drill 2s
- DLM snapshots exist; k3s pods across us-east-1a/1b; rollout undo done
- passwordcheck rejects short passwords; app_ro INSERT denied; app_rw DROP denied on admin-owned table
- Evidence folder: docs/screenshots/drills/ + DRILLS-SUMMARY.md
