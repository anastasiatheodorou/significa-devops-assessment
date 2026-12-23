# CI/CD for a .NET App on Kubernetes (Azure DevOps → Docker Hub → Minikube)

Significa DevOps Engineer assessment. A .NET 10 web API is built, tested, containerised,
pushed and deployed to Kubernetes by a single multi-stage Azure Pipeline, with zero-downtime
rolling updates, autoscaling and Prometheus/Grafana monitoring.

```mermaid
flowchart LR
    dev[git push] --> repo[(Azure Repos<br/>sampleapp)]
    repo -- CI trigger --> B

    subgraph ADO[Azure Pipelines: azure-pipelines.yml]
      direction LR
      B["<b>Build & Test</b><br/>restore · build<br/>unit + integration tests<br/>coverage · publish<br/>kubeconform"]
      D["<b>Docker</b><br/>buildx amd64+arm64<br/>tag SemVer / sha / latest<br/>push · Trivy scan"]
      R["<b>Deploy</b> (main only)<br/>Environment: minikube<br/>apply · rollout status<br/>auto-rollback · smoke test"]
      B -- "artifacts: app, manifests" --> D --> R
    end

    D -- push --> hub[(Docker Hub<br/>sampleapp:1.0.N)]
    R -- "self-hosted agent<br/>kubectl" --> k8s
    hub -. pull .-> k8s

    subgraph k8s[Minikube: namespace sampleapp]
      direction TB
      svc[Service NodePort :30080] --> p1[Pod] & p2[Pod]
      hpa[HPA 2-6] -.-> p1
      pdb[PDB minAvailable 1] -.-> p2
    end

    k8s -- /metrics --> prom[Prometheus] --> graf[Grafana]
    prom --> am[Alertmanager]
```

## Assessment task map

| Task | Where |
|---|---|
| **1. Azure DevOps config**: project, repo, build pipeline, triggers, artifacts | [`azure-pipelines.yml`](azure-pipelines.yml) (Build stage), [docs/01-azure-devops-setup.md](docs/01-azure-devops-setup.md) |
| **2. Docker image**: Dockerfile, build in pipeline, versioned tags + metadata, push | [`Dockerfile`](Dockerfile), Docker stage |
| **3. K8s deployment**: cluster, manifests, release pipeline, apply/rollout, verify | [`k8s/`](k8s), [`scripts/deploy.sh`](scripts/deploy.sh), Deploy stage |
| **4. Monitoring**: tools + KPIs | [`monitoring/`](monitoring), [docs/03-monitoring.md](docs/03-monitoring.md) |
| **5. Documentation & presentation** | this README, [`docs/`](docs), [presentation](presentation/) |
| **Bonus: automated tests in CI** | [`tests/`](tests): 20 unit + in-memory integration tests, TRX + coverage published |
| **Bonus: probes & zero-downtime** | [docs/02-probes-and-zero-downtime.md](docs/02-probes-and-zero-downtime.md), [`scripts/zero-downtime-test.sh`](scripts/zero-downtime-test.sh) |
| **Bonus: HPA** | [`k8s/40-hpa.yaml`](k8s/40-hpa.yaml), [`scripts/hpa-load-test.sh`](scripts/hpa-load-test.sh) |
| **Bonus: multi-region failover** | [docs/04-multi-region-failover.md](docs/04-multi-region-failover.md) |

Design decisions and the problems I ran into: [docs/05-decisions-and-challenges.md](docs/05-decisions-and-challenges.md).

## Repository layout

```
├── azure-pipelines.yml          # CI/CD: Build & Test → Docker → Deploy
├── Dockerfile                   # multi-stage; `prebuilt` target used by CI
├── src/SampleApp.Api/           # .NET 10 minimal API (health, metrics, JSON logs)
├── tests/SampleApp.Tests/       # xUnit unit + WebApplicationFactory integration tests
├── k8s/                         # Namespace, ConfigMap, Deployment, Service, HPA, PDB
├── scripts/
│   ├── deploy.sh                # apply → rollout → rollback-on-failure → smoke test
│   ├── zero-downtime-test.sh    # proves 0 failed requests during a rollout
│   └── hpa-load-test.sh         # drives CPU load and watches the HPA scale out
├── monitoring/                  # kube-prometheus-stack install, ServiceMonitor, alerts, dashboard
├── docs/                        # setup guide, probes, monitoring, failover, decisions
└── presentation/                # slides
```

## The application

| Endpoint | Purpose |
|---|---|
| `GET /` | hello |
| `GET /api/info` | version, git commit, host (pod) name: used to verify *which* build is live |
| `GET /api/weatherforecast?days=N` | sample business endpoint (validates 1-14) |
| `GET /health/startup` | startup probe: fails until warm-up completes |
| `GET /health/ready` | readiness probe: fails during warm-up **and as soon as SIGTERM arrives** |
| `GET /health/live` | liveness probe: process-only check |
| `GET /metrics` | Prometheus: request rate, duration histogram, in-flight, .NET runtime |

