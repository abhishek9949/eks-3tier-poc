#!/usr/bin/env bash
# Publishes a release to the GitOps branch that Argo CD follows.
#   promote.sh <commit on main> <frontend digest> <backend digest>
# The new commit is main's tree at that SHA plus image.yaml. Its parents are the previous
# release and the source commit, so history is kept and nothing is force-pushed.
set -euo pipefail
sha=$1 frontend=$2 backend=$3
branch=${GITOPS_BRANCH:-env/prod}
file=app-three-tier/deploy/envs/prod/image.yaml

for d in "$frontend" "$backend"; do
  [[ $d =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "bad digest: '$d'" >&2; exit 1; }
done
sha=$(git rev-parse --verify "$sha^{commit}")

git checkout --quiet --detach "$sha"
cat >"$file" <<YAML
# Written by the release workflow.
images:
  frontend: "$frontend"
  backend: "$backend"
version: "${sha:0:12}"
YAML
git add "$file"
tree=$(git write-tree)

parents=()
if git fetch --quiet origin "refs/heads/$branch"; then
  previous=$(git rev-parse FETCH_HEAD)
  if [ "$(git rev-parse "$previous^{tree}")" = "$tree" ]; then echo "already released"; exit 0; fi
  parents=(-p "$previous")
elif [ -n "$(git ls-remote origin "refs/heads/$branch")" ]; then
  echo "could not fetch $branch" >&2; exit 1
fi
commit=$(git commit-tree "$tree" "${parents[@]}" -p "$sha" -m "Release ${sha:0:12}")
git push --quiet origin "$commit:refs/heads/$branch"
echo "released ${sha:0:12} to $branch"
