# Changelog

All notable changes to the `inferno` chart. The chart follows semantic versioning; while
it is 0.x, a minor bump may change values.

## inferno 0.1.0 (unreleased)

First release, extracted from `infra/helm/inferno` (chart `inferno-helmd` 0.2.0) in
hl7au/au-fhir-inferno at 6c6aa351afea3f3abb722ba31f9216bdf27dd310. Rendered resource names
are unchanged, so an existing release upgrades in place; see docs/migration.md for the
Sparked cutover and the render comparison.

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
    `validator.podAnnotations` replace the hard-coded Sparked collector endpoint, Reloader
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
- More in docs/migration.md, "Follow-ups noticed".
