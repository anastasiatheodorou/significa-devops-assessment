#!/usr/bin/env bash
#
# Deploys sampleapp to Kubernetes and verifies the rollout.
# Used by the Deploy stage of azure-pipelines.yml AND for local runs, so the
# release logic is identical in both places.
#
#   Usage: scripts/deploy.sh <image> [expected-version] [manifest-dir]
#   e.g.   scripts/deploy.sh docker.io/me/sampleapp:1.0.12 1.0.12
#
# Env:
#   EXPECTED_CONTEXT  the only kube context this script touches (default: minikube).
#                     Safety guard so a developer machine with other clusters in its
#                     kubeconfig can never deploy there by accident.
#   ROLLOUT_TIMEOUT   default 180s
#   CHANGE_CAUSE      recorded on the Deployment (shown by `kubectl rollout history`)
#
set -euo pipefail

IMAGE="${1:?usage: deploy.sh <image> [expected-version] [manifest-dir]}"
EXPECTED_VERSION="${2:-}"
MANIFEST_DIR="${3:-$(cd "$(dirname "$0")/.." && pwd)/k8s}"
NAMESPACE="sampleapp"
DEPLOYMENT="sampleapp"
EXPECTED_CONTEXT="${EXPECTED_CONTEXT:-minikube}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-180s}"
CHANGE_CAUSE="${CHANGE_CAUSE:-deploy ${IMAGE}}"

log() { printf '\n==> %s\n' "$*"; }

# ---- 1. Safety guard ---------------------------------------------------------------
# Every kubectl call pins --context explicitly, so whatever context happens to be
# "current" on the machine is never used.
if ! kubectl config get-contexts -o name | grep -qx "${EXPECTED_CONTEXT}"; then
  echo "Refusing to deploy: kube context '${EXPECTED_CONTEXT}' not found in kubeconfig." >&2
  exit 1
fi
KUBECTL=(kubectl --context "${EXPECTED_CONTEXT}")
log "Deploying ${IMAGE} to context '${EXPECTED_CONTEXT}', namespace '${NAMESPACE}'"

# ---- 2. Render manifests with the exact image to deploy ----------------------------
RENDER_DIR="$(mktemp -d)"
PF_PID=""
cleanup() {
  [[ -n "${PF_PID}" ]] && kill "${PF_PID}" 2>/dev/null || true
  rm -rf "${RENDER_DIR}"
}
trap cleanup EXIT

cp "${MANIFEST_DIR}"/*.yaml "${RENDER_DIR}/"
# `-i.bak` works on both GNU sed (Linux agents) and BSD sed (macOS agents).
sed -i.bak "s|image: sampleapp:latest|image: ${IMAGE}|" "${RENDER_DIR}/20-deployment.yaml"
rm -f "${RENDER_DIR}"/*.bak
grep -q "image: ${IMAGE}" "${RENDER_DIR}/20-deployment.yaml" \
  || { echo "Image substitution failed" >&2; exit 1; }

# ---- 3. Validate against the API server, then apply --------------------------------
log "Server-side dry run"
"${KUBECTL[@]}" apply -f "${RENDER_DIR}/00-namespace.yaml"
"${KUBECTL[@]}" apply --dry-run=server -f "${RENDER_DIR}"

log "kubectl diff (informational)"
"${KUBECTL[@]}" diff -f "${RENDER_DIR}" || true   # exit 1 just means "differences found"

log "Applying manifests"
"${KUBECTL[@]}" apply -f "${RENDER_DIR}"
"${KUBECTL[@]}" -n "${NAMESPACE}" annotate deployment/"${DEPLOYMENT}" \
  kubernetes.io/change-cause="${CHANGE_CAUSE}" --overwrite

# ---- 4. Wait for the rollout; roll back automatically on failure --------------------
log "Waiting for rollout (timeout ${ROLLOUT_TIMEOUT})"
if ! "${KUBECTL[@]}" -n "${NAMESPACE}" rollout status deployment/"${DEPLOYMENT}" --timeout="${ROLLOUT_TIMEOUT}"; then
  echo "##vso[task.logissue type=error]Rollout failed, rolling back"
  "${KUBECTL[@]}" -n "${NAMESPACE}" describe deployment/"${DEPLOYMENT}" | tail -30 || true
  "${KUBECTL[@]}" -n "${NAMESPACE}" get events --sort-by=.lastTimestamp | tail -20 || true
  "${KUBECTL[@]}" -n "${NAMESPACE}" rollout undo deployment/"${DEPLOYMENT}"
  "${KUBECTL[@]}" -n "${NAMESPACE}" rollout status deployment/"${DEPLOYMENT}" --timeout="${ROLLOUT_TIMEOUT}" || true
  exit 1
fi

# ---- 5. Verify: smoke test through the Service --------------------------------------
log "Smoke test via port-forward to svc/${DEPLOYMENT}"
LOCAL_PORT="${SMOKE_PORT:-18080}"
"${KUBECTL[@]}" -n "${NAMESPACE}" port-forward "svc/${DEPLOYMENT}" "${LOCAL_PORT}:80" >/dev/null 2>&1 &
PF_PID=$!

INFO=""
for _ in $(seq 1 20); do
  if INFO="$(curl -fsS "http://127.0.0.1:${LOCAL_PORT}/api/info" 2>/dev/null)"; then break; fi
  sleep 1
done
[[ -n "${INFO}" ]] || { echo "Smoke test failed: /api/info unreachable" >&2; exit 1; }
echo "/api/info -> ${INFO}"

for path in /health/ready /health/live; do
  curl -fsS "http://127.0.0.1:${LOCAL_PORT}${path}" >/dev/null \
    || { echo "Smoke test failed: ${path}" >&2; exit 1; }
  echo "${path} -> OK"
done

if [[ -n "${EXPECTED_VERSION}" ]]; then
  if [[ "${INFO}" != *"\"version\":\"${EXPECTED_VERSION}\""* ]]; then
    echo "Smoke test failed: expected version ${EXPECTED_VERSION} not served" >&2
    exit 1
  fi
  echo "Serving expected version ${EXPECTED_VERSION}"
fi

log "Deployment state"
"${KUBECTL[@]}" -n "${NAMESPACE}" get deploy,rs,pods,svc,hpa,pdb -o wide
"${KUBECTL[@]}" -n "${NAMESPACE}" rollout history deployment/"${DEPLOYMENT}" | tail -5

log "Deployment of ${IMAGE} succeeded"
