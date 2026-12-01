# NOVA three-tier environment as code (AWS CloudFormation)

One CloudFormation template that builds a complete, small, production-shaped environment for the NOVA web app:
a load balancer, auto-scaled app servers, a private database, file storage, backups, alerts and a dashboard.
It can be created and deleted with one command each.

## Diagram

```mermaid
flowchart TB
    users(["Internet users"]) -->|"HTTP 80"| alb
    subgraph vpc["VPC 10.20.0.0/16 (2 Availability Zones)"]
        subgraph pub["Public subnets"]
            alb["Application Load Balancer"]
            asg["EC2 Auto Scaling group<br/>1 to 2 servers"]
        end
        subgraph priv["Private subnets (no internet route)"]
            rds[("RDS PostgreSQL<br/>encrypted, 7-day backups")]
        end
    end
    alb -->|"80, from load balancer only"| asg
    asg -->|"5432, from app servers only"| rds
    asg -.->|"IAM role"| s3[("S3 bucket<br/>private, versioned")]
    asg -.->|"IAM role"| sm["Secrets Manager<br/>database login"]
    cw["CloudWatch<br/>5 alarms + dashboard"] --> sns["SNS email alerts"]
```

## What is defined (maps to the brief)

| Requirement | Where in `template.yaml` |
|---|---|
| **Networking** | VPC, internet gateway, 2 public and 2 private subnets, route tables, 3 security groups chained ALB → app → database |
| **Compute** | Application Load Balancer, launch template, Auto Scaling group (1 to 2 servers, replaced if unhealthy, scales on CPU) |
| **Data** | RDS PostgreSQL (private, encrypted, Multi-AZ optional), S3 bucket (private, encrypted, versioned, lifecycle rules) |
| **Permissions** | One instance role with only what the app needs (its S3 prefixes, its database secret, Session Manager). No SSH, no keys, no passwords in the template |
| **Validation** | `scripts/validate.sh`: cfn-lint, AWS syntax check and a dry run with a change set (the CloudFormation "plan") |
| **Backup** | RDS daily backups kept 7 days with point-in-time restore, a final snapshot taken on delete, S3 versioning |
| **Monitoring** | SNS email alerts, 5 CloudWatch alarms, 1 dashboard |
| **Teardown** | `scripts/teardown.sh` and a documented checklist in the runbook |

## How to run it

**You need:** an AWS account, the [AWS CLI](https://aws.amazon.com/cli/) configured (`aws configure`), and `pip install cfn-lint`.

```bash
# 1. Validate and preview (creates nothing)
ALERT_EMAIL=you@example.com ./scripts/validate.sh

# 2. Deploy (about 10 to 15 minutes, the database is the slow part)
ALERT_EMAIL=you@example.com ./scripts/deploy.sh
#    then click the confirmation link in the email AWS sends you

# 3. Test: open the WebsiteUrl output in a browser, you should see "NOVA is running"

# 4. Delete everything when you are done (it costs money while running)
./scripts/teardown.sh
```

Optional settings (change them with `--parameter-overrides` or edit `deploy.sh`): `AppInstanceType`, `DbInstanceClass`, `DbAllocatedStorage`, `DbMultiAz`, `DbDeletionProtection`, `VpcCidr`. Use `STACK_NAME=my-name` to choose a different name.

Full operating instructions (backups, restores, alarms, teardown checks) are in **[docs/runbook.md](docs/runbook.md)**.

## Design decisions

- **CloudFormation, one file.** It is native to AWS, needs no extra tool to install, and its change sets give a real dry run. One file is easier to review than modules for this size.
- **App servers in public subnets, database in private ones.** A NAT gateway costs about $32 a month on its own, which is more than the app servers. Instead, the app servers accept traffic only from the load balancer, and the database has no route to the internet at all.
- **No SSH.** Servers have no port 22 and no key pair. You connect with AWS Session Manager, which logs access and needs no open port.
- **No password anywhere.** RDS creates the database password in Secrets Manager (`ManageMasterUserPassword`). The template never contains it and it is not a parameter.
- **Least-privilege role.** Same approach as my IAM policy repo: named actions, exact ARNs, no wildcard actions in the app role.
- **IMDSv2 required, volumes and database encrypted, bucket public access blocked, HTTP-only requests to S3 denied.**
- **`DeletionPolicy: Snapshot` on the database.** Teardown is easy, but you cannot lose the data by accident because a final snapshot is always taken.
- **Placeholder app.** The user data installs nginx with a home page and a `/health` check so the whole stack can be tested. Replace that block with the real NOVA install.

## Cost

Running 24/7 in us-east-1 it costs roughly **$50 to $55 a month, about $1.70 a day** (approximate: load balancer, one t3.micro, a db.t4g.micro with 20 GB, public IPv4 addresses and a small secret). Check it with the AWS Pricing Calculator for your region. This is why `teardown.sh` exists: deploy, test, delete.

## Limits and next steps

- HTTP only. For real traffic add an ACM certificate and an HTTPS listener that redirects port 80.
- Single server by default. Set `DbMultiAz=true` and raise the Auto Scaling minimum to 2 for high availability.
- Not tested against a live account in this repo's CI. CI runs cfn-lint on every push, and `validate.sh` does the dry run with your credentials.

## Repository layout

```
template.yaml            the whole environment
scripts/validate.sh      lint + syntax check + dry run (change set)
scripts/deploy.sh        create or update
scripts/teardown.sh      empty the bucket and delete everything
docs/runbook.md          how to operate it
.github/workflows/       cfn-lint on every push
```
