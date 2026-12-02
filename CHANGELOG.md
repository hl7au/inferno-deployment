# Changelog

All notable changes to the `inferno` chart. The chart follows semantic versioning; while
it is 0.x, a minor bump may change values.

## inferno 0.3.0 (2026-12-03)

Adds two generic extension points so an application image can receive settings the chart
does not model, without a chart change per setting. Both default to empty, and an install
that sets neither renders byte-identically to 0.2.0.

### Added

- `inferno.extraEnv`: extra environment variables (Kubernetes EnvVar objects) for the
  inferno-app container only. Not the worker or the migration init container.
- `externalSecrets.extraSecrets`: further ExternalSecrets read through the chart's store,
  one Kubernetes Secret each, rendered only while `externalSecrets.enabled` is true.
  `refreshInterval` defaults to `1h` per entry (the database secret keeps its own).

## inferno 0.2.0 (2026-12-02)

Replaces the Bitnami postgresql subchart with an in-chart PostgreSQL on the official image.
Only installs with `postgresql.enabled: true` change. An install on an external database
(`postgresql.enabled: false` with `postgresql.externaldbhost` set) renders byte-identically
to 0.1.0 and needs no values change.

### Changed

- `postgresql.enabled` now renders the chart's own StatefulSet `<release>-postgres`, a
  ClusterIP Service `<release>-postgres` (the new `POSTGRES_HOST`) and a headless Service
  `<release>-postgres-hl`, on `docker.io/library/postgres:16.16-alpine3.24` pinned by digest,
  instead of the Bitnami subchart 15.5.17 on `bitnamilegacy/postgresql:16.3.0-debian-12-r19`.
  The bitnamilegacy archive receives no updates; that image carries critical findings in
  libxml2, openssl and gnutls (CVE-2024-56171, CVE-2026-31789, CVE-2026-33845,
  CVE-2026-42010, among others).
- The server reads its user, password and database from the same `postgresql-configmap` and
  Secret as the app (including `postgresSecret.existingSecret`), so the two cannot disagree.
- The pod runs as uid 70 with a read-only root filesystem, all capabilities dropped and the
  RuntimeDefault seccomp profile (Pod Security `restricted`), stops with a fast shutdown in
  a preStop hook, and uses the default ServiceAccount without a token.
- The pod keeps the label `app.kubernetes.io/name: postgresql` (outside the selector), so
  NetworkPolicies that select the database pod by it still match.
- With `postgresql.enabled: false` and no `externaldbhost`, the placeholder `POSTGRES_HOST`
  is now `<release>-postgres` (it names no running database either way).
- `values.schema.json` now constrains the `postgresql` block. Keys of the subchart are
  rejected instead of being passed to a chart that no longer exists.

### Values moved

- `postgresql.primary.resources` is now `postgresql.resources` (same defaults).
- `postgresql.image.registry` and `postgresql.image.repository` are replaced by one string,
  `postgresql.image` (`<repository>:<tag>@sha256:<digest>`). The template's uid 70 is the
  alpine variants'; a debian variant needs 999.
- New: `postgresql.persistence.size` (8Gi, as before), `postgresql.persistence.storageClassName`
  (empty uses the cluster default, as before), and `postgresql.nodeSelector`,
  `postgresql.tolerations`, `postgresql.affinity` (empty). The chart-wide `nodeSelector`,
  `tolerations` and `affinity` still do not apply to the database pod, as they did not reach
  the subchart; the image is multi-arch.
- Removed, now failing the schema: `postgresql.primary` (including
  `primary.networkPolicy`), `postgresql.auth`, `postgresql.architecture` and every other
  subchart key. Delete them from your values. `postgresql.global.postgresql.auth.*`,
  `postgresql.externaldbhost` and `postgresql.containerPorts.postgresql` are unchanged.

### Removed

- The subchart dependency, `Chart.lock` and the vendored `charts/postgresql-15.5.17.tgz`, and
  with them the subchart's Secret, ServiceAccount, single-replica PodDisruptionBudget and its
  NetworkPolicy, which allowed all egress and any ingress on 5432 unless
  `primary.networkPolicy.enabled` was false. The chart renders no NetworkPolicy; bring your
  own if the namespace denies by default.
- The Bitnami repository from CI, the release workflow and `ct.yaml`.

### Upgrading an install with `postgresql.enabled: true`

The database is a new object under a new name, because a StatefulSet's selector and
volumeClaimTemplates are immutable: reusing `<release>-postgresql` would make every upgrade
fail (and under Argo CD server-side diff, a rejected dry-run can freeze the application as
Synced). On upgrade, Helm or Argo CD (with pruning) deletes the subchart's objects and
creates `<release>-postgres` with a **new, empty PVC** `data-<release>-postgres-0`. The app's
`run-migrations` init container migrates the empty database once the app pods restart on the
changed `postgresql-configmap` (automatic with Reloader, otherwise roll inferno-app and
inferno-worker). **Existing test sessions and results in the in-cluster database are lost.**
To keep them, `pg_dump` from the old pod before upgrading and restore into the new one.

