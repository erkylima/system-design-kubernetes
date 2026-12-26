# Fase 4 — Camada Zero: GitOps, Crossplane e ESO

Cluster `k3d-layer0-mgmt`. O objetivo é demonstrar um **Control Plane** que opera por GitOps: os manifestos vivem no repositório como artefatos versionados e o Argo CD os sincroniza (não `kubectl apply` avulso).

## Versões instaladas

| Componente | Versão | Observação |
| :--- | :--- | :--- |
| Argo CD | helm `argo/argo-cd` (lean) | Application `ledger-layer0`, sync automated (`selfHeal` + `prune`) |
| Crossplane | v2.5.0 | XRD `apiextensions.crossplane.io/v2` (Pipeline-mode only); provider-kubernetes `v1.5.0` via XPKG |
| External Secrets Operator | v3.0.0 | ClusterSecretStore (fake) + ExternalSecret |
| git server | `bitnami/git` (git daemon) | `--export-all --base-path=/repos`, porta 9418 |

> **Nota Crossplane:** a Composition v2 é Pipeline-mode only (sem `resources`/`writeConnectionSecretToReference` clássicos; `claims` não suportados). O provisionamento Crossplane跨-cluster foi des-scopado; o control plane é demonstrado via Argo CD + ESO, e o Crossplane fica instalado/documentado.

## Fluxo GitOps (artefatos no repo)

Os manifestos GitOps ficam no bare repo `ledger.git` (servido pelo git daemon) e o Argo CD sincroniza a partir deles:

- `manifests/namespace.yaml` → `team-checkout-staging`
- `manifests/cluster-secret-store.yaml` → ClusterSecretStore `kubernetes` (fake, valores sintéticos)
- `manifests/external-secret.yaml` → ExternalSecret `ledger-db-credentials`
- `manifests/configmap.yaml` → `platform-endpoints`

A Application é bootstrapeada via CLI (chicken-and-egg do GitOps: o primeiro Application não pode ser gerido por si mesmo). Os payloads, porém, são todos geridos pelo Argo CD a partir do repo.

## Provas

- **4.A — fluxo ponta a ponta:** repo → Argo CD sync → ESO resolve. `sync=Synced health=Healthy`; ExternalSecret `ledger-db-credentials` resolve (`secret synced`, username `ledger`).
- **4.B — drift → autoreconciliação:** drift no ConfigMap (`LEDGER_DB_PORT=9999` live) revertido pelo `selfHeal` para `5432`, `sync=Synced`.
- **4.C — blast radius:** control plane (argocd-server, argocd-repo-server, external-secrets) em `replicas=0`; a V3 (data plane, bridge `8002`) continua `health=200` e aceita **30/30** transações (`202`). Control plane down não afeta o data plane.
- **4.D — orphan:** deletar a Application com `--cascade=false` deixa os recursos gerenciados órfãos (sobrevivem) — adoção segura / break-glass em DR/failover.

## Decisões de arquitetura

- **GitOps como fonte da verdade:** manifestos versionados no repo; Argo CD reconcilia (selfHeal + prune). Mudanças ad-hoc via CLI são revertidas.
- **Blast radius isolado:** o control plane pode cair sem derrubar o data plane (V3) — demonstrado em 4.C.
- **Adoção segura:** `--cascade=false`/Orphan permite assumir recursos existentes sem destruí-los (4.D).
- **Segurança no Git:** `.gitignore` e commits nunca incluem kubeconfigs, tokens ou senhas em texto claro (a senha do admin do Argo CD fica no secret do cluster, não no repo).
- **TLS:** `insecure-skip-tls-verify` apenas no lab local; em produção, CA pinning/mTLS.

## Como abrir as UIs

```bash
bash scripts/03-open-web-uis.sh
# Argo CD -> http://localhost:8084 (admin / secret argocd-initial-admin-secret)
```