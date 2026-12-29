#!/usr/bin/env bash
# Prints the OIDC subject prefix GitHub will use for this repo (github_subject_prefix).
#   scripts/github-subject.sh OWNER/REPO        (needs: gh auth login)
set -euo pipefail
prefix=$(gh api "repos/$1/actions/oidc/customization/sub" --jq '.sub_claim_prefix // empty')
[ -n "$prefix" ] || { echo "GitHub returned no sub_claim_prefix. See docs/RUNBOOK.md, stage 2." >&2; exit 1; }
prefix=${prefix%:}
case $prefix in repo:*) echo "$prefix" ;; *) echo "repo:$prefix" ;; esac
