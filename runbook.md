# Runbook: NOVA three-tier environment

Who this is for: whoever deploys, watches and deletes the environment.
Replace `nova-dev` with your stack name if you changed it. Commands assume the AWS CLI is set up for the right account and region.

## 1. Deploy

1. Validate first: `ALERT_EMAIL=you@example.com ./scripts/validate.sh`. It should end with a table of resources and "Nothing was created".
2. Discard the pending dry run: `aws cloudformation delete-stack --stack-name nova-dev`.
3. Deploy: `ALERT_EMAIL=you@example.com ./scripts/deploy.sh` (10 to 15 minutes).
4. Click the confirmation link in the email from AWS Notifications. **Without this, no alarm email is ever sent.**

## 2. Check it works

| Check | How | Expected |
|---|---|---|
| Website | Open the `WebsiteUrl` output | "NOVA is running" |
| Health | `curl <WebsiteUrl>/health` | `ok` |
| Servers healthy | EC2 console, Target Groups | 1 healthy target |
| Database private | `aws rds describe-db-instances --query 'DBInstances[0].PubliclyAccessible'` | `false` |
| Alerts wired | In SNS, the subscription status | Confirmed |
| Dashboard | CloudWatch, Dashboards, `nova-dev-overview` | Three graphs |

## 3. Backups

**What happens automatically**
- Database: daily backup at 21:00 to 22:00 UTC, kept 7 days, with restore to any second in that window.
- Database on stack delete: a final snapshot is taken first.
- S3: versioning is on, so overwritten or deleted files can be recovered for 30 days. Files in `backups/` expire after 30 days.

**Take a manual snapshot (before risky changes)**
```bash
DB=$(aws cloudformation describe-stacks --stack-name nova-dev \
  --query "Stacks[0].Outputs[?OutputKey=='DatabaseIdentifier'].OutputValue" --output text)
aws rds create-db-snapshot --db-instance-identifier "$DB" --db-snapshot-identifier nova-manual-$(date +%F)
```

**Restore the database (it always creates a NEW instance, it never overwrites)**
```bash
# a) to the latest possible moment
aws rds restore-db-instance-to-point-in-time --source-db-instance-identifier "$DB" \
  --target-db-instance-identifier nova-restored --use-latest-restore-time
# b) from a snapshot
aws rds restore-db-instance-from-snapshot --db-instance-identifier nova-restored \
  --db-snapshot-identifier <snapshot-name> --db-subnet-group-name <subnet-group-name>
```
Then check the data, point the app at the new endpoint, and delete the old instance when happy. After a full teardown, deploy the stack again first (it creates the subnet group), then restore the saved snapshot.

**Recover an S3 file**
```bash
aws s3api list-object-versions --bucket <bucket> --prefix app/<file>
aws s3api copy-object --bucket <bucket> --key app/<file> \
  --copy-source "<bucket>/app/<file>?versionId=<id>"
```

**Test a restore at least once**, and write down how long it took. A backup you have never restored is only a hope.

## 4. Monitoring: what each alarm means

All alarms email the address you gave at deploy time.

| Alarm | Means | First steps |
|---|---|---|
| `Alb5xxAlarm` | The load balancer is returning errors (5 or more in 5 minutes) | Check the dashboard. If no healthy servers, see the next alarm |
| `UnhealthyHostsAlarm` | An app server is failing `/health` for 3 minutes | Open the target group, check the instance, connect with Session Manager, look at `systemctl status nginx` (or the app). The Auto Scaling group replaces it if it stays unhealthy |
| `AppCpuAlarm` | Average server CPU above 80% for 10 minutes | Auto Scaling should add a server (max 2). If it stays high, raise `AppInstanceType` or `MaxSize` |
| `DbCpuAlarm` | Database CPU above 80% for 10 minutes | Look for slow queries. Consider a bigger `DbInstanceClass` |
| `DbLowStorageAlarm` | Less than 2 GB free on the database disk | Raise `DbAllocatedStorage` and redeploy (storage can grow, not shrink) |

Connect to a server (no SSH needed; needs the Session Manager plugin):
`aws ssm start-session --target <instance-id>`

## 5. Change the environment safely

1. Edit `template.yaml` (or parameters).
2. Run `./scripts/validate.sh`. Read the change table. **Look for `Remove` or `Replacement`, especially on the database.**
3. Run `./scripts/deploy.sh`.

## 6. Teardown (delete everything)

1. If you turned on `DbDeletionProtection`, turn it off and deploy once, otherwise the delete fails.
2. Run `./scripts/teardown.sh` and type the stack name. It empties the bucket, deletes the stack and waits.
3. Check nothing is left that costs money:
   - `aws cloudformation describe-stacks --stack-name nova-dev` should say the stack does not exist.
   - EC2 console: no load balancers, no instances, no Elastic IPs.
   - `aws rds describe-db-instances` shows no NOVA database.
4. The final database snapshot stays on purpose. Delete it when you no longer need it: `aws rds delete-db-snapshot --db-snapshot-identifier <name>`.
5. Also delete any manual snapshots or `nova-restored` instances you created.

## 7. Troubleshooting

| Problem | Likely cause and fix |
|---|---|
| Stack stuck in `REVIEW_IN_PROGRESS` | A dry run left a shell. `aws cloudformation delete-stack --stack-name nova-dev` |
| Stack rolled back during create | Open the CloudFormation Events tab and read the first red `FAILED` line |
| Deploy waits a long time on the database | Normal, 8 to 12 minutes. The servers start after it because they need its secret |
| `S3 bucket is not empty` on delete | Run `./scripts/teardown.sh`, it removes old versions too (limit: about 1000 versions per run, rerun if needed) |
| Delete fails on the database | `DbDeletionProtection` is `true`. Set it to `false` and deploy first |
| Website shows 502 or 503 | Servers not healthy yet (wait 3 minutes) or nginx failed. Check the target group |
| No alarm emails | The SNS subscription is still unconfirmed |
