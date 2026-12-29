#!/usr/bin/env bash
# One entry point for every check, used by CI and by developers. Needs Docker and Terraform.
#   scripts/check.sh            run everything, in parallel
#   scripts/check.sh sast iac   run selected checks
# Tools are pinned by digest, so a re-tagged image cannot get into the pipeline.
set -euo pipefail
cd "$(dirname "$0")/.."

NODE=node:24-alpine
GITLEAKS=ghcr.io/gitleaks/gitleaks@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f
SEMGREP=semgrep/semgrep@sha256:2408c330d17e5454690bb878ecbe48161ca20dca131c763128f0dc4b01e27d40
TRIVY=aquasec/trivy@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36
TFLINT=ghcr.io/terraform-linters/tflint@sha256:65b9944a9274c4989492c1d79998c2801664bf8a55fddb4bd3a9e6d73a006ddc
HELM=alpine/helm@sha256:7a67b35df96f2ebc295072d4748a82853224c8ea70eed5aaddc107482d0589ba
KUBECONFORM=ghcr.io/yannh/kubeconform@sha256:faffaf43f95aa6425306e1ab8d6fcad72acb9049158f38e574c085ea1ec0f64e
ACTIONLINT=rhysd/actionlint@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667
STACKS="bootstrap identity-center infra platform"
K8S_VERSION=1.36.0

run() { docker run --rm -v "$PWD:/src:ro" -w /src "$@"; }

secrets() {
  # Full history when this is a Git checkout, otherwise just the files.
  if [ -d .git ]; then run "$GITLEAKS" git --no-banner --redact /src
  else run "$GITLEAKS" dir --no-banner --redact /src; fi
}
sast() { run -e SEMGREP_SEND_METRICS=off "$SEMGREP" semgrep scan --error --quiet --config p/default --config p/nodejs --config p/github-actions --exclude-rule python.django.security.django-no-csrf-token.django-no-csrf-token app-three-tier scripts .github; } # Terraform is covered by iac
iac() { run "$TRIVY" config --quiet --severity HIGH,CRITICAL --exit-code 1 --ignorefile .trivyignore.yaml --skip-dirs '**/.terraform' --skip-dirs '**/node_modules' .; }
fmt() { terraform fmt -check -recursive -diff infra-terraform; }
validate() {
  local s
  for s in $STACKS; do
    [ -d "infra-terraform/$s/.terraform" ] || terraform -chdir="infra-terraform/$s" init -backend=false -input=false -lockfile=readonly >/dev/null
    echo "== $s"; terraform -chdir="infra-terraform/$s" validate -no-color
  done
  terraform -chdir=infra-terraform/infra test -no-color # mocked provider, no AWS access
}
tflint() {
  docker run --rm -e GITHUB_TOKEN -v "$PWD:/src:ro" -w /src/infra-terraform --entrypoint sh "$TFLINT" -c '
    set -e; tflint --init --config=/src/.tflint.hcl >/dev/null
    for s in '"$STACKS"'; do echo "== $s"; tflint --config=/src/.tflint.hcl --chdir="$s"; done'
}
render() { # render <certificate arn or empty> <cidr>: the chart as Argo CD would see it
  run "$HELM" template three-tier app-three-tier/deploy/chart -n three-tier \
    --set registry=111122223333.dkr.ecr.us-east-1.amazonaws.com/eks3tier \
    --set images.frontend="sha256:$(printf '%064d' 1)" --set images.backend="sha256:$(printf '%064d' 2)" \
    --set db.host=db.example --set db.masterSecretArn=arn:m --set demoUserSecretArn=arn:d \
    --set ingress.enabled=true --set ingress.certificateArn="$1" --set "ingress.inboundCidrs={$2}"
}
helm() {
  render arn:cert 0.0.0.0/0 | docker run --rm -i "$KUBECONFORM" -strict -summary -kubernetes-version "$K8S_VERSION"
  render "" 203.0.113.10/32 >/dev/null
  if render "" 0.0.0.0/0 >/dev/null 2>&1; then echo "chart allowed public plain HTTP"; return 1; fi
  run "$HELM" template gitops infra-terraform/platform/charts/gitops |
    docker run --rm -i "$KUBECONFORM" -strict -summary -kubernetes-version "$K8S_VERSION" -skip Application,AppProject
}
workflows() { run "$ACTIONLINT" .github/workflows/*.yml; }
unit() {
  docker run --rm -v "$PWD/app-three-tier/backend:/src:ro" "$NODE" sh -c '
    cp -r /src /tmp/app && cd /tmp/app && rm -rf node_modules && npm ci --ignore-scripts --no-fund && npm audit --omit=dev --audit-level=high && npm test'
}

ALL="secrets sast iac fmt validate tflint helm workflows unit"
if [ $# -eq 1 ]; then
  case " $ALL " in *" $1 "*) "$1" ;; *) echo "unknown check: $1 (have: $ALL)"; exit 2 ;; esac
  exit
fi

self=$PWD/scripts/check.sh; logs=$(mktemp -d); trap 'rm -rf "$logs"' EXIT
for c in ${*:-$ALL}; do
  ( if "$self" "$c" >"$logs/$c" 2>&1; then echo "PASS  $c"; else echo "FAIL  $c"; touch "$logs/failed"; fi ) &
done
wait
[ ! -e "$logs/failed" ] || { tail -n 60 "$logs"/*; exit 1; }
