# Operations

What to know before running or resizing an Inferno deployment. The figures were measured
on the HL7 AU deployment (Kubernetes on AWS, AU Core and AU PS test kits). The detailed
records live in hl7au/au-fhir-inferno: `VALIDATOR_OPTIMIZATION.md` (validator decisions,
section 10 for heap sizing) and `docs/issues/validator-wrapper-1079-terminology-regression.md`.

## What you provide

This repository deploys Inferno onto a cluster or machine you already have. It does not
create cloud resources (databases, IAM roles, networks, DNS): those belong in your own
infrastructure-as-code, on whatever platform you run, and their lifecycle (stateful,
long-lived, applied with care) is different from a chart release. HL7 AU keeps its own
database and IAM role in its infrastructure code, not here.

For a production-like install, bring:

| You provide | Chart values | Notes |
| --- | --- | --- |
| A Kubernetes cluster with a default StorageClass | none | Base infrastructure, out of scope. amd64 nodes: the Inferno and validator images are amd64 only (`nodeSelector` defaults to `kubernetes.io/arch: amd64`). |
| PostgreSQL 16 reachable from the namespace | `postgresql.externaldbhost` | HL7 AU uses RDS. Any managed or operator-run PostgreSQL works. |
| The database password, from one source | `externalSecrets.*`, or `postgresSecret.existingSecret` (keys `POSTGRES_DB`, `POSTGRES_PASSWORD`) | External Secrets needs its operator and a SecretStore you configure (`externalSecrets.secretStoreRef`). |
| A way in from outside | `ingress.hostnames`, plus `httpRoute.enabled` and `httpRoute.parentRefs` for a Gateway API parent | Without a Gateway, expose the `inferno` Service (port 4567) your own way; a plain Ingress option is a follow-up. Set `inferno.host` if the public origin is not `https://<first hostname>`. |
| A ReadWriteOnce StorageClass for the validator caches | `validator.storageClassName` | Empty uses the cluster default. |
| Optional: an OpenTelemetry collector | `opentelemetry.endpoint` | Off when empty. |

The chart runs Redis itself (a job queue, safe to lose) and the validator, so neither is on
this list.

**To try it out**, bring nothing: [examples/docker-compose](../examples/docker-compose) runs
every component on one machine, and the chart's `postgresql.enabled` runs a disposable
in-cluster database with a chart-rendered password (`charts/inferno/ci/` holds the values CI
installs into kind). Neither is meant to hold data you want to keep.