The old PVC is orphaned, not deleted: Kubernetes does not delete PVCs created from a
volumeClaimTemplate. Once the new database is healthy:

```bash
kubectl -n <namespace> delete pvc data-<release>-postgresql-0
```

### Known follow-ups

- Resolved: the Bitnami subchart on `bitnamilegacy` (0.1.0 follow-up).
- The in-cluster PostgreSQL has no backups or replication and no path between PostgreSQL
  majors; it remains for disposable environments. CloudNativePG is the option if a
  persistent in-cluster database is ever needed.

## inferno 0.1.0 (2026-12-02)

First release, extracted from `infra/helm/inferno` (chart `inferno-helmd` 0.2.0) in
hl7au/au-fhir-inferno at 6c6aa351afea3f3abb722ba31f9216bdf27dd310. Rendered resource names
are unchanged, so an existing release of the old chart upgrades in place, given values
translated to the new keys below.

### Changed

- Renamed the chart to `inferno`; dropped the broken icon URL and the meaningless
  `appVersion` (images are set by values).
- Platform specifics are now opt-in values with generic defaults:
  - `httpRoute.enabled` / `httpRoute.parentRefs` replace the hard-coded `main-gateway`
    parent (off by default).
  - `httpRoute.envoyBackendTrafficPolicy.enabled` gates the Envoy Gateway policy, which was
    rendered unconditionally (off by default).
  - `nodeSelector`, `tolerations`, `affinity` and `validator.affinity` replace
    `capacityType`. The old on-demand default is gone: set
    `nodeSelector."karpenter.sh/capacity-type"` explicitly.
  - `externalSecrets.remoteRef.key`, `externalSecrets.aws.roleArn` and
    `externalSecrets.aws.region` replace `secretArn`, `roleArn` and `region` (no default
    region); `externalSecrets.secretStoreRef` reads from any existing SecretStore or
    ClusterSecretStore.
  - `opentelemetry.endpoint`, `inferno.deploymentAnnotations` and
    `validator.podAnnotations` replace the hard-coded collector endpoint, Reloader
    annotation and OpenTelemetry Operator annotation (empty by default).
  - `validator.storageClassName` defaults to the cluster default instead of
    `gp3-encrypted`.
  - `validator.service.type` and `redis.service.type` default to ClusterIP instead of
    NodePort.
  - `warmer.enabled` defaults to false.
  - `ingress.hostnames` defaults to `inferno.example.com`.
- The validator presets explanation moved into a Helm template comment, so editing it no
  longer changes `checksum/presets` and restarts the validator. Upgrading from the old
  chart changes that checksum once.

### Added

- `postgresSecret.existingSecret`, `warmer.bundle`, `validator.presets`, `redis.image`,
  `externalSecrets.refreshInterval`, `externalSecrets.remoteRef.property`.
- Fail-fast render errors when `httpRoute.enabled` has no `parentRefs`, when
  `redirectIngress.enabled` is set without `httpRoute.enabled`, and when External Secrets is
  enabled without the values it needs.

### Removed

- `capacityType`, `validatorAutoscaling`, `inferno.usesWrapper`,
  `inferno.performanceMonitoring` (no template read the last three).

### Known follow-ups

- The Bitnami postgresql subchart (15.5.17) pulls its image from the unmaintained
  `bitnamilegacy` archive. Replace it with a simple in-chart Postgres for disposable
  environments or CloudNativePG.
- The default validator anti-affinity has no `namespaceSelector`, so it applies within one
  namespace only; validators from several releases can share a node.
- INFERNO_HOST derivation assumes https and at least one hostname; plain-HTTP or
  port-forward installs must set `inferno.host`.
- Add the standard `app.kubernetes.io/*` labels (on metadata, since `app:` selectors are
  immutable).
- `imagePullPolicy: Always` on SHA-pinned images; `IfNotPresent` would avoid a registry
  round trip per pod start.
- Stale template fallbacks that only apply if a value is deleted (`-Xmx8g`,
  `SESSION_CACHE_SIZE` 6, old warmer suite ids).
- `externalSecrets.refreshInterval` defaults to 5s; a longer default suits a password that
  rotates rarely.
- `POSTGRES_PORT` comes from the subchart's `containerPorts` even for an external database.
- PVC sizes are not configurable.
- A plain `Ingress` alternative to the HTTPRoute for clusters without Gateway API.
- Image freshness: the Redis default (8.2) and the warmer's `python:3.12-slim` are behind
  current releases.
