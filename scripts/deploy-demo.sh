#!/usr/bin/env bash
# Demo GitOps multicloud: o Argo CD sincroniza um app simples nos 2 workloads.
# Rode com o Strata DESLIGADO (RAM apertada). 8080 e reservado pelo Strata.
# Requere os clusters de pe: rode ./scripts/bring-up-all.sh antes.
set -euo pipefail
export DOCKER_HOST=unix:///var/run/docker.sock

MGMT=k3d-layer0-mgmt
REPO_PATH=workloads-demo

echo "==> [1/5] Verificando clusters"
for ctx in k3d-layer0-mgmt k3d-workload-app k3d-workload-app-2; do
  kubectl --context "$ctx" get nodes >/dev/null 2>&1 || {
    echo "  $ctx fora de pe. Rode ./scripts/bring-up-all.sh primeiro."; exit 1; }
done

echo "==> [2/5] Registrando workloads como destinos no Argo"
register() {
  local name=$1 dns=$2
  local kc; kc=$(k3d kubeconfig get "$name")
  local ca cert key
  ca=$(echo "$kc"   | awk '/certificate-authority-data:/{print $2}')
  cert=$(echo "$kc" | awk '/client-certificate-data:/{print $2}')
  key=$(echo "$kc"  | awk '/client-key-data:/{print $2}')
  local cfg="{\"tlsClientConfig\":{\"caData\":\"$ca\",\"certData\":\"$cert\",\"keyData\":\"$key\"}}"
  kubectl --context "$MGMT" -n argocd create secret generic "cluster-${name}" \
    --from-literal=name="$name" \
    --from-literal=server="https://${dns}:6443" \
    --from-literal=config="$cfg" \
    --dry-run=client -o yaml \
    | kubectl --context "$MGMT" apply --server-side --force-conflicts -f - >/dev/null
  kubectl --context "$MGMT" -n argocd label secret "cluster-${name}" \
    argocd.argoproj.io/secret-type=cluster --overwrite >/dev/null
}
register workload-app     k3d-workload-app-server-0
register workload-app-2   k3d-workload-app-2-server-0

echo "==> [3/5] Semeando manifestos demo no repo ledger.git"
kubectl --context "$MGMT" -n gitops wait --for=condition=available deployment/git-daemon --timeout=120s >/dev/null 2>&1 \
  || echo "  aviso: git-daemon nao ficou available em 120s; tentando mesmo assim"
kubectl --context "$MGMT" -n gitops port-forward svc/git-daemon 9418:9418 >/dev/null 2>&1 &
pf=$!
tmp=$(mktemp -d)
ok=0
for i in $(seq 1 12); do
  if git clone git://127.0.0.1:9418/ledger.git "$tmp/repo" >/dev/null 2>&1; then ok=1; break; fi
  sleep 3
done
[ "$ok" = 1 ] || { echo "  git clone falhou (git-daemon fora?)"; kill "$pf" 2>/dev/null; rm -rf "$tmp"; exit 1; }
mkdir -p "$tmp/repo/manifests" "$tmp/repo/$REPO_PATH"
cp v4-layer0-control-plane/gitops/manifests/*.yaml "$tmp/repo/manifests/"
cp v4-layer0-control-plane/gitops/workloads-demo/*.yaml "$tmp/repo/$REPO_PATH/"
git -C "$tmp/repo" add -A
git -C "$tmp/repo" -c user.email=lab@local -c user.name=lab commit -m "demo flow multicloud" >/dev/null 2>&1 || true
git -C "$tmp/repo" push origin HEAD:refs/heads/master >/dev/null 2>&1 || git -C "$tmp/repo" push origin HEAD >/dev/null 2>&1
kill "$pf" 2>/dev/null || true
rm -rf "$tmp"

echo "==> [4/5] Criando uma Application por workload"
create_app() {
  local name=$1 cluster=$2
  kubectl --context "$MGMT" apply -f - <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: ${name}
  namespace: argocd
spec:
  project: default
  source:
    repoURL: git://git-daemon.gitops.svc.cluster.local:9418/ledger.git
    targetRevision: master
    path: ${REPO_PATH}
  destination:
    name: ${cluster}
    namespace: flow-demo
  syncPolicy:
    automated: {prune: true, selfHeal: true}
    syncOptions: [CreateNamespace=true]
EOF
}
create_app flow-demo-workload-app     workload-app
create_app flow-demo-workload-app-2   workload-app-2

echo "==> [5/5] Status inicial (acompanhe em http://localhost:8084)"
kubectl --context "$MGMT" -n argocd get applications \
  -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status