# High-Scale Transaction Ledger & Multi-Cloud Control Plane (IDP)

Laboratório local e reprodutível desenvolvido para demonstrar uma **evolução arquitetural ** — saindo de um monolito síncrono (**V1**) até um **Control Plane Multi-Cloud em Camada Zero** com GitOps e Crossplane (**V4**), rodando isolado em dois clusters `k3d` dentro da rede Docker `platform-lab`.

---

## 🏗️ Visão Geral da Evolução (V1 → V4)

| Estágio | Foco Arquitetural | Ambiente | Principais Componentes |
| :--- | :--- | :--- | :--- |
| **V1** | Baseline Síncrona (ACID) | Docker Compose | PostgreSQL 16 (`accounts`, `transactions`) |
| **V2** | Escala Event-Driven | `k3d: workload-app` | Strimzi Kafka (KRaft), Redis, Kafka UI, particionamento por `account_id` |
| **V3** | Resiliência & Day-2 K8s | `k3d: workload-app` | Idempotência (`SETNX` + `UNIQUE`), Retry/DLQ, KEDA, PDB, NetworkPolicy, Prometheus/Grafana |
| **V4** | Camada Zero / IDP Multi-Cloud | `k3d: layer0-mgmt` | Argo CD (GitOps), Crossplane (`XRD`, `Composition`, `XRC`), External Secrets Operator (ESO) |

---

## 🚀 Ordem de Execução do Laboratório

Execute os scripts na ordem abaixo a partir da raiz de `system-design-lab/`:

```bash
# 1. Configura sysctl, cria rede Docker 'platform-lab' e sobe os clusters 'layer0-mgmt' e 'workload-app'
bash scripts/00-setup-k3d-clusters.sh

# 2. Instala Strimzi (Kafka KRaft), KEDA, Prometheus/Grafana e namespace payments no 'workload-app'
bash scripts/01-install-workload-stack.sh

# 3. Instala Argo CD, Crossplane e External Secrets Operator no 'layer0-mgmt'
bash scripts/02-install-layer0-stack.sh

# 4. Sobe todos os port-forwards das Web UIs e exibe os links (Ctrl+C encerra tudo limpo)
bash scripts/03-open-web-uis.sh
```

> **Comunicação entre clusters:** dentro do Docker, o Crossplane no `layer0-mgmt` acessa a API do `workload-app` via DNS interno `https://k3d-workload-app-server-0:6443` (nunca `127.0.0.1`).

---

## 🌐 Interfaces Web (Web UIs)

| Ferramenta | Cluster k3d | Namespace | URL Local | Credenciais |
| :--- | :--- | :--- | :--- | :--- |
| **Argo CD** | `layer0-mgmt` | `argocd` | `https://localhost:8080` | `admin` / `kubectl --context k3d-layer0-mgmt -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" \| base64 -d` |
| **Grafana** | `workload-app` | `monitoring` | `http://localhost:3000` | `admin` / `prom-operator` |
| **Prometheus** | `workload-app` | `monitoring` | `http://localhost:9090` | Sem login |
| **Kafka UI** | `workload-app` | `kafka` | `http://localhost:8081` | Sem login |

---

## 🤖 MCPs Recomendados para Operação Agêntica do Lab

Como você já utiliza o **Chrome DevTools MCP** para navegação e inspeção visual nas Web UIs (Argo CD, Grafana, Prometheus e Kafka UI), estes MCPs fecham o ciclo completo de observabilidade e execução no terminal:

| MCP | Prioridade | Por que vale a pena no Lab |
| :--- | :--- | :--- |
| **Kubernetes MCP** (`mcp-server-kubernetes` ou `kubernetes-mcp-server`) | **Alta** | Permite ao agente inspecionar pods, logs, eventos, `XRDs`/`Claims` do Crossplane e trocar de contexto (`k3d-layer0-mgmt` ↔ `k3d-workload-app`) sem depender de comandos shell frágeis. |
| **Filesystem / Shell MCP** | **Alta** | Essencial para o Qwen4 ler `agents_v2_k3d_webui.md`, gerar manifestos nos caminhos exatos e rodar os `CHECK` (`bash -n`, `kubectl apply --dry-run`). |
| **Git / GitHub MCP** | **Média** | Útil na **Fase 4 (V4)** para validar o fluxo GitOps real com o Argo CD (commits, diffs e PRs de `Claims`). |
| **Postgres MCP** | **Média** | Ótimo para validar as fases **V1** e **V3** (testar a tabela `processed_transactions`, constraints `UNIQUE` e consultar saldo após processamento). |
| **Prometheus MCP** | **Opcional** | Permite ao agente consultar métricas (`Consumer Lag`, `URP`, latência P99) direto via PromQL durante testes de carga na V3. |
| **Chrome DevTools MCP** *(já em uso)* | **Alta** | Navegação agêntica nas Web UIs (`localhost:8080`, `3000`, `9090`, `8081`), inspeção de dashboards do Grafana e validação visual da árvore de sync do Argo CD. |

---

## 📂 Estrutura do Projeto

```text
system-design-lab/
├── README.md
├── docs/
│   ├── 00-requirements-and-math.md
│   └── 01-tradeoffs-script.md
├── scripts/
│   ├── 00-setup-k3d-clusters.sh
│   ├── 01-install-workload-stack.sh
│   ├── 02-install-layer0-stack.sh
│   └── 03-open-web-uis.sh
├── v1-monolith/
├── v2-kafka-event-driven/
├── v3-resilience-k8s/
└── v4-layer0-control-plane/
```

---

## ✅ Checklist de Validação Final

- [ ] `k3d cluster list` exibe `layer0-mgmt` e `workload-app` ativos na rede `platform-lab`.
- [ ] `kubectl --context k3d-workload-app get pods -n kafka` com Strimzi e Kafka UI `Running`.
- [ ] `kubectl --context k3d-layer0-mgmt get pods -n argocd` e `crossplane-system` `Running`.
- [ ] Todas as 4 Web UIs acessíveis via `scripts/03-open-web-uis.sh`.