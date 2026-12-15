# Drill evidence summary (2026-12-15T16:33:31.8548148+05:00)

## PostgreSQL replication
- Replica pg_is_in_recovery = **t** (fixed via pg_basebackup)
- Primary pg_stat_replication: **10.68.22.58 streaming async**
- Evidence: drills/01-*, 08-replica-basebackup.json, 09-primary-stat-replication.json

## Backups / RPO
- pg-backup.timer enabled (every 4h)
- S3 object: s3://ci-yerassyl-kaiypov-4069-assets/db-backups/campus-20261215T112420Z.sql.gz
- Evidence: drills/07-pg-backup-timer.json, 10-s3-backups-after.txt

## DLM / EBS snapshots
- Policies ENABLED: policy-072e3570ea51d9cf5 (primary every 4h), policy-011d449c7c3d79e83 (replica)
- Snapshot example: snap-044bb1389b57fb9bd @ 2026-12-15T10:15:50Z
- Evidence: drills/04-dlm-policies.txt, 05-ebs-snapshots.txt

## k3s zones
- Nodes labeled us-east-1a / us-east-1b
- Pods running on **both** AZ nodes after topologySpread
- Evidence: drills/13-k3s-zone-spread.json, 22-rollout-undo.json

## DB security
- passwordcheck loaded; weak password **ERROR: password is too short**
- app_ro INSERT → permission denied; app_rw DROP admin-owned table → must be owner
- Evidence: drills/16-roles-passwordcheck.json

## Restore drill (RTO)
- Restored dump to campus_restore in **RESTORE_SECONDS=2** (<< 14400)
- restored_items = 1
- Evidence: drills/17-restore-drill.json

## Network
- Primary has **no public IP**; ALB:5432 connection **timed out**
- Evidence: drills/12-network-5432.txt

## Rollout / undo
- set APP_VERSION=drill-v2 then kubectl rollout undo — history revisions captured
- Evidence: drills/22-rollout-undo.json

## Monitoring
- Log groups created: //app and //postgres (0 bytes until agents ship logs)
- Dashboard: -platform exists
- Alarms: 5xx/cpu/unhealthy OK; db-disk currently ALARM (StatusCheckFailed proxy — review later)
- Evidence: drills/19-dashboard-body.json, 20-log-groups.txt, 21-alarms.txt

## Still need YOU / later
- GitHub secret AWS_ROLE_ARN + green Actions run (gh CLI not installed / auth)
- Presigned URL expiry timed demo
- Spiky load to force HPA>2 and ASG scale (light load only reached ~8% CPU)
- Zone-failure + DB failover drills (destructive — ask before)
- ALARM→OK email screenshot from Gmail
- Logs Insights request_id (need JSON logs flowing into CW)
