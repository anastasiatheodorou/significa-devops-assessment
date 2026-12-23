# 3. Monitoring: metrics, logs, alerts

## What is implemented

| Layer | Implementation |
|---|---|
| App metrics | `prometheus-net` exposes `/metrics`: `http_requests_received_total{code,method,endpoint}`, `http_request_duration_seconds` histogram, `http_requests_in_progress`, .NET GC / thread-pool / process metrics |
| Collection | **kube-prometheus-stack** (Prometheus Operator, Prometheus, Alertmanager, Grafana, kube-state-metrics, node-exporter) via `monitoring/install.sh` |
| Scrape config | `monitoring/servicemonitor.yaml`: scrape `/metrics` every 15s |
| Dashboards | `monitoring/grafana-dashboard.json`: "SampleApp: Golden Signals", auto-loaded by the Grafana sidecar |
| Alerts | `monitoring/alerts.yaml`: PrometheusRule with recording rules + alerts |
| Logs | Structured JSON to stdout (`AddJsonConsole`), ready for any log shipper |

## KPIs: the four Golden Signals (plus Kubernetes health)

| Signal | KPI | PromQL (abridged) | Alert |
|---|---|---|---|
| **Latency** | p50 / p95 / p99 request duration | `histogram_quantile(0.95, sum by (le)(rate(http_request_duration_seconds_bucket[5m])))` | p95 > 500ms for 10m |
| **Traffic** | requests/s per route | `sum by (exported_endpoint)(rate(http_requests_received_total[5m]))` ¹ | (dashboard; anomalies) |
| **Errors** | 5xx ratio | `sum(rate(...{code=~"5.."}[5m])) / sum(rate(...[5m]))` | > 1% for 5m (critical) |
| **Saturation** | CPU vs request, memory vs limit, HPA at max, in-flight requests | `container_cpu_usage_seconds_total`, `container_memory_working_set_bytes`, `kube_horizontalpodautoscaler_*` | memory > 90% of limit; HPA pinned at max 15m |
| Availability | available replicas, restarts | `kube_deployment_status_replicas_available`, `kube_pod_container_status_restarts_total` | 0 available for 2m; > 2 restarts/15m |

¹ prometheus-net labels the route `endpoint`, which clashes with the `endpoint` target label the
Prometheus Operator adds, so Prometheus renames it to `exported_endpoint` (found while checking
the dashboard against live data).

From these, an **SLO** follows naturally, e.g. *99.9% of requests succeed in < 500ms over 30
days*. In production I'd alert on **error-budget burn rate** (multi-window, e.g. 14.4× over
1h and 5m) rather than raw thresholds, to cut down on noisy pages.

## Try it

```bash
monitoring/install.sh
kubectl --context minikube -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
# http://localhost:3000 → Dashboards → "SampleApp: Golden Signals"
# admin password: kubectl --context minikube -n monitoring get secret kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' | base64 -d
scripts/hpa-load-test.sh     # generate traffic to see the panels move
```

## Logs

The app writes one JSON object per line to stdout (timestamp, level, category, message,
structured state, scopes). Options, by environment:

| Option | When |
|---|---|
| **Grafana Loki + Promtail/Alloy** | Self-managed, same Grafana as metrics; label-indexed and cheap. My default for this stack. |
| **Azure Monitor Container Insights + Log Analytics** | On AKS: one toggle, KQL queries, ties into Azure alerts. |
| **ELK / OpenSearch** | Full-text search over large volumes when you already run it. |

## Next steps for production

- **Tracing:** OpenTelemetry SDK (`AddOpenTelemetry().WithTracing().WithMetrics()`) exporting
  OTLP to Tempo / Jaeger / Application Insights, with trace IDs injected into logs for
  log ↔ trace correlation.
- **Synthetic checks:** a blackbox-exporter probe against the public endpoint (catches DNS,
  TLS and LB failures that in-cluster metrics can't see).
- **Deploy annotations:** have the pipeline post a Grafana annotation for each release, so
  regressions line up with deploys.
- Alertmanager routes: critical → PagerDuty/Opsgenie, warning → Slack/Teams.
