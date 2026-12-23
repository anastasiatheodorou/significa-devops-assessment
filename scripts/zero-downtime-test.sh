#!/usr/bin/env bash
#
# Proves rolling updates are zero-downtime: fires continuous requests at the Service
# from inside the cluster while deploy.sh rolls out a new image, then reports failures.
#
#   Usage: scripts/zero-downtime-test.sh <new-image> <expected-version>
#
set -euo pipefail
IMAGE="${1:?usage: zero-downtime-test.sh <new-image> <expected-version>}"
VERSION="${2:?expected version}"
CTX="${EXPECTED_CONTEXT:-minikube}"
DURATION="${DURATION:-75}"
k() { kubectl --context "${CTX}" "$@"; }

# Separate namespace: the app namespace enforces the restricted PSS.
k create namespace loadtest --dry-run=client -o yaml | k apply -f - >/dev/null
k -n loadtest delete pod zdt-probe --ignore-not-found --wait >/dev/null

k -n loadtest run zdt-probe --image=curlimages/curl:8.11.1 --restart=Never --command -- sh -c "
  end=\$(( \$(date +%s) + ${DURATION} )); ok=0; fail=0
  while [ \$(date +%s) -lt \$end ]; do
    c=\$(curl -s -o /dev/null -m 2 -w '%{http_code}' http://sampleapp.sampleapp.svc.cluster.local/api/info)
    if [ \"\$c\" = 200 ]; then ok=\$((ok+1)); else fail=\$((fail+1)); echo \"\$(date +%T) FAIL \$c\"; fi
    sleep 0.05
  done
  echo \"RESULT ok=\$ok fail=\$fail\"" >/dev/null

k -n loadtest wait pod/zdt-probe --for=condition=Ready --timeout=90s >/dev/null
echo "Load generator running for ${DURATION}s; starting rollout to ${IMAGE}"
sleep 5

EXPECTED_CONTEXT="${CTX}" SMOKE_PORT=18092 CHANGE_CAUSE="zero-downtime test ${VERSION}" \
  "$(dirname "$0")/deploy.sh" "${IMAGE}" "${VERSION}"

k -n loadtest wait pod/zdt-probe --for=jsonpath='{.status.phase}'=Succeeded --timeout=$((DURATION + 60))s >/dev/null
echo; echo "==> Load generator results"
k -n loadtest logs zdt-probe | tail -10
k -n loadtest logs zdt-probe | grep -q "fail=0$" && echo "ZERO DOWNTIME: no failed requests during rollout"
