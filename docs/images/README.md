# Screenshots

Evidence from Azure DevOps pipeline run 1.0.7 and Docker Hub, embedded in the main
[README](../../README.md#evidence-screenshots).

| File | Shows |
|---|---|
| 01-ci-trigger.png | Push to `main` triggering the pipeline (Batched CI) and the run history |
| 02-pipeline-run.png | Run 1.0.7: Build & Test → Build & push image → Deploy to Minikube |
| 03-approval.png | Manual approval check on the `minikube` environment |
| 04-tests.png | 20/20 tests published to the Tests tab |
| 05-coverage-summary.txt | ReportGenerator summary (97.5% line coverage) |
| 06-environment.png | `minikube` environment deployment history |
| 07a-dockerhub-tags.png | Docker Hub tags: `latest`, `sha-3469e6e`, `1.0.7` (amd64 + arm64) |
| 07b-dockerhub-layers.png | Image layers of the chiseled runtime |
| 07c-dockerhub-multiarch.png | Multi-platform manifest: linux/amd64 + linux/arm64 |
| 08-agent.png | Self-hosted macOS agent online in the Default pool |
| 09-secure-file.png | `minikube.kubeconfig` stored as a Secure File |
| 10-service-connection.png | `dockerhub` service connection |
| 11-azure-repo.png | Azure Repos `sampleapp` with commit history |
| 12-api-info.png | `/api/info` from the cluster: version 1.0.7, commit 3469e6e |
| 13-branch-policy.png | Branch policy on `main`: minimum 1 reviewer, votes reset on new pushes |
