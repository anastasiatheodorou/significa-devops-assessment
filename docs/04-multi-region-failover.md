# 4. Multi-zone / multi-region failover (conceptual)

Goal: the app stays available if a **node**, an **availability zone**, a **whole cluster**,
or an **entire cloud region** fails.

## Layers of resilience

| Failure | Mitigation | Where |
|---|---|---|
| Pod crash / hang | Liveness restarts, ≥2 replicas, readiness removes from LB | implemented (`k8s/`) |
| Node failure / drain | `topologySpreadConstraints` on hostname, PDB `minAvailable: 1` | implemented |
| **Zone** failure | AKS across 3 AZs; spread on `topology.kubernetes.io/zone`; zone-redundant LB, disks and DB | spread constraint implemented; AZs are cluster config |
| **Cluster** failure (bad upgrade, control-plane outage, misconfig) | Second cluster, active-active behind a global LB | design below |
| **Region** failure | Clusters in 2 paired regions, global LB health-based failover, cross-region data replication | design below |

## Target architecture (Azure)

```mermaid
flowchart TB
    U[Users] --> DNS[DNS] --> AFD
    subgraph Global
      AFD["<b>Azure Front Door</b> (Premium)<br/>anycast · TLS · WAF<br/>health probe: /health/ready<br/>latency-based routing"]
      ACR[("ACR Premium<br/>geo-replicated")]
    end

    AFD -- "active (priority/weight)" --> IA
    AFD -- "active" --> IB

    subgraph RA[Region A: West Europe]
      IA[Ingress / App Gateway] --> KA["AKS cluster A<br/>3 AZs · HPA · PDB"]
      KA --> DBA[("Azure SQL / Cosmos DB<br/>primary · zone-redundant")]
      KA --> RCA[(Redis cache)]
    end

    subgraph RB[Region B: North Europe]
      IB[Ingress / App Gateway] --> KB["AKS cluster B<br/>3 AZs · HPA · PDB"]
      KB --> DBB[("geo-replica<br/>(readable secondary)")]
      KB --> RCB[(Redis cache)]
    end

    DBA <-. "async geo-replication<br/>auto-failover group" .-> DBB
    ACR -. pull local replica .-> KA & KB
    ADO[Azure Pipelines] -- "deploy stage per region<br/>(A, smoke test, then B)" --> KA & KB
```

### Components

- **Global load balancer: Azure Front Door.** Anycast edge with TLS termination and WAF.
  It probes each region's `/health/ready` every few seconds and stops sending traffic to an
  unhealthy origin within ~30-60s, with no DNS TTL to wait out. Routing is *latency-based*
  (active-active) or *priority* (active-passive). Alternatives: **Cloudflare Load Balancing**
  (multi-cloud, health-checked pools), **AWS Global Accelerator** (anycast IPs over AWS
  regions), **Azure Traffic Manager** (DNS-based, slower failover because of TTLs).
- **Compute.** An identical AKS cluster per region, each zone-redundant. Both are deployed by
  the same pipeline: one Deploy stage per region, run sequentially (region A, smoke test, then
  region B), so a bad release never hits both at once. GitOps (Argo CD / Flux) is a good
  alternative for keeping N clusters in sync.
- **Images.** ACR Premium with geo-replication, so each region pulls locally and isn't
  affected if the other region's registry is down.
- **Configuration & secrets.** Key Vault per region (with CSI driver), and config in Git.

### Data replication strategy

The data layer decides the real RTO/RPO, so the choice is driven by the consistency
requirements:

| Store | Strategy | RPO / RTO |
|---|---|---|
| **Azure SQL** | Auto-failover group: async geo-replication, readable secondary, a single listener endpoint that follows the primary | RPO ≈ 5s, RTO ≈ 1h with the Microsoft-managed policy, faster with customer-managed failover |
| **Cosmos DB** | Multi-region writes (active-active) or single-write with automatic failover; choose a consistency level (session / bounded staleness) | RPO ≈ 0-15 min depending on consistency, RTO near zero |
| **PostgreSQL Flexible** | Cross-region read replica, promoted on failover | RPO = replication lag |
| **Blob storage** | GZRS / RA-GZRS (zone + geo redundant) | RPO < 15 min |
| **Cache (Redis)** | Treated as disposable per region (warm on demand), or Enterprise active geo-replication | n/a |

Stateless app tier + replicated data tier = either region can serve.

### Active-active vs active-passive

| | Active-active | Active-passive (warm standby) |
|---|---|---|
| Traffic | both regions serve (latency-routed) | standby receives none, or only health probes |
| Failover | automatic, seconds | automatic at the LB; DB promotion may be manual |
| Cost | ~2× | standby can run scaled down (HPA min 1) and scale on failover |
| Complexity | writes must handle multi-region (or route writes to the primary) | simpler data model |

**Recommendation:** active-active stateless compute, single-write-region database with an
auto-failover group, and Front Door latency routing. On a regional failure, Front Door
drains the dead region within a minute, the DB group fails over, and the surviving
region's HPA (sized for N+1) absorbs the traffic.

### Proving it works

- Quarterly **game days**: disable the region-A origin in Front Door, or fail over the DB group.
- **Chaos testing** (Azure Chaos Studio / Chaos Mesh): kill a zone's nodes, inject latency.
- Measure actual RTO/RPO and compare them with the SLO.
