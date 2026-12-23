# 5. Design decisions, challenges and lessons learned

## Key decisions

| Decision | Why |
|---|---|
| **One multi-stage YAML pipeline** (Build → Docker → Deploy) instead of a classic Build + Release | Pipeline-as-code reviewed in PRs. The `deployment` job + **Environment** gives what classic Releases gave (approvals, deployment history), and stages share artifacts and variables. |
| **Image built from the pipeline's `dotnet publish` artifact** (`--target prebuilt`) | The binaries that passed the tests are exactly the ones that ship. The Build stage produces the containerisation artifact (Task 1); the Dockerfile still has a self-contained target for local use. |
| **Multi-arch image (amd64 + arm64)** | Hosted agents are amd64; Minikube on Apple Silicon is arm64. The .NET output is framework-dependent (architecture-neutral IL), so the `prebuilt` stage is only a `COPY` onto a multi-arch base: no QEMU emulation and no slowdown. |
| **SemVer from an Azure Pipelines `counter`** (`1.0.N`, `1.0.N-ci.<sha>` on branches) | Immutable, human-readable tags. `sha-<commit>` traces an image back to its source, and `latest` is only a convenience pointer that is never deployed. |
| **Deploy by `tag@digest`** | Even if someone re-pushes a tag, the cluster runs the exact bytes the pipeline built and scanned. |
| **Chiseled, non-root runtime image** | No shell or package manager (smaller attack surface, fewer CVEs), runs as the non-root `app` user (UID 1654), read-only root FS. Compatible with the `restricted` Pod Security Standard. |
| **`deploy.sh` in the repo instead of only the `KubernetesManifest` task** | The same deploy logic runs locally and in CI, and it's easy to read and test. Adds a server-side dry-run, diff, auto-rollback and a version-asserting smoke test. Credentials come from an Azure DevOps Secure File, never the agent's own kubeconfig. |
| **No CPU limit, memory limit only** | CPU limits cause CFS throttling and latency spikes even when the node is idle; requests already guarantee a fair share. Memory isn't compressible, so a limit protects the node. |
| **HPA owns `replicas`** (field omitted in the Deployment) | Otherwise every `kubectl apply` would reset the replica count and fight the autoscaler. |
| **Self-hosted agent only where needed** | Microsoft-hosted agents for CI, the self-hosted agent only for Deploy (it's the only thing that can reach the local cluster). A parameter switches everything to self-hosted if there are no hosted minutes. |

## Challenges & how I solved them

1. **Azure DevOps refuses a local cluster as a service connection.** Minikube's API is on
   `127.0.0.1`: Microsoft-hosted agents can't reach it, and Azure DevOps *rejects* any service
   endpoint that resolves to loopback (not just verification: it won't save). → A self-hosted
   agent on the same machine runs the Deploy stage, and the kubeconfig is a **Secure File**
   downloaded only for that job. On AKS a regular Kubernetes service connection is the right choice.
2. **No hosted parallelism on new organisations.** Free Microsoft-hosted minutes require a
   grant request that takes a few days. → The `useSelfHostedForCI` parameter runs every
   stage on the self-hosted agent without editing YAML.
3. **CPU architecture mismatch.** Images built on amd64 agents fail on arm64 Minikube with
   `exec format error`. → Multi-platform buildx, and the framework-dependent publish avoids
   emulation.
4. **Kubeconfig with embedded vs file-referenced certs.** Minikube's kubeconfig points at
   cert files on disk. → `kubectl config view --minify --flatten --context minikube` for the
   secure file.
5. **macOS killed the agent (`Killed: 9`).** The downloaded agent binaries carried the
   Gatekeeper quarantine flag. → `xattr -dr com.apple.quarantine ~/azagent`.
6. **A developer machine with other (production) clusters in its kubeconfig.**
   → `minikube start --keep-context`, every command pins `--context minikube`, and
   `deploy.sh` refuses to run if the target context isn't the expected one.
7. **No shell in the chiseled image**, so the usual `preStop: exec: sleep 5` won't work.
   → The native `lifecycle.preStop.sleep` action (Kubernetes ≥ 1.30).
8. **`restricted` Pod Security Standard.** The in-cluster load-test pod (curl image) didn't meet
   it. → Load generators run in a separate `loadtest` namespace. The app namespace keeps the
   strict policy.
9. **HPA showing `<unknown>` right after the cluster starts.** metrics-server needs ~1-2 min
   to collect its first samples. → Expected; the HPA scaled 2 → 3 once metrics arrived.
10. **Tests caught real bugs.** The template's `C→F` conversion truncated (100°C → 211°F)
   and a temperature-band expectation was wrong. Both were fixed before the first commit of
   the API, which shows why the tests gate the image build.

11. **Metric label collision.** prometheus-net's route label `endpoint` clashes with the
    Prometheus Operator's `endpoint` target label, so the per-route panel showed a single
    `http` series. → Query `exported_endpoint`. Found only by checking the dashboard against
    live data.
12. **Prometheus didn't pick up the new ServiceMonitor** for several minutes after install
    (the config secret had the job, but the reloader never fired). → Restarting the Prometheus
    pod fixed it. Worth knowing before a live demo.

13. **Code coverage task failed on the Mac agent** ("Bad CPU type in executable").
    `PublishCodeCoverageResults@2` ships only an x64 binary for macOS, and this Apple Silicon
    Mac has no Rosetta. → On ARM64 macOS agents the pipeline generates the report with
    ReportGenerator (native, with `DOTNET_ROLL_FORWARD=Major`), prints the summary in the run
    summary and publishes the HTML as a `coverage-report` artifact; Linux agents still use the
    built-in task. Result: 95.4% line / 80% branch coverage.

14. **`docker: unknown command: docker buildx` in the pipeline**, although it works in a
    terminal. The `Docker@2` login task points `DOCKER_CONFIG` at a temporary folder, and Docker
    Desktop on macOS discovers the buildx plugin through `~/.docker`. → The step links
    `docker-buildx` into the temporary config's `cli-plugins/` and uses a throwaway, per-run
    builder (`ci-<BuildId>`) that is removed on exit.

## What I'd add for production

- GitOps (Argo CD / Flux) for cluster state, with the pipeline only building and bumping the image tag.
- Helm or Kustomize overlays per environment (dev/stage/prod) instead of `sed` image substitution.
- Progressive delivery: canary or blue-green via Argo Rollouts / Flagger, gated on the Prometheus error-rate SLO.
- Image signing (cosign / Notation) + an admission policy (Kyverno / Gatekeeper) that only allows signed images from the registry.
- Workload identity + Key Vault CSI for secrets, NetworkPolicies (default deny), Ingress with TLS (cert-manager).
- SBOM generation (`docker buildx --sbom`), and Dependabot/Renovate for base image + NuGet updates.
