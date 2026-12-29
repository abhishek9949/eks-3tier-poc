#!/usr/bin/env bash
# Tests the running cluster: deployment state, then that each security control actually blocks something.
# Needs cluster admin, so it runs from the gated "Verify live" workflow.
set -uo pipefail
ns=three-tier
fail=0
check() { # check <description> <command...>
  local out
  if out=$("${@:2}" 2>&1); then echo "PASS  $1"; else echo "FAIL  $1"; tail -5 <<<"$out" | sed 's/^/      /'; fail=1; fi
}
refute() { local d=$1; shift; check "$d" not "$@"; }
not() { ! "$@"; }

two_replicas() { [ "$(kubectl -n $ns get deployment backend -o jsonpath='{.spec.replicas}')" = 2 ]; }
app_state() { [ "$(kubectl -n argocd get application three-tier -o jsonpath='{.status.sync.status}/{.status.health.status}/{.status.operationState.phase}')" = Synced/Healthy/Succeeded ]; }
wait_for() { local n=$1 i; shift; for ((i = 0; i < n; i++)); do "$@" >/dev/null 2>&1 && return; sleep 5; done; "$@"; }

probe() { # probe <namespace> <name> <javascript>: runs JS in a locked-down pod; succeeds only if the JS does
  local spec
  spec=$(jq -n --arg image "$image" --arg js "$3" '{spec:{automountServiceAccountToken:false,restartPolicy:"Never",
    securityContext:{runAsNonRoot:true,runAsUser:1000,seccompProfile:{type:"RuntimeDefault"}},
    containers:[{name:"probe",image:$image,command:["node","-e",$js],
      securityContext:{allowPrivilegeEscalation:false,readOnlyRootFilesystem:true,capabilities:{drop:["ALL"]}}}]}}')
  kubectl -n "$1" delete pod "$2" --ignore-not-found --wait >/dev/null 2>&1
  kubectl -n "$1" run "$2" --image="$image" --restart=Never --overrides="$spec" >/dev/null || return 1
  local phase="" i
  for ((i = 0; i < 40; i++)); do
    phase=$(kubectl -n "$1" get pod "$2" -o jsonpath='{.status.phase}'); case $phase in Succeeded | Failed) break ;; esac; sleep 2
  done
  kubectl -n "$1" logs "$2"; kubectl -n "$1" delete pod "$2" --wait=false >/dev/null
  [ "$phase" = Succeeded ]
}
# JS helpers. A short pause lets the network policy attach to the new pod.
reaches() { echo "setTimeout(()=>fetch('$1',{signal:AbortSignal.timeout(6000)}).then(r=>{console.log(r.status);process.exit(0)},e=>{console.log(String(e));process.exit(1)}),8000)"; }
blocked() { echo "setTimeout(()=>fetch('$1',{signal:AbortSignal.timeout(6000),method:'${2:-GET}'}).then(r=>{console.log('REACHED',r.status);process.exit(1)},e=>{console.log(String(e));process.exit(0)}),8000)"; }

echo "== deployment"
check "nodes are Ready" kubectl wait --for=condition=Ready nodes --all --timeout=60s
check "Argo CD: Synced, Healthy, last sync succeeded" wait_for 60 app_state
check "backend and frontend are fully available" kubectl -n $ns wait --for=condition=Available deployment --all --timeout=120s
check "migrations completed" kubectl -n $ns wait --for=condition=Complete job/migrate --timeout=5s
check "smoke test signed in through the whole stack" kubectl -n $ns wait --for=condition=Complete job/smoke --timeout=5s

echo "== GitOps"
kubectl -n $ns scale deployment/backend --replicas=3 >/dev/null
check "Argo CD reverts a manual change" wait_for 36 two_replicas

echo "== network"
# Looked up only now: on a first release the Deployment does not exist when this script starts.
image=$(kubectl -n $ns get deployment backend -o jsonpath='{.spec.template.spec.containers[0].image}')
b=http://backend.$ns.svc.cluster.local:8080/healthz
f=http://frontend.$ns.svc.cluster.local:8080/healthz
# Probes run at the same time. The first is the control: it shows the blocks below are real.
d=$(mktemp -d)
( check "control: another namespace can reach the frontend" probe default p-front "$(reaches "$f")" >"$d/1"; exit $fail ) & a=$!
( check "backend is unreachable from another namespace" probe default p-back "$(blocked "$b")" >"$d/2"; exit $fail ) & a="$a $!"
( check "an unlisted pod in the app namespace cannot reach the internet" probe $ns p-net "$(blocked https://example.com)" >"$d/3"; exit $fail ) & a="$a $!"
( check "pods cannot take the node's AWS credentials (IMDS)" probe default p-imds "$(blocked http://169.254.169.254/latest/api/token PUT)" >"$d/4"; exit $fail ) & a="$a $!"
for p in $a; do wait "$p" || fail=1; done
cat "$d"/*

echo "== access and data"
refute "privileged pods are rejected" kubectl -n $ns run bad --image=busybox --privileged --dry-run=server
refute "app service account cannot read Secrets" kubectl auth can-i get secrets -n $ns --as=system:serviceaccount:$ns:backend
check "no Kubernetes Secrets in the app namespace" test -z "$(kubectl -n $ns get secrets -o name)"
check "database is private, encrypted and allows IAM login" test "$(aws rds describe-db-instances --db-instance-identifier eks3tier --query 'DBInstances[0].[PubliclyAccessible,StorageEncrypted,IAMDatabaseAuthenticationEnabled]' --output text | tr '\t' ,)" = False,True,True
check "every app image is pinned by digest" test -z "$(kubectl -n $ns get deployments -o jsonpath='{range .items[*]}{.spec.template.spec.containers[0].image}{"\n"}{end}' | grep -v @sha256:)"
check "nothing is exposed by a public load balancer Service" test -z "$(kubectl get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.name}{end}')"
exit $fail