On AWS, the public [terraform-aws-modules/rds](https://github.com/terraform-aws-modules/terraform-aws-rds)
module plus an IRSA role that lets External Secrets read the RDS-managed secret is the
pattern HL7 AU uses. A maintained module for it will be added here only when a second AWS
deployment wants one, for the same reason as ECS in [architecture.md](architecture.md).

## The validator is a singleton

`validator-api` runs exactly one pod. The validator-wrapper keeps each built
ValidationEngine (one per suite and options, ~50s to build) in that pod's memory, keyed by a
session id Inferno reuses. A second replica cannot share the cache: requests that land on it
cold-build and evict each other. The chart therefore:

- caps `validator.replicas` at 1 in the schema, uses `strategy: Recreate` (the cache PVCs
  are ReadWriteOnce) and a plain one-endpoint Service;
- carries a default `validator.affinity` that keeps two validators off one node (two
  validators warming together once exhausted a node's memory and froze the kubelet). The
  rule has no `namespaceSelector`, so Kubernetes applies it within the release's namespace
  only; add `namespaceSelector: {}` to the term when several releases share a cluster;
- expects you to scale **up** (`validator.resources`, `validator.javaOpts`), never out. For
  a known busy event, raise resources rather than replicas.

A restart costs a cold build for the first validation of each suite. With
`sessionCacheDuration: -1` nothing expires, so after the first build engines stay warm until
the next restart (or LRU eviction past `sessionCacheSize`). The optional warmer sidecar
(`warmer.enabled`, AU test kits only) rebuilds the engines after a restart so users do not
pay for it.

On spot or otherwise reclaimable nodes a reclaim costs exactly that cold build; that is an
acceptable trade for disposable environments and the reason the HL7 AU prod environment pins
on-demand capacity.

## Validator version: 1.0.86

`inferno.validatorImageUri` defaults to `markiantorno/validator-wrapper:1.0.86`
(org.hl7.fhir.core 7.0.3), pinned so a move is always explicit. The history matters before
moving it:

- **1.0.79** (core 6.9.11) replaced the terminology cache-id protocol. The client probes for
  a server-advertised `$cache-control` operation and, when it is absent, sends no cache ids.
  Ontoserver (tx.dev.hl7.org.au) does not advertise it, so 1.0.79 to 1.0.81 paid a full
  terminology round trip per code check: conc=10 mean **1.0.78 2.58s, 1.0.79 4.82s, 1.0.81
  4.91s**, confirmed by a crossover across two node types. HL7 AU held at 1.0.78 for that.
- **1.0.86** still sends no cache id to Ontoserver, but makes no terminology calls after a
  session's first validation. It measured faster than 1.0.78 with identical AU Core results
  and about half the retained heap, so the hold was lifted.
- The image's start command carries `-XX:-UseBASE64Intrinsics`. `validator.javaOpts`
  (written to `JAVA_TOOL_OPTIONS`) adds to it rather than replacing it.
- **Rollback:** 1.0.78, with `validator.javaOpts: "-Xmx6g -XX:-UseBASE64Intrinsics"` to keep
  that mitigation.
- Older than 1.0.78 is worse: 1.0.68 rebuilt the whole ValidationService (wiping the session
  cache) on any request that saw free heap under ~238MB, with no cooldown.

The measurements are in hl7au/au-fhir-inferno
`docs/issues/validator-wrapper-1079-terminology-regression.md` (section 6 for 1.0.86). A
non-production environment may track `:latest` to surface changes early (HL7 AU dev does).

## Validator sizing

Size the heap from the number of resident engines, measured as forced-GC **live heap under
load**, not from RSS (G1 commits up to `-Xmx` and never uncommits, so RSS reports what you
configured) and not from idle telemetry (halves the answer).

| Resident engines (`sessionCacheSize`) | Live heap | `javaOpts` | Occupancy | Memory request / limit | Used by |
|---|---|---|---|---|---|
| 1 | 947Mi | `-Xmx2g` | 46% | 3Gi / 4Gi | HL7 AU previews |
| 2 | 1826Mi | `-Xmx3g` | 59% | 4Gi / 5Gi | HL7 AU dev, ci-build; Compose example |
| 3 | 3305Mi | | | | |
| 4 | 4350Mi | `-Xmx6g` | 71% | 7Gi / 9Gi | chart default, HL7 AU prod |

- A bare engine is ~900Mi; sustained load adds ~700Mi of in-heap validation and terminology
  cache. Keep live occupancy at or under ~70 to 75% (G1 guidance). `-Xmx5g` at 4 engines
  measured 85% with only ~770Mi free and was rejected.
- Memory request = heap + ~124Mi metaspace + ~480Mi native/JIT/threads, rounded up. Do not
  size from `kubectl top`: the working set includes reclaimable page cache from the cache
  PVCs (3.7Gi reported against a 947Mi live heap at one engine).
- Keep the memory limit inside what the node can actually deliver. A limit larger than the
  node's allocatable memory never binds, and the JVM grows into node exhaustion instead of
  an OOMKill (this happened once on an m6a.large with a 12Gi limit).
- CPU: request 250m is enough for low-concurrency environments (30-day p99 0.006 cores on
  dev); keep a burst limit of 2000 to 3000m. Validations are CPU-bound bursts, and at a
  2000m limit they starved the health endpoint. One warm pod handled 10 concurrent
  validations at about 2 of 3 cores, with a 1.2% throttle rate.
- Concurrency does not add engines: Inferno keys one session per
  `(test_suite_id, suite_options, validator_name)`, so any number of concurrent runs of one
  suite share one engine.

### Coupled settings: change together or not at all

- `validator.javaOpts` and `validator.engineReloadThreshold`. The wrapper discards every
  cached session when `Runtime.freeMemory()` (free within the *committed* heap) drops below
  the threshold, which on a right-sized heap happens before any ordinary GC. At the wrapper
  default (250MB) that wipes warm sessions every 5 minutes (the reload cooldown). The chart
  sets 10MB so it stays a last-resort guard. Keep it quoted: unquoted it renders as `1e+07`,
  which the wrapper does not parse as bytes.
- `validator.sessionCacheSize` and `validator.javaOpts`: the cache cap sets the heap floor.
- `validator.sessionCacheSize` and `warmer.auCoreSuites`: warming more suites than the cap
  makes each build evict an earlier one.

### Things deliberately left alone

- **Presets stay empty** (`validator.presets: []`). The wrapper serves a preset-matched
  session by cloning a base engine, and the clone's canonical indexes are inconsistent
  (CanonicalResourceManager.copy() is shallow), which produced intermittent `Unable to
  resolve profile <url>|<version>` 500s in production. Restore presets only once that is
  fixed upstream in org.hl7.fhir.core and shipped in the pinned wrapper.
- **`validator.terminologyClientUseCacheId` stays unset.** Turning it off measured ~40%
  slower. The key exists as an escape hatch; the env var is only emitted when the key is
  present, because the wrapper reads an empty string as FALSE.
- **No periodic-GC uncommit.** Shrinking the committed heap trips the same
  `freeMemory()` reload from the other direction.

### Cache volumes

`validator-fhir-package-cache` (5Gi) and `validator-terminology-cache` (2Gi) are warm-up
optimisations, not durable state. Losing them costs a package re-download (~30 to 60s) and a
cold terminology cache. They carry no labels; delete them by name for a full reset:

```bash
kubectl delete pvc -n <namespace> validator-fhir-package-cache validator-terminology-cache
```

If the terminology server's behaviour changes, clear the terminology cache before
restarting the validator.

## App, worker and Redis sizing

| Workload | Default request / limit | Measured (30 days to 2026-09-29, HL7 AU) |
|---|---|---|
| inferno-app (Puma) | 400m, 768Mi / 2000m, 1536Mi | CPU p99 0.002 cores; highest 5-minute average 0.35 cores; memory peak 0.67Gi |
| inferno-worker (Sidekiq) | 250m, 1536Mi / 1000m, 2Gi | CPU p99 0.04 to 0.08 cores; peak RSS 1.34Gi (prod) |
| inferno-redis | 25m, 64Mi / 250m, 256Mi | CPU p99 0.007 cores; memory under 10Mi |

- **Session creation is the CPU-heavy moment for the app**: 30s at 512Mi/100m, 9s at
  2Gi/1000m; 5.6s mean at 1 concurrent and 23.4s at 8 concurrent across 2 pods, each pod
  bursting to ~1700m. Keep the CPU limit well above the request so a burst can use idle
  node CPU.
- **Scale the app out, not up.** CRuby's GVL means more CPU or threads per pod do not help
  CPU-bound work; more replicas (the HPA, `autoscaling.*`) give real parallelism. The HPA
  measures utilisation against the request, so the 70% target is 280m per pod.
- **The worker is I/O-bound**: a test run is a serial chain of calls to the system under
  test and the validator. Single-run speed is bounded by that chain, not by resources; more
  workers serve more concurrent runs.
- **Redis must have resources.** Without them it is a BestEffort pod and the first thing
  evicted under memory pressure, which for a Recreate singleton on an RWO volume is a queue
  outage. It runs as uid 999 / gid 1000 and needs `fsGroup: 1000` on fresh volumes (the chart
  sets it).

## INFERNO_HOST

Inferno reads INFERNO_HOST once at boot and builds absolute redirects from it: creating a
session 302s to `<INFERNO_HOST>/suites/<suite>/<session id>`. If it is wrong, users are
redirected to another environment.

- The chart writes it to the `inferno` ConfigMap as `inferno.host`, or, when that is empty,
  `https://<first entry of ingress.hostnames>`.
- Set `inferno.host` when the canonical origin is not the first hostname (HL7 AU prod serves
  two hostnames and sets `https://inferno.hl7.org.au`), or for a port-forward or plain HTTP
  setup (`http://localhost:4567`).
- The au-fhir-inferno image rewrites its own `/suites` redirects back onto the hostname the
  client used, so a multi-hostname environment does not move users between hostnames; the
  canonical value is what goes into request-independent URLs (canonical link, og: metadata).
- Without it, the value comes from the `.env` baked into the image, which is wrong for most
  environments under build-once.

## Health probes

`healthProbes.enabled` (default true) adds startup, liveness and readiness probes to
inferno-app (`/healthz/live`, `/healthz/ready` with a database round trip) and inferno-worker
(`scripts/sidekiq_health.rb`). Both ship in the au-fhir-inferno image. A standalone test kit
image lacks them: turn the probes off for it or every new pod fails its startup probe and the
rollout wedges. Startup allows up to 5 minutes because booting loads every test kit.

## Pod environment details

- `enableServiceLinks: false` on inferno-app and inferno-worker. Kubernetes injects
  `INFERNO_PORT=tcp://<ip>:4567` for the `inferno` Service, and the AU PS test kit's puma
  config reads INFERNO_PORT as its listen port.
- `INITIALIZE_VALIDATOR_SESSIONS` is false: inferno_core's boot-time warming hands two AU Core
  suites the same validator session id, which collides on a unique index and retries forever.

## PostgreSQL

Point `postgresql.externaldbhost` at PostgreSQL 16 (HL7 AU uses RDS) and supply the password
through External Secrets or `postgresSecret.existingSecret`.

`postgresql.enabled` runs an in-cluster PostgreSQL for disposable environments: a
single-replica StatefulSet `<release>-postgres` on the official `postgres` 16 alpine image
(pinned by digest in `postgresql.image`), an 8Gi PVC `data-<release>-postgres-0`, and the
Services `<release>-postgres` and `<release>-postgres-hl`. The server reads its user,
password and database from the same ConfigMap and Secret as the app. It runs as uid 70 with a
read-only root filesystem and meets Pod Security `restricted`. There are no backups, no
replication and no upgrade path between PostgreSQL majors: use an external database for
anything you want to keep. Its placement is set by `postgresql.nodeSelector`,
`postgresql.tolerations` and `postgresql.affinity`, not by the chart-wide values.

Deleting the release, or upgrading from chart 0.1.0 (see [CHANGELOG.md](../CHANGELOG.md)),
leaves the PVC behind: Kubernetes does not delete PVCs created from a StatefulSet's
volumeClaimTemplates. Delete it by hand once it is no longer needed.
