# Runbook

Do the stages in order. Each ends with a check. **Do not continue until the check passes.**

Tools: AWS CLI v2, Terraform 1.11+, `gh`, `kubectl`, `jq`, Docker. Examples use `us-east-1`, project `eks3tier` and
`abhishek9949/eks-3tier-poc`. The project name is fixed in the IAM policies and workflows, so leave it as it is.

## 0. Before you start

**Delete the root access key.** Terraform and GitHub never need it, and nobody can restrict what it can do.

1. Sign in to the AWS console as root and turn on MFA.
2. Open *Security credentials > Access keys*. Deactivate the key, then delete it.
3. Look through CloudTrail *Event history* for activity you do not recognise.
4. Delete every copy of the CSV file, including any in the trash and in backups.

**Choose the repository type.** GitHub only enforces *required reviewers* on public repositories, or on private ones
with GitHub Enterprise. On a private Free, Pro or Team repo the approval gates would silently not exist, so
`setup-github.sh` stops if they are missing.

| Option | Approval gates | Note |
|---|---|---|
| Public repo | Yes | Plans in job summaries show your account ID. No secrets are exposed |
| Private repo on Enterprise | Yes | Needs a paid plan |

Prefer an **organization** (free) to a personal account. Collaborators on a personal repo always have write access.

## 1. An admin identity that is not root

Console steps, as root, for the last time:

1. *IAM Identity Center > Enable*, with AWS Organizations.
2. Create a user for yourself and register MFA.
3. Create a permission set from the predefined `AdministratorAccess` and assign it to yourself on this account. It is
   temporary. Stage 4 removes it.

Sign out of root. Then, on your laptop:

```bash
aws configure sso --profile poc-admin
```
```bash
export AWS_PROFILE=poc-admin
```

**Check.** The ARN must contain `AWSReservedSSO_AdministratorAccess`, never `:root`:

```bash
aws sts get-caller-identity
```

## 2. Repository

```bash
gh auth login --web
```
```bash
git init -b main && git add . && git commit -m "Initial commit"
```
```bash
gh repo create abhishek9949/eks-3tier-poc --public --source . --push
```
```bash
scripts/github-subject.sh abhishek9949/eks-3tier-poc
```

Keep the last line of output. Repos created after 15 July 2026 use a subject containing numeric IDs
(`repo:OWNER@ID/REPO@ID`). Older examples that use `repo:OWNER/REPO` fail with *Not authorized to perform
sts:AssumeRoleWithWebIdentity*.

**Check.** No state, tfvars or key files are tracked. This prints nothing:

```bash
git ls-files | grep -E '\.(csv|pem|key|tfstate)$|terraform\.tfvars$'
```

The workflows skip themselves until stage 5 sets their variables.

## 3. Bootstrap: state bucket and GitHub roles

```bash
cd infra-terraform/bootstrap && cp terraform.tfvars.example terraform.tfvars
```

Fill in the account ID, the subject from stage 2 and a budget email. Then:

```bash
terraform init && terraform apply
```
```bash
cp backend.tf.example backend.tf
```
```bash
terraform init -migrate-state -backend-config="bucket=$(terraform output -json github_variables | jq -r .TF_STATE_BUCKET)" -backend-config="region=us-east-1"
```

**Check.** The first command lists `bootstrap/terraform.tfstate`. The second shows your exact repo, with no `*`:

```bash
aws s3 ls "s3://$(terraform output -json github_variables | jq -r .TF_STATE_BUCKET)" --recursive
```
```bash
aws iam get-role --role-name eks3tier-gha-apply --query 'Role.AssumeRolePolicyDocument.Statement[0].Condition'
```

Then delete the leftover local copies: `rm terraform.tfstate terraform.tfstate.backup`.

## 4. Team access

```bash
cd ../identity-center && cp terraform.tfvars.example terraform.tfvars
```

Enter the four people. If your own user already exists from stage 1, import it instead of creating a duplicate.

```bash
terraform init && terraform apply
```

Store this state in S3 too, the same way as in stage 3. In the Identity Center console, send each person a
password-setup email and require MFA.

**Check.** This lists three roles:

```bash
aws iam list-roles --path-prefix /aws-reserved/sso.amazonaws.com/ --query "Roles[?contains(RoleName,'eks3tier')].RoleName"
```

Keep `AdministratorAccess` until stage 6 works, then remove the assignment. Add it back only to change stage 3 or 4.

No Organizations access? Create three IAM roles yourself and list them in `extra_principal_arns`.

## 5. GitHub gates

From the repository root:

```bash
scripts/setup-github.sh abhishek9949/eks-3tier-poc abhishek9949
```

It creates the variables, three environments with an approver, the deploy keys, and rules for `main` and `env/prod`.

Then invite the team and edit `.github/CODEOWNERS`. **`main` needs an approval from a code owner other than the
author**, so add a second owner to each line. Until then, repo admins can bypass the rule on
their own PRs. Remove that bypass from the `main` ruleset once a second owner has joined.

**Check.** Each environment prints `required_reviewers` and `branch_policy`:

```bash
for e in infra-production infra-destroy app-production; do gh api repos/abhishek9949/eks-3tier-poc/environments/$e --jq '[.name, .protection_rules[].type] | @tsv'; done
```

