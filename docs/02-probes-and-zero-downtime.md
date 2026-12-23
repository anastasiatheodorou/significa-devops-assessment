# 2. Probes, rolling updates and zero downtime

## The three probes

| Probe | Endpoint | Settings | What it protects against |
|---|---|---|---|
| **Startup** | `/health/startup` | every 2s, up to 30 failures (60s budget) | A slow-starting pod being killed by liveness, or getting traffic, before warm-up finishes. Liveness and readiness don't run until it passes. |
| **Readiness** | `/health/ready` | every 5s, 2 failures | Traffic reaching a pod that can't serve it: during warm-up, **and during shutdown** (see below). Failing readiness removes the pod from the Service endpoints; it doesn't restart it. |
| **Liveness** | `/health/live` | every 10s, 3 failures | A deadlocked or hung process. It checks only the process itself, never dependencies like a DB: if the DB goes down, restarting every pod won't help and causes a restart storm. |

The startup probe lets liveness stay strict (30s to detect a hang) without having to set a
long `initialDelaySeconds` to cover the worst-case cold start.

## Why a rollout drops no requests

```mermaid
sequenceDiagram
    participant D as Deployment controller
    participant N as New pod (v2)
    participant O as Old pod (v1)
    participant E as Service endpoints
    D->>N: create (maxSurge: 1)
    N->>N: warm-up; startupProbe fails → no traffic
    N->>E: readinessProbe passes → added
    Note over N: minReadySeconds: 5 (must stay Ready)
    D->>O: terminate (only now: maxUnavailable: 0)
    par
      O->>E: Terminating → removed from EndpointSlices
    and
      O->>O: preStop sleep 5s: keeps serving while<br/>kube-proxy / ingress / LBs catch up
    end
    O->>O: SIGTERM → readiness → 503, stop accepting,<br/>drain in-flight (ShutdownTimeout 20s)
    O-->>D: exit (well within terminationGracePeriodSeconds: 30)
```

1. **`maxUnavailable: 0`, `maxSurge: 1`.** Capacity never drops below the desired replica
   count. A new pod is added before an old one is removed.
2. **Readiness gates the new pod.** It gets no traffic until `/health/ready` passes, and
   `minReadySeconds: 5` means it must *stay* Ready before the rollout continues. A pod that
   crashes right after starting blocks the rollout instead of replacing healthy pods.
3. **`preStop: sleep 5s`.** A terminating pod is removed from the EndpointSlices right away,
   but that change reaches kube-proxy on every node, ingress controllers and cloud LBs a few
   seconds later. Kubernetes runs preStop *before* sending SIGTERM, so the pod keeps serving
   during that window instead of exiting while requests are still routed to it (which causes
   502s). The native `sleep` action (Kubernetes ≥ 1.30) is used because the chiseled image has
   no shell to run `sleep`.
4. **Readiness fails on SIGTERM.** The app sets `ShuttingDown = true` in
   `ApplicationStopping`, so anything that probes the pod directly (e.g. an external LB or an
   App Gateway health probe) also takes it out of rotation.
5. **Graceful drain.** `HostOptions.ShutdownTimeout = 20s` lets in-flight requests finish.
   5s preStop + 20s drain < 30s `terminationGracePeriodSeconds`, so Kubernetes never has to
   SIGKILL mid-request.
6. **PDB `minAvailable: 1`, HPA `minReplicas: 2`.** Node drains and cluster upgrades can't
   evict every replica at once.
7. **Failed rollout → automatic undo.** `progressDeadlineSeconds: 180` together with
   `kubectl rollout status --timeout` in `deploy.sh` triggers `rollout undo`. Because old pods
   are only removed once new ones are Ready, a bad image never takes serving capacity away.

## Evidence

`scripts/zero-downtime-test.sh` runs an in-cluster client that sends a request every ~50ms
to the Service for 75s while `deploy.sh` rolls out a new version:

```
==> Load generator results
RESULT ok=1282 fail=0
ZERO DOWNTIME: no failed requests during rollout
```
