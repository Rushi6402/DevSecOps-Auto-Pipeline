# DevSecOps Auto Pipeline: Zero-Trust GitOps & Supply Chain Security

An end-to-end, fully local platform where **no container image can run in production unless it was built by the trusted CI workflow, passed a CVE gate, was cryptographically signed, and was verified at admission.** Releases roll out as metric-gated canaries and **roll back automatically** when the error rate rises.

Runs entirely on a local `kind` cluster. No cloud account needed.

---

## Highlights

- **Trivy CVE gate**: CI fails on any fixable CRITICAL vulnerability before anything is pushed.
- **Keyless signing**: images are signed with Sigstore Cosign using short-lived GitHub OIDC identities, logged in the Rekor transparency log. No private keys to leak.
- **SBOM attestation**: a CycloneDX SBOM is generated and attached to the image as a signed attestation.
- **Admission enforcement**: a Kyverno `ImageValidatingPolicy` rejects any pod in `production` that is not signed by this repository's CI workflow.
- **GitOps delivery**: CI commits the signed image digest to Git, and ArgoCD syncs it to the cluster.
- **Progressive delivery**: Argo Rollouts runs a 20% -> 50% -> 100% canary, and a Prometheus `AnalysisTemplate` aborts and rolls back if the 5xx rate exceeds 5%.

---

## Architecture

```mermaid
flowchart LR
    Dev["Developer<br/>git push to app/"] --> CI

    subgraph CI["GitHub Actions CI"]
        direction TB
        B["1. Build image"] --> T["2. Trivy scan<br/>fail on CRITICAL"]
        T --> P["3. Push to GHCR"]
        P --> S["4. Cosign keyless sign<br/>GitHub OIDC"]
        S --> SB["5. SBOM + attestation<br/>CycloneDX"]
        SB --> G["6. Commit signed digest<br/>to deploy/rollout"]
    end

    CI --> Git[("Git repository<br/>desired state")]
    CI --> Reg[("GHCR<br/>image + signature")]
    Rekor[("Rekor<br/>transparency log")]
    S -.-> Rekor

    subgraph K8s["kind Kubernetes cluster"]
        direction TB
        Argo["ArgoCD<br/>syncs Git to cluster"] --> Kyv
        Kyv{"Kyverno<br/>ImageValidatingPolicy<br/>signature valid?"}
        Kyv -- "yes" --> Roll["Argo Rollouts<br/>canary 20 / 50 / 100%"]
        Kyv -- "no" --> Deny["Pod rejected"]
        Roll --> App["demo-app pods"]
        Prom["Prometheus"] --> AT["AnalysisTemplate<br/>5xx rate under 5%?"]
        App -- "/metrics" --> Prom
        AT -- "fail" --> RB["Abort + rollback<br/>stable pods keep serving"]
        AT -- "pass" --> Roll
    end

    Git --> Argo
    Reg --> Kyv
    Rekor -.-> Kyv
```

---

## Delivery flow

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer
    participant GH as GitHub Actions
    participant Reg as GHCR
    participant Git as Git (deploy/)
    participant Argo as ArgoCD
    participant Kyv as Kyverno
    participant RO as Argo Rollouts
    participant Prom as Prometheus

    Dev->>GH: push change to app/
    GH->>GH: build image, Trivy scan (CRITICAL gate)
    GH->>Reg: push image by digest
    GH->>Reg: Cosign keyless sign + SBOM attestation
    GH->>Git: commit new digest [skip ci]
    Argo->>Git: detect change, sync
    Argo->>Kyv: create Pod in production
    Kyv->>Reg: verify signature and identity
    Kyv-->>Argo: admit (or deny if unsigned)
    Argo->>RO: new revision, start canary 20%
    RO->>Prom: query canary error rate
    alt error rate under 5%
        RO->>RO: promote 50%, then 100%
    else error rate over 5%
        RO->>RO: abort, scale canary to 0, status Degraded
    end
