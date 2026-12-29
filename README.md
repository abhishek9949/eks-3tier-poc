# EKS 3-tier POC

A login page, an auth API and a Postgres database on Amazon EKS. Terraform builds it, GitHub Actions
ships it without any stored AWS keys, and Argo CD deploys it.

- **Set it up:** [docs/RUNBOOK.md](docs/RUNBOOK.md), one stage at a time, with a check after each
- **Run it on your laptop:** `cd app-three-tier && docker compose up --build`, then http://localhost:8080 (`demo` / `demo-local-only`)
- **Run every CI check locally:** `scripts/check.sh`

## How a change reaches production

```mermaid
flowchart LR
  dev[Pull request] --> checks[Checks + terraform plan]
  checks -->|review, merge| main[(main)]
  main -->|app-three-tier/**| build[Build, scan, push to ECR]
  build --> gate1{{app-production approval}}
  gate1 --> branch[(env/prod branch)]
  branch -->|Argo CD pulls| eks[EKS: migrate, then roll out]
  main -->|infra-terraform/**| plan[Plan]
  plan --> gate2{{infra-production approval}}
  gate2 --> apply[Apply AWS, then platform]
  apply --> eks
```

CI never deploys to the cluster. It pushes images and writes their digests to the `env/prod` branch. Argo CD,
inside the cluster, pulls that branch and undoes any manual drift.

## Layout

| Path | Contents | Applied by |
|---|---|---|
| `infra-terraform/bootstrap` | State bucket, GitHub OIDC roles, permissions boundary, budget | A person, once |
| `infra-terraform/identity-center` | Team users, groups, permission sets | A person, once |
| `infra-terraform/infra` | VPC, EKS, nodes, RDS, ECR, workload IAM, access entries | `infra.yml` |
| `infra-terraform/platform` | ALB controller, Argo CD, the GitOps application | `infra.yml` |
| `app-three-tier` | Frontend, backend, migrations, Helm chart | `release.yml` |

**Why one repository:** four people and one app. One PR can change the API and its chart together, and there is a
single set of rules to maintain. `CODEOWNERS` and per-path triggers keep the parts separate. Split out
`infra-terraform` when another team owns it, or when some people must not be able to read it.

## Who can do what

| Role | In the cluster | In AWS | Changes production by |
|---|---|---|---|
| DevOps (1) | Read everything **including Secrets**, port-forward | View only | Approving the gated workflows |
| Developers (2) | Read `three-tier` and `argocd`: workloads, logs. No Secrets | ECR image list | Merging a PR that DevOps then approves |
| QA (1) | Read `three-tier`: workloads, logs. No Secrets | Demo login only | Cannot |
| GitHub `plan` role | None | Read only, no secret values | Cannot |
| GitHub `ecr-push` role | None | Push to two ECR repos, from `main` only | Cannot |
| GitHub `apply` role | Cluster admin | Project resources, only after approval | `infra-production` / `infra-destroy` |

Defined in [access.tf](infra-terraform/infra/access.tf) and covered by [tests](infra-terraform/infra/tests/access.tftest.hcl).
For emergencies, set `devops_breakglass_admin = true` through a PR, then revert it.

## Where the secrets are

| Usual secret | Here |
|---|---|
| AWS access keys in GitHub | None. OIDC tokens are exchanged for one-hour roles |
| App database password | None. Pods use 15-minute IAM tokens |
| RDS master password | Generated and rotated by RDS. Only the migration job can read it |
| Demo user password | Generated in the cluster and stored in Secrets Manager |
| Session signing key | None. Sessions are random tokens, stored hashed |
| Git deploy key | Secrets Manager. Only the approved `app-production` job can read it. GitHub stores no secrets |

## Cost

Approximate us-east-1 prices. Check them for your region.

| Item | Per hour | If left on for a month |
|---|---|---|
| **EKS control plane (never free)** | **$0.10** | **$73** |
| 2 x t3.medium Spot | ~$0.03 | ~$22 |
| RDS db.t4g.micro + 20 GB | ~$0.02 | ~$14 |
| 2 public IPv4, node disks, 2 secrets, logs | ~$0.02 | ~$12 |
| **Default total** | **~$0.17** | **~$120** |
| ALB, when ingress is on | ~$0.03 | ~$24 |
| NAT gateway, when enabled | $0.045 + data | ~$33 |

Running it 8 hours a day for 5 days costs about $7. **Run the Destroy workflow when you finish for the day.** Rebuilding
takes around 25 minutes. A cluster version in extended support costs $0.60/hour, so this one auto-upgrades instead.

## Trade-offs made for cost

| POC choice | Risk | For production |
|---|---|---|
| Nodes in public subnets (no inbound rules) | One wrong security group rule exposes a node | `enable_nat_gateway = true` |
| Public EKS endpoint, IAM required | Reachable for attack | Self-hosted runner, narrow `api_public_access_cidrs` |
| Spot nodes | Two-minute eviction notice | `ON_DEMAND` for a baseline |
| Single-AZ RDS, 1-day backups, no final snapshot | **Destroy deletes the data** | Multi-AZ, longer retention, `db_deletion_protection = true` |
| Argo CD local admin account | Shared login | OIDC through Identity Center |
| One environment | Production is the first deployment | Add an `env/staging` branch and Application |
