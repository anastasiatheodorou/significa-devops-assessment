#!/usr/bin/env bash
# Installs kube-prometheus-stack (Prometheus, Alertmanager, Grafana, kube-state-metrics,
# node-exporter) into Minikube and wires up sampleapp's ServiceMonitor, alerts and dashboard.
#
#   Usage: monitoring/install.sh            (targets kube context "minikube" only)
#   Then:  kubectl --context minikube -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
#          open http://localhost:3000   (user admin; password:
#          kubectl --context minikube -n monitoring get secret kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' | base64 -d)
set -euo pipefail
CTX="${KUBE_CONTEXT:-minikube}"
DIR="$(cd "$(dirname "$0")" && pwd)"

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
helm repo update prometheus-community >/dev/null

helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  --kube-context "${CTX}" \
  --namespace monitoring --create-namespace \
  --set grafana.sidecar.dashboards.searchNamespace=ALL \
  --set prometheus.prometheusSpec.retention=2d \
  --wait --timeout 10m

kubectl --context "${CTX}" apply -f "${DIR}/servicemonitor.yaml" -f "${DIR}/alerts.yaml"

# Grafana's sidecar auto-loads ConfigMaps labelled grafana_dashboard=1.
kubectl --context "${CTX}" -n monitoring create configmap sampleapp-dashboard \
  --from-file=sampleapp.json="${DIR}/grafana-dashboard.json" \
  --dry-run=client -o yaml \
  | kubectl --context "${CTX}" label --local -f - grafana_dashboard=1 -o yaml \
  | kubectl --context "${CTX}" apply -f -

echo "Monitoring installed. Grafana: kubectl --context ${CTX} -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80"
