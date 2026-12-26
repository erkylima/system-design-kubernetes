# V4 — Camada Zero (Control Plane)

Artefatos observáveis do Control Plane no cluster `k3d-layer0-mgmt`. Tudo versionado aqui; nada é aplicado avulso via CLI (exceto o bootstrap da Application, chicken-and-egg do GitOps).

## Estrutura

| Dir | Conteúdo | Papel |
| :--- | :--- | :--- |
| `gitops/manifests/` | namespace, ClusterSecretStore (fake), ExternalSecret, ConfigMap | **Fonte da verdade GitOps** — o Argo CD sincroniza estes manifestos a partir do repo `ledger.git` |
| `argocd/application.yaml` | Application `ledger-layer0` | Bootstrap (criado via CLI); sync automated `selfHeal` + `prune` |
| `git-server/git-daemon.yaml` | Deployment + Service `bitnami/git` (daemon, porta 9418) | Host do repo bare que o Argo CD lê |
| `crossplane/provider.yaml` | Provider (XPKG) `provider-kubernetes:v1.5.0` | Provider Crossplane |
| `crossplane/providerconfig.yaml` | ProviderConfig `workload-app` | Credenciais via Secret `workload-app-kubeconfig` |

## Fluxo GitOps

`git-server` (daemon) → bare repo `ledger.git` → Argo CD `ledger-layer0` sincroniza `gitops/manifests/` → ESO resolve o ExternalSecret.

A Application é bootstrapeada via CLI (o primeiro Application não pode ser gerido por si mesmo); os payloads são todos geridos pelo Argo CD a partir do repo.

## Segurança

O kubeconfig do `workload-app` (credencial) **não** vai para o repo — fica apenas no Secret `workload-app-kubeconfig` do cluster. A senha do admin do Argo CD fica no secret `argocd-initial-admin-secret`, nunca no repo. `insecure-skip-tls-verify` só no lab local; em produção, CA pinning/mTLS.

## Crossplane (des-scopado)

Crossplane v2.5.0 usa Composition v2 Pipeline-mode only (sem `resources`/`writeConnectionSecretToReference` clássicos; `claims` não suportados). O provisionamento Crossplane跨-cluster foi des-scopado; o control plane é demonstrado via Argo CD + ESO. O Crossplane fica instalado e documentado.