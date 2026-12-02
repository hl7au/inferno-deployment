# inferno-deployment

Deployment patterns for [Inferno](https://inferno-framework.github.io/) FHIR conformance
testing as run by HL7 Australia: a versioned, reusable Helm chart, a Docker Compose setup
for a single machine, and the documentation that explains the moving parts.

> **Not yet serving Sparked.** Until the cutover in [docs/migration.md](docs/migration.md),
> the Sparked environments still render the chart from hl7au/au-fhir-inferno
> (`infra/helm/inferno`), which stays the source of truth. The nightly `upstream-drift`
> workflow fails when a change there has not been ported here.

| Path | What |
|---|---|
| [`charts/inferno`](charts/inferno) | The Helm chart, published to `oci://ghcr.io/hl7au/charts/inferno` |
| [`examples/docker-compose`](examples/docker-compose) | Web, worker, validator, Redis and PostgreSQL on one machine or VM |
| [`examples/kubernetes-argocd`](examples/kubernetes-argocd) | An Argo CD Application and values consuming the OCI chart |
| [`docs/architecture.md`](docs/architecture.md) | The five components and what talks to what |
| [`docs/operations.md`](docs/operations.md) | The singleton validator, the 1.0.78 pin, sizing, INFERNO_HOST |
| [`docs/migration.md`](docs/migration.md) | Moving the Sparked environments onto the OCI chart |
| [`migration/`](migration) | TEMPORARY: translated Sparked values and the render-equivalence gate |

## Quick start

Kubernetes (the chart defaults need nothing but a default StorageClass; set your image,
hostnames, ingress and database in a values file, see
[examples/kubernetes-argocd/values.yaml](examples/kubernetes-argocd/values.yaml)):

```bash
helm install inferno oci://ghcr.io/hl7au/charts/inferno --version 0.1.0 \
  --namespace inferno --create-namespace -f my-values.yaml
```

Docker Compose:

```bash
cd examples/docker-compose && docker compose up -d   # then http://localhost:4567
```

## The chart

The chart runs `inferno-app` (Puma), `inferno-worker` (Sidekiq), a singleton
`validator-api` (HL7 validator-wrapper) with persistent package and terminology caches,
`inferno-redis`, and optionally an in-cluster PostgreSQL (Bitnami subchart). Platform
integrations are opt-in values, all off by default:

- `httpRoute.*`: a Gateway API HTTPRoute (and an optional 301 redirect route) attached to
  your Gateway; `httpRoute.envoyBackendTrafficPolicy` for Envoy Gateway.
- `externalSecrets.*`: the database password through the External Secrets Operator, from
  the chart's own AWS Secrets Manager store or any existing (Cluster)SecretStore; or
  `postgresSecret.existingSecret`.
- `nodeSelector`, `tolerations`, `affinity`, `validator.affinity`: node pools (for example
  Karpenter capacity types).
- `opentelemetry.endpoint`, `inferno.deploymentAnnotations`, `validator.podAnnotations`:
  tracing, Reloader and OpenTelemetry Operator hooks.
- `warmer.*`: a sidecar that re-warms validator sessions after a restart (AU test kits).

Every value is documented in [`values.yaml`](charts/inferno/values.yaml) and validated by
[`values.schema.json`](charts/inferno/values.schema.json), which rejects unknown keys.

## Releasing the chart

1. Change the chart, bump `version` in `charts/inferno/Chart.yaml` (CI enforces a bump) and
   add a [CHANGELOG.md](CHANGELOG.md) entry.
2. After the pull request merges, tag the merge commit `inferno-v<version>` and push the
   tag. `release.yaml` packages the chart and pushes it to
   `oci://ghcr.io/<owner>/charts`.

## CI

`ci.yaml` runs on every pull request and push: `helm lint`, `ct lint`, `ct install` in a
kind cluster with each `charts/inferno/ci/*-values.yaml`, rendering of the examples, and
the Sparked render-equivalence and invariant checks in `migration/`.

## License

Apache-2.0, see [LICENSE](LICENSE). The vendored Bitnami postgresql subchart is also
Apache-2.0.
