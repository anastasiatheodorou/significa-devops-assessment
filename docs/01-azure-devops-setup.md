# 1. Azure DevOps setup: step by step

Everything below is a one-time setup. After it, every `git push` to `main` builds, tests,
publishes a versioned image and deploys it to Minikube with no manual steps.

> 📸 = take a screenshot here for the write-up / presentation. Save them in `docs/images/`.

## 1.1 Organisation & project

1. Go to <https://dev.azure.com> → **New organization** (free tier is enough).
2. **New project** → name `significa-devops-assessment`, Version control **Git**.
   - Tip: choose **Public** visibility so reviewers can open pipeline runs without an
     account (requires *Organization settings → Policies → Allow public projects*).
3. 📸 Project overview.

## 1.2 Repository

Azure Repos hosts the code (Task 1). A public GitHub mirror carries the visible commit history
for the submission.

```bash
cd significa-devops-assessment
git remote add azure https://dev.azure.com/<org>/significa-devops-assessment/_git/sampleapp
git remote add origin https://github.com/<you>/significa-devops-assessment.git
git push azure main
git push origin main
```

(Create the `sampleapp` repo first under *Repos → Files → New repository*, uncheck "Add README".)

## 1.3 Agents: the parallelism catch

| Agent | Used for | Notes |
|---|---|---|
| Microsoft-hosted `ubuntu-latest` | Build & Test, Docker | **New orgs have 0 hosted parallel jobs** until the free grant is approved (<https://aka.ms/azpipelines-parallelism-request>, takes ~2-3 business days). |
| Self-hosted (the Mac running Minikube) | Deploy (always), or everything | 1 free self-hosted parallel job. Required for Deploy: Azure's cloud can't reach `127.0.0.1`. |

The parameter **"Run Build/Docker stages on the self-hosted agent"** defaults to `true`
(CI-triggered runs always use the defaults). Once the hosted grant arrives, set its default
to `false` to run Build/Docker on `ubuntu-latest` and keep only Deploy on the Mac.

### Install the self-hosted agent (macOS, Apple Silicon)

1. *User settings → Personal access tokens* → New token, scope **Agent Pools (Read & manage)**.
2. *Organization settings → Agent pools → Default → New agent → macOS → ARM64*, then:

```bash
mkdir ~/azagent && cd ~/azagent
tar zxvf ~/Downloads/vsts-agent-osx-arm64-*.tar.gz
./config.sh --url https://dev.azure.com/<org> --auth pat --token <PAT> --pool Default --agent $(hostname -s) --acceptTeeEula
./run.sh            # or: ./svc.sh install && ./svc.sh start  (runs as a launchd service)
```

3. The agent needs `docker`, `dotnet`, `kubectl` and `curl` on its `PATH`.
   If running as a service, add `/opt/homebrew/bin:/usr/local/bin` to `~/azagent/.path`.
4. 📸 Agent pool showing the agent **Online**.

## 1.4 Docker Hub

1. Create the repository `<dockerhub-user>/sampleapp` (public).
2. *Account settings → Personal access tokens* → Read & Write token.
3. Azure DevOps → *Project settings → Service connections → New → Docker Registry → Docker Hub*
   - Docker ID + the token, name **`dockerhub`**.

## 1.5 Cluster credentials: Secure File (not a service connection)

Azure DevOps **rejects Kubernetes service connections whose URL resolves to a loopback
address** ("The URL resolves to a loopback or localhost address. This address is not allowed
for use in a Service Endpoint"), and Minikube's API server is on `https://127.0.0.1:<port>`.
So the kubeconfig is stored as a **Secure File** instead: encrypted at rest, authorised per
pipeline, downloaded to the agent only for the Deploy job and deleted when the job ends.

1. Export a self-contained kubeconfig containing **only** the minikube context, with certs
   embedded (the default one references cert *files*):
   ```bash
   kubectl config view --context minikube --minify --flatten --raw > ~/minikube.kubeconfig
   chmod 600 ~/minikube.kubeconfig
   ```
2. *Pipelines → Library → Secure files → + Secure file* → upload `minikube.kubeconfig`
   (the name must match `azure-pipelines.yml`).
3. Open it → *Pipeline permissions* → authorise the pipeline (or approve the prompt on the first run).
4. `rm ~/minikube.kubeconfig`: it contains admin credentials.

> ⚠️ Minikube's API port changes when Minikube restarts. After a restart, re-export and
> replace the secure file.

> Why not the agent's `~/.kube/config`? The pipeline gets exactly one cluster credential,
> managed and auditable in Azure DevOps, and `deploy.sh` additionally pins
> `--context minikube`, so a developer machine's other clusters can never be hit.
> With a cloud cluster (AKS) a normal Kubernetes service connection works and is preferred.

## 1.6 Environment (the "release" target)

*Pipelines → Environments → New environment* → name **`minikube`**, resource **None**.
- *Approvals and checks → Approvals*: add yourself. Deploys to Minikube now wait for a
  click, which gives you a gated release (📸 the approval prompt).
- The environment page shows deployment history: which run/commit is live (📸).

## 1.7 Create the pipeline

1. *Pipelines → New pipeline → Azure Repos Git → sampleapp → Existing Azure Pipelines YAML*
   → `/azure-pipelines.yml`.
2. *Variables → New variable*: `dockerHubNamespace` = your Docker Hub username.
3. Run. On first run, authorise the pipeline to use the `dockerhub` service connection,
   the `minikube.kubeconfig` secure file, the `Default` pool and the `minikube` environment when prompted.
4. 📸 The run summary showing the 3 stages, the **Tests** tab and the **Code Coverage** tab.

## 1.8 Triggers & branch policy

| Trigger | Behaviour |
|---|---|
| Push to `main` | Build & Test → Docker (`1.0.N`, `sha-xxxxxxx`, `latest`) → Deploy |
| Push to `feature/*`, `release/*`, `hotfix/*` | Build & Test → Docker (`1.0.N-ci.<sha>`), **no deploy** |
| Docs-only change (`docs/*`, `*.md`) | no run |
| Pull request into `main` | Build & Test only (no image push) |

For Azure Repos, PR validation is configured as a policy, not YAML:
*Repos → Branches → main → Branch policies → Build validation → add the pipeline* and require
a minimum of 1 reviewer. 📸

## 1.9 Verify a deployment

```bash
kubectl --context minikube -n sampleapp get deploy,pods,svc,hpa
kubectl --context minikube -n sampleapp rollout history deploy/sampleapp   # change-cause = pipeline run
curl $(minikube service sampleapp -n sampleapp --url)/api/info             # version == pipeline run number
```
📸 `/api/info` showing the version that matches the pipeline run name.

## 1.10 Pipeline at a glance

```yaml
stages:
- stage: Build          # ubuntu-latest (or self-hosted)
  # compute SemVer → dotnet restore/build/test → publish TRX + coverage
  # → dotnet publish → kubeconform → artifacts: app, manifests
- stage: Docker         # skipped for PRs
  # download `app` → buildx --platform linux/amd64,linux/arm64 --target prebuilt
  # → tags: 1.0.N, sha-xxxxxxx, latest(main) → push → Trivy (fail on CRITICAL)
- stage: Deploy         # main only, self-hosted pool, environment: minikube
  # DownloadSecureFile (kubeconfig) → scripts/deploy.sh image:tag@digest
  #   → server dry-run → apply → rollout status → (undo on failure) → smoke test version
```
