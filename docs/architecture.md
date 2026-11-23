# Architecture

An Inferno deployment is five components. The chart (`charts/inferno`) and the Compose
example (`examples/docker-compose`) run the same five with the same wiring.

```mermaid
flowchart LR
  user([Browser or API client])
  gw[Gateway / reverse proxy]
  web[inferno-app<br/>Puma, port 4567]
  worker[inferno-worker<br/>Sidekiq]
  redis[(inferno-redis<br/>Sidekiq queue)]
  pg[(PostgreSQL<br/>sessions, results)]
  val[validator-api<br/>HL7 validator-wrapper, port 3500<br/>SINGLETON]
  tx[(Terminology server)]
  sut[(System under test<br/>FHIR server)]

  user --> gw
  gw -- "/" --> web
  gw -- "/hl7validatorapi" --> val
  web -- enqueue test runs --> redis
  worker -- dequeue --> redis
  web <--> pg
  worker <--> pg
  worker -- FHIR requests --> sut
  worker -- "POST /validate" --> val
  val -- terminology checks --> tx
```

## Components

| Component | Kubernetes resources | What it does |
|---|---|---|
| **inferno-app** | Deployment `inferno-app`, Service `inferno` (4567), optional HPA | Puma serving the Inferno UI and API under `/suites` and, for the au-fhir-inferno image, the static landing site at `/`. Runs `rake db:migrate` as an init container. CPU-bound bursts when a session is created; near idle otherwise. |
| **inferno-worker** | Deployment `inferno-worker` | Sidekiq. Executes test runs: calls the system under test, posts each resource to the validator, writes results to PostgreSQL. Mostly waiting on I/O. |
| **validator-api** | Deployment `validator-api` (1 replica, Recreate), Service `validator-api` (3500), PVCs `validator-fhir-package-cache` (5Gi) and `validator-terminology-cache` (2Gi), ConfigMap `validator-presets` | The HL7 validator-wrapper (`markiantorno/validator-wrapper`). Holds one fully built ValidationEngine per (suite, options) in memory. The heaviest component by far. Optional `session-warmer` sidecar. |
| **inferno-redis** | Deployment `inferno-redis` (1 replica, Recreate), Service `inferno-redis`, PVC `redis-data` (5Gi) | The Sidekiq queue, append-only persistence. |
| **PostgreSQL** | external (RDS or any PostgreSQL 16), or the Bitnami subchart `<release>-postgresql` | Test sessions, runs and results. |

Configuration reaches the app and worker through the `inferno` ConfigMap (INFERNO_HOST,
FHIR_RESOURCE_VALIDATOR_URL, REDIS_URL, CI-build flags), the `postgresql-configmap`
ConfigMap (host, port, user) and a Secret with POSTGRES_DB and POSTGRES_PASSWORD (chart
rendered, External Secrets, or existing).

## What talks to what

- **Ingress.** A Gateway API HTTPRoute (`inferno-route`, optional) sends `/hl7validatorapi`
  to validator-api and everything else to inferno-app. An optional second route
  (`inferno-redirect-route`) answers 301s for retired hostnames at the gateway. Without a
  Gateway API implementation, put any ingress or reverse proxy in front of the `inferno`
  Service.
- **inferno-app and inferno-worker** both read and write PostgreSQL and both talk to Redis
  (the app enqueues, the worker consumes). Both are given the validator URL
  (`http://validator-api:3500`); test runs, and so validations, execute in the worker.
- **validator-api** reaches out to the terminology server (TX_SERVER_URL, default the HL7
  AU development Ontoserver) and downloads IG packages into its package cache on first use.
- **inferno-worker** is the only component that talks to the system under test.
- **session-warmer** (optional sidecar) calls inferno-app's API to run small validations
  after a validator restart, and probes the validator on localhost.

## Why the validator is a singleton

The wrapper caches each built ValidationEngine in the pod's memory, keyed by a session id
that Inferno reuses for every validation of a suite. A second replica cannot see that
cache, so requests that land on it pay a ~50s cold engine build and evict each other's
entries. A standby replica does not help either: it cannot be warm for the session id
Inferno will send. So the validator runs as one pod behind a one-endpoint Service, uses
`strategy: Recreate` (its caches are RWO volumes), and is scaled up, never out. The schema
caps `validator.replicas` at 1. Operations detail is in [operations.md](operations.md).

## Deployment targets

Each target deploys the five components onto a platform you already run; cloud resources
such as the database are yours to provide (see "What you provide" in
[operations.md](operations.md)).

- **Kubernetes** with this chart: HL7 AU runs it on the Sparked EKS cluster through Argo
  CD (dev, prod, ci-build and per-pull-request previews). See
  [examples/kubernetes-argocd](../examples/kubernetes-argocd) and [migration.md](migration.md).
- **Docker Compose** on one machine or VM: [examples/docker-compose](../examples/docker-compose).
- **AWS ECS.** An ECS deployment of the same five components exists internally. An ECS
  module will be added here only when a second ECS consumer wants one; until then a copy in
  this repository would drift from the deployment that actually runs.