## 6. Build the infrastructure

```bash
gh workflow run infra.yml
```

Read the plan in the run summary, then approve `infra-production`. The first run takes about 25 minutes. The EKS
charge starts here.

**Check.** The run's last step shows two `Ready` nodes and the Argo CD deployments. The `three-tier` application is
`Unknown` for now, because `env/prod` does not exist until the first release. Then, as DevOps:

```bash
aws configure sso --profile poc-devops
```
Choose the `eks3tier-DevOps` role when asked. Developers and QA do the same with their own role.

```bash
aws eks update-kubeconfig --name eks3tier --region us-east-1 --profile poc-devops
```
```bash
kubectl get nodes
```

## 7. First release

```bash
gh workflow run release.yml
```

Approve `app-production`. Argo CD polls Git about every three minutes.

**Check.** The application becomes `Synced` and `Healthy`, and the migration log ends with `migrations complete`:

```bash
kubectl -n argocd get application three-tier
```
```bash
kubectl -n three-tier logs job/migrate
```

Open the app at http://localhost:8080:

```bash
kubectl -n three-tier port-forward svc/frontend 8080:8080
```

The username is `demo`. The password is generated on the first migration:

```bash
aws secretsmanager get-secret-value --profile poc-devops --region us-east-1 --secret-id eks3tier/demo-user --query SecretString --output text
```

## 8. Prove that access is limited

Run as a **developer**, then as **QA**. Expected answers are in the comments.

```bash
kubectl auth can-i get pods -n three-tier                # yes / yes
```
```bash
kubectl auth can-i get pods --subresource=log -n three-tier   # yes / yes
```
```bash
kubectl auth can-i get applications.argoproj.io -n argocd     # yes / no
```
```bash
kubectl auth can-i get secrets -n three-tier             # no / no
```
```bash
kubectl auth can-i delete deployments -n three-tier      # no / no
```

## Argo CD

| Piece | Where |
|---|---|
| Install, one replica of each part | `infra-terraform/platform/argocd-values.yaml` |
| Project: one repo, one namespace, eight allowed kinds | `platform/charts/gitops/templates/argocd.yaml` |
| Application: auto-sync, prune, self-heal | same file |
| Released versions | `env/prod` branch, `app-three-tier/deploy/envs/prod/image.yaml` |

**What happens in a sync:** config and service accounts (wave -2), then the migration job (wave -1), then the
Deployments (wave 0). If a migration fails, the sync stops and the old version keeps serving.

Terraform passes the database host, registry and secret ARNs to the Application, so none of them are in Git.

**Open the UI** at https://localhost:8443, as DevOps, with user `admin`:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```
```bash
kubectl -n argocd port-forward svc/argocd-server 8443:443
```

**Test self-healing** (needs break-glass admin). Scale the backend to 5 and watch it return to 2:

```bash
kubectl -n three-tier scale deployment/backend --replicas=5 && kubectl -n three-tier get deployment backend --watch
```

**Roll back** by releasing an older commit from `main`. The image already exists, so nothing is rebuilt:

```bash
gh workflow run release.yml -f sha=<older commit>
```

Do not use the rollback button in the Argo CD UI: auto-sync undoes it. Rollbacks do not reverse migrations, so keep
schema changes backward compatible for one release.

## Publish the app (optional)

QA needs this, because only DevOps can port-forward. Edit `infra-terraform/platform/envs/poc.tfvars` through a PR:

- **HTTPS (recommended):** request an ACM certificate, set `host` and `certificate_arn`, and use
  `inbound_cidrs = ["0.0.0.0/0"]`. Point your DNS name at the ALB address.
- **HTTP for one office IP:** set only `inbound_cidrs = ["203.0.113.10/32"]`. The chart refuses plain HTTP to everyone.

```bash
kubectl -n three-tier get ingress
```

## Tear down

This deletes the database without a snapshot.

```bash
gh workflow run destroy.yml -f confirm="destroy eks3tier"
```

Approve `infra-destroy`. It removes the app and its ALB, then the platform, then AWS, and fails if anything billable is
left. Bootstrap and Identity Center stay, and cost a few cents. Afterwards, stage 6 rebuilds the cluster. If `env/prod`
still exists, its image digests are gone from ECR, so run stage 7 again too.

## Troubleshooting

| Symptom | Cause |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | `github_subject_prefix` does not match, or the job runs outside `main` or its environment |
| `AccessDenied` during apply | The apply role lacks an action. Add only that action in `bootstrap/policies.tf` |
| Node group: *instance type not eligible for Free Tier* | A new account on the AWS Free plan. Upgrade the plan, or choose an eligible type |
| Node group: *UnfulfillableCapacity* | No Spot capacity. Add instance types or use `ON_DEMAND` |
| `kubectl`: *must be logged in* | No access entry. Run stage 4, then re-run `infra.yml` so Terraform finds the role |
| Application `Unknown`, *unable to resolve env/prod* | No release yet, or Argo CD cannot read a private repo |
| Backend not Ready, migration succeeded | Check the Pod Identity association: `aws eks list-pod-identity-associations --cluster-name eks3tier` |
| Destroy times out in step 1 | The ALB controller cannot delete the ALB. Read its logs in `kube-system`, then run it again |