```

---
| CI pipeline | ![CI](docs/screens/ci-pipeline.png) |



## Threat model and controls

| Threat | Risk | Control |
|---|---|---|
| Tampered or swapped image | Attacker overwrites a mutable tag with malicious code | Deploy by immutable SHA-256 digest; Kyverno verifies the exact digest |
| Leaked signing key | A stored private key is stolen and used to sign rogue images | Keyless OIDC signing; short-lived certificates logged in Rekor |
| Known critical CVEs | Vulnerable base image or library reaches production | Trivy gate fails CI on fixable CRITICAL findings before the push |
| Manual or rogue deploys | `kubectl run` of an arbitrary image | Kyverno denies every image not signed by this repo's `ci.yml` on `main` |
| Bad release | Code passes scans but returns HTTP 500s under load | Canary + Prometheus analysis with automatic rollback |
| Opaque dependencies | Unknown packages inside the image | CycloneDX SBOM attested to the image digest |

---

## Tech stack

| Area | Tools |
|---|---|
| CI | GitHub Actions |
| Registry | GitHub Container Registry (GHCR) |
| Scanning and SBOM | Aqua Trivy (CVE scan, CycloneDX SBOM) |
| Signing | Sigstore Cosign (keyless), Rekor |
| Admission control | Kyverno `ImageValidatingPolicy` |
| GitOps | ArgoCD |
| Progressive delivery | Argo Rollouts |
| Metrics | Prometheus (Helm chart) |
| Runtime | Docker, Kubernetes (kind) |
| Sample app | Python FastAPI with Prometheus metrics |

---

## Repository layout

```
.
├── app/
│   ├── main.py                  # FastAPI service (/health, /api/data, /metrics)
│   ├── requirements.txt
│   └── Dockerfile               # multi-stage, non-root
├── deploy/
│   ├── argocd-app.yaml          # ArgoCD Application (auto-sync, self-heal)
│   └── rollout/
│       ├── rollout.yaml         # Argo Rollout, canary strategy (digest set by CI)
│       ├── service.yaml
│       └── analysis.yaml        # AnalysisTemplate (Prometheus error rate)
├── policies/
│   └── verify-signed-images.yaml  # Kyverno ImageValidatingPolicy
├── docs/
│   └── screens/                 # demo screenshots
└── .github/workflows/ci.yml     # build, scan, push, sign, attest, update digest
```

---

## Prerequisites

Docker, `kubectl`, `kind`, `helm`, `cosign`, and the `kubectl-argo-rollouts` plugin. A GitHub account with Actions enabled, and the GHCR package set to **Public**.

---

## Setup

**1. Cluster and namespaces**
```bash
kind create cluster --name zt
kubectl create ns production
```

**2. ArgoCD**
```bash
kubectl create ns argocd
kubectl apply -n argocd --server-side -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-server
```

**3. Kyverno and the signature policy**
```bash
kubectl apply --server-side -f https://github.com/kyverno/kyverno/releases/latest/download/install.yaml
kubectl -n kyverno rollout status deploy/kyverno-admission-controller --timeout=180s
kubectl apply -f policies/verify-signed-images.yaml
```

**4. Argo Rollouts**
```bash
kubectl create ns argo-rollouts
kubectl apply -n argo-rollouts --server-side --force-conflicts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml
```

**5. Prometheus**
```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm install prometheus prometheus-community/prometheus -n monitoring --create-namespace \
  --set alertmanager.enabled=false \
  --set prometheus-pushgateway.enabled=false \
  --set prometheus-node-exporter.enabled=false \
  --set kube-state-metrics.enabled=false \
  --set server.global.scrape_interval=15s
```

**6. Deploy through ArgoCD**
```bash
kubectl apply -f deploy/argocd-app.yaml
kubectl -n argocd get application demo-app
```

---

## Demonstrations

### 1. Verify the signature
```bash
DIGEST=$(docker buildx imagetools inspect ghcr.io/rushi6402/devsecops-auto-pipeline:latest | awk '/^Digest:/{print $2}')
cosign verify ghcr.io/rushi6402/devsecops-auto-pipeline@$DIGEST \
  --certificate-identity "https://github.com/Rushi6402/DevSecOps-Auto-Pipeline/.github/workflows/ci.yml@refs/heads/main" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
Using a different workflow identity fails with `no matching signatures`.

### 2. Rogue pod is rejected
```bash
kubectl run rogue-nginx --image=nginx:latest -n production
```
Kyverno denies the request: the image has no valid signature from the trusted workflow.

### 3. Signed end-to-end delivery
Push a change under `app/`. CI builds, scans, signs, attests, and commits the new digest. ArgoCD syncs, Kyverno admits the signed image, and the canary promotes from 20% to 100%.

### 4. Automatic rollback
Start traffic, then set `SIMULATE_ERROR=true` in the Rollout pod template:
```bash
kubectl run load --image=curlimages/curl -n default --restart=Never -- \
  sh -c 'while true; do curl -s http://demo-app.production.svc.cluster.local/api/data >/dev/null; sleep 0.2; done'
kubectl apply -f deploy/rollout/
kubectl argo rollouts get rollout demo-app -n production --watch
```
The canary's 5xx rate exceeds 5%, the `AnalysisRun` fails, the rollout becomes `Degraded`, the canary scales down, and the stable pods keep serving.

### Useful Prometheus query
```
sum by (rollouts_pod_template_hash) (rate(http_requests_total{status="500"}[1m]))
/
sum by (rollouts_pod_template_hash) (rate(http_requests_total[1m]))
```

---

## Screenshots

| | |
|---|---|
| CI pipeline | ![CI](docs/screens/01-ci-green.png) |
| Signature verified | ![Verify](docs/screens/02-cosign-verify-ok.png) |
| Wrong identity rejected | ![Wrong identity](docs/screens/03-cosign-verify-fail.png) |
| Kyverno denies rogue pod | ![Kyverno deny](docs/screens/04-kyverno-deny.png) |
| Successful canary | ![Canary](docs/screens/05b-canary-success.png) |
| Automatic rollback | ![Rollback](docs/screens/06-auto-rollback.png) |
| Error rate in Prometheus | ![Prometheus](docs/screens/07-prometheus-error-rate.png) |
| ArgoCD synced | ![ArgoCD](docs/screens/08-argocd-synced.png) |

---

## Notes and limitations

- On `kind` there is no traffic router, so the canary weight is approximated by replica count (20% is 1 of 5 pods). A router such as NGINX ingress would give exact traffic splitting.
- The CI bot commits the new digest with `[skip ci]`, and the workflow only watches `app/**` and the workflow file, so there is no trigger loop.
- Kyverno v1.20 removed legacy `ClusterPolicy` execution, so the policy uses the newer `ImageValidatingPolicy` type.

## Roadmap

- Pin GitHub Actions by commit SHA.
- Require the SBOM attestation in the Kyverno policy.
- Add NGINX ingress for exact canary traffic splitting.
- Add a Grafana dashboard for canary health.

---

## Author

**Rushikesh Patil**: [GitHub](https://github.com/Rushi6402) · [LinkedIn](https://linkedin.com/in/rushikeshpatil858)
