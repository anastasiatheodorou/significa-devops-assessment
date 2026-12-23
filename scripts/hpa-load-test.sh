#!/usr/bin/env bash
#
# Generates CPU load against sampleapp and watches the HPA scale out.
#   Usage: scripts/hpa-load-test.sh [seconds] [parallel-workers]
#
set -euo pipefail
DURATION="${1:-150}"
WORKERS="${2:-8}"
CTX="${EXPECTED_CONTEXT:-minikube}"
k() { kubectl --context "${CTX}" "$@"; }

k create namespace loadtest --dry-run=client -o yaml | k apply -f - >/dev/null
k -n loadtest delete pod hpa-load --ignore-not-found --wait >/dev/null
k -n loadtest run hpa-load --image=curlimages/curl:8.11.1 --restart=Never --command -- sh -c "
  end=\$(( \$(date +%s) + ${DURATION} ))
  for i in \$(seq 1 ${WORKERS}); do
    ( while [ \$(date +%s) -lt \$end ]; do
        curl -s -o /dev/null http://sampleapp.sampleapp.svc.cluster.local/api/weatherforecast?days=14
      done ) &
  done
  wait" >/dev/null

echo "Generating load with ${WORKERS} workers for ${DURATION}s. HPA status every 15s:"
for _ in $(seq 1 $(( (DURATION + 30) / 15 ))); do
  printf '%s  ' "$(date +%T)"
  k -n sampleapp get hpa sampleapp --no-headers \
    -o custom-columns='TARGETS:.status.currentMetrics[*].resource.current.averageUtilization,REPLICAS:.status.currentReplicas,DESIRED:.status.desiredReplicas' \
    | awk '{print "cpu%,mem%=" $1 "  replicas=" $2 "  desired=" $3}'
  sleep 15
done
k -n sampleapp describe hpa sampleapp | sed -n '/Events:/,$p'
k -n loadtest delete pod hpa-load --ignore-not-found >/dev/null
echo "Load stopped. Scale-in happens after the 300s stabilization window (1 pod / 60s)."
