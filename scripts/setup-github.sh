#!/usr/bin/env bash
# One-time GitHub configuration. Safe to re-run. Needs `gh auth login` and an AWS profile (AWS_PROFILE).
#   scripts/setup-github.sh OWNER/REPO REVIEWER_LOGIN
set -euo pipefail
repo=$1 reviewer=$2
cd "$(dirname "$0")/.."
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

echo "== repository variables (identifiers, not secrets)"
terraform -chdir=infra-terraform/bootstrap output -json github_variables |
  jq -r 'to_entries[] | "\(.key) \(.value)"' |
  while read -r k v; do gh variable set "$k" --repo "$repo" --body "$v" </dev/null; done

echo "== environments: approval by $reviewer, main branch only"
uid=$(gh api "users/$reviewer" --jq .id)
for env in infra-production infra-destroy app-production; do
  jq -n --argjson id "$uid" '{reviewers:[{type:"User",id:$id}],
    deployment_branch_policy:{protected_branches:false,custom_branch_policies:true}}' |
    gh api -X PUT "repos/$repo/environments/$env" --input - >/dev/null
  if ! gh api "repos/$repo/environments/$env/deployment-branch-policies" --jq '.branch_policies[].name' | grep -qx main; then
    gh api -X POST "repos/$repo/environments/$env/deployment-branch-policies" -f name=main >/dev/null
  fi
  # Private repos below the Enterprise plan do not get reviewers. Never continue without the gate.
  gh api "repos/$repo/environments/$env" --jq '[.protection_rules[].type] | index("required_reviewers") != null' | grep -qx true ||
    { echo "STOP: $env has no approval gate. This GitHub plan does not support it on this repo."; exit 1; }
done

region=$(gh api "repos/$repo/actions/variables/AWS_REGION" --jq .value)
deploy_key() { # deploy_key <name> [--allow-write]: private half goes to Secrets Manager, never to GitHub
  local id="eks3tier-github/$1"
  if aws secretsmanager describe-secret --region "$region" --secret-id "$id" >/dev/null 2>&1; then echo "$1 exists"; return; fi
  ssh-keygen -q -t ed25519 -N '' -C "$1" -f "$work/$1"
  aws secretsmanager create-secret --region "$region" --name "$id" --secret-string "file://$work/$1" --query Name --output text
  gh repo deploy-key add "$work/$1.pub" --repo "$repo" --title "$1" "${@:2}"
}
echo "== deploy keys, stored in AWS Secrets Manager"
deploy_key gitops-write-key --allow-write
if [ "$(gh api "repos/$repo" --jq .private)" = true ]; then deploy_key argocd-read-key; fi

echo "== branch rulesets"
existing=$(gh api "repos/$repo/rulesets" --jq '.[].name')
ruleset() { # ruleset <name>, JSON on stdin
  if grep -qx "$1" <<<"$existing"; then echo "$1 exists"; cat >/dev/null
  else gh api -X POST "repos/$repo/rulesets" --input - >/dev/null; fi
}
# Repo admins (role 5) may merge their own PRs, because a sole code owner cannot approve them.
# Remove this bypass in Settings > Rules once a second code owner has joined.
ruleset main <<'JSON'
{"name":"main","target":"branch","enforcement":"active",
 "bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"pull_request"}],
 "conditions":{"ref_name":{"include":["refs/heads/main"],"exclude":[]}},
 "rules":[{"type":"deletion"},{"type":"non_fast_forward"},
  {"type":"pull_request","parameters":{"required_approving_review_count":1,"require_code_owner_review":true,
    "dismiss_stale_reviews_on_push":true,"require_last_push_approval":true,"required_review_thread_resolution":true}},
  {"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,
    "required_status_checks":[{"context":"gate"}]}}]}
JSON
ruleset gitops <<'JSON'
{"name":"gitops","target":"branch","enforcement":"active",
 "conditions":{"ref_name":{"include":["refs/heads/env/prod"],"exclude":[]}},
 "bypass_actors":[{"actor_id":null,"actor_type":"DeployKey","bypass_mode":"always"}],
 "rules":[{"type":"creation"},{"type":"update","parameters":{"update_allows_fetch_and_merge":false}},
  {"type":"deletion"},{"type":"non_fast_forward"}]}
JSON
echo "done"