## Quick start (local, no Azure DevOps needed)

Prerequisites: Docker, .NET 10 SDK, kubectl, minikube, helm.

```bash
# 1. Tests
dotnet test SampleApp.slnx

# 2. Cluster (--keep-context: don't change your current kubectl context)
minikube start --keep-context --driver=docker --cpus=4 --memory=6g --addons=metrics-server

# 3. Build the image and load it into minikube
docker build -t sampleapp:1.0.0-local --build-arg VERSION=1.0.0-local .
minikube image load sampleapp:1.0.0-local

# 4. Deploy + verify (same script the pipeline runs)
scripts/deploy.sh sampleapp:1.0.0-local 1.0.0-local

# 5. Open it
minikube service sampleapp -n sampleapp --url

# 6. Optional: prove zero-downtime and autoscaling
docker build -t sampleapp:1.0.1-local --build-arg VERSION=1.0.1-local . && minikube image load sampleapp:1.0.1-local
scripts/zero-downtime-test.sh sampleapp:1.0.1-local 1.0.1-local
scripts/hpa-load-test.sh

# 7. Optional: monitoring
monitoring/install.sh
kubectl --context minikube -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
```

For the full Azure DevOps setup (project, repo, service connections, self-hosted agent,
environment, approvals), follow [docs/01-azure-devops-setup.md](docs/01-azure-devops-setup.md).

## Verified results

### Local checks (Minikube, Kubernetes v1.37, arm64)

| Check | Result |
|---|---|
| `dotnet test` | 20 passed, 0 failed |
| kubeconform (strict) | 6/6 manifests valid |
| Deploy under `restricted` Pod Security Standard | ✅ 2/2 pods Ready, smoke test serves expected version |
| Rolling update under continuous traffic (`zero-downtime-test.sh`) | **1,282 requests, 0 failures** |
| HPA under load (`hpa-load-test.sh`) | CPU 80% of request → scaled **2 → 3** replicas |
| Failed rollout (designed behaviour) | `deploy.sh` times out → `kubectl rollout undo` → pipeline fails |

### Azure DevOps pipeline (run 1.0.7, triggered by a push)

| Check | Result |
|---|---|
| Trigger | Push of commit `3469e6e` to `main` started the run automatically (Batched CI) |
| Build & Test | 20/20 tests passed · line coverage **97.5%**, branch 80%, method 100% |
| Image | `anastheodo/sampleapp:1.0.7`, `sha-3469e6e`, `latest`: **linux/amd64 + linux/arm64** |
| Deploy | Approval check on the `minikube` environment → rollout by `tag@digest` → smoke test asserted version `1.0.7` |
| **Zero downtime, for real** | An in-cluster client sent a request every ~50 ms for 15 min while the pipeline rolled 1.0.6 → 1.0.7: **15,383 requests, 0 failures** |
| Traceability | `kubectl rollout history` → `Azure Pipelines run 1.0.7 (3469e6e…)`; `/api/info` → `{"version":"1.0.7","commit":"3469e6e"}` |

## Evidence (screenshots)

| | |
|---|---|
| **Push → automatic CI run** ![CI trigger](docs/images/01-ci-trigger.png) | **Run 1.0.7: all three stages green** ![Pipeline run](docs/images/02-pipeline-run.png) |
| **Gated release: approval on the `minikube` environment** ![Approval](docs/images/03-approval.png) | **20/20 tests published** ![Tests](docs/images/04-tests.png) |
| **Environment deployment history** ![Environment](docs/images/06-environment.png) | **Docker Hub tags (SemVer, sha, latest)** ![Docker Hub tags](docs/images/07a-dockerhub-tags.png) |
| **Multi-platform image: amd64 + arm64** ![Multi-arch](docs/images/07c-dockerhub-multiarch.png) | **Chiseled image layers** ![Layers](docs/images/07b-dockerhub-layers.png) |
| **Self-hosted agent online** ![Agent](docs/images/08-agent.png) | **Kubeconfig as a Secure File** ![Secure file](docs/images/09-secure-file.png) |
| **Docker Hub service connection** ![Service connection](docs/images/10-service-connection.png) | **Azure Repos: incremental commit history** ![Azure Repos](docs/images/11-azure-repo.png) |
| **Live app reports the pipeline's version and commit** ![api/info](docs/images/12-api-info.png) | **Branch policy on `main`: PR + reviewer + build validation** ![Branch policy](docs/images/13-branch-policy.png) |

Coverage summary from the run: [`docs/images/05-coverage-summary.txt`](docs/images/05-coverage-summary.txt).
