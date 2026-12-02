# Migration: Sparked environments onto the OCI chart

> **Until the cutover, hl7au/au-fhir-inferno `infra/helm/inferno` is the source of truth.**
> Chart and values changes land there first (HL7 AU keeps it that way through the December
> 2026 connectathon) and are ported here; see [Keeping in step until the cutover](#keeping-in-step-until-the-cutover).

Today the Sparked Argo CD Applications render the chart straight from
`hl7au/au-fhir-inferno` (`path: infra/helm/inferno`, `targetRevision: master`, or the PR
head for aggregator previews). After the migration they consume a released chart version
from `oci://ghcr.io/hl7au/charts/inferno`, environment values live in aehrc/sparked-argo,
and `infra/helm` is removed from au-fhir-inferno.

This is an extraction, not a redesign: every Sparked environment must render the same
objects before and after, apart from the residuals justified in
[Render equivalence](#render-equivalence).

## Effective values today

Inline Argo CD values count as part of an environment's values. Snapshot of sparked-argo
origin/main a0bb0eeba6b7ba89a4a8985d63963d431f45cbae and au-fhir-inferno origin/master
6c6aa351afea3f3abb722ba31f9216bdf27dd310:

| Application | Release / namespace | Chart source | Value files (in order) | Inline values |
|---|---|---|---|---|
| inferno-dev | inferno-dev / dev-inferno | au-fhir-inferno master | values.yaml, values-dev.yaml, `$deploy/apps/inferno-dev/image-values.yaml` | none |
| inferno-prod | inferno-prod / prod-inferno | au-fhir-inferno master | values.yaml, values-prod.yaml | on-demand toleration |
| inferno-ci-build | inferno-ci-build / ci-build-inferno | au-fhir-inferno master | values.yaml, values-ci-build.yaml, `$deploy/apps/inferno-ci-build/image-values.yaml` | none |
| inferno-previews (ApplicationSet) | inferno-pr-N | au-fhir-inferno **PR head** | values.yaml | the whole preview policy, hostname, image |
| kit-previews (ApplicationSet) | `<kit>`-pr-N | au-fhir-inferno master | values.yaml, values-preview.yaml | hostname, image, healthProbes off, createNamespace off, subchart NetworkPolicy off |

## Cutover plan

Each step is reversible by pointing the Application back at the git path until step 4.

### 1. Publish 0.x to OCI (after the move to hl7au)

1. Done: the repository lives at hl7au, so the package publishes to
   `ghcr.io/hl7au/charts/inferno` and can be public like the au-fhir-inferno images.
2. Run the `upstream-drift` workflow by hand and confirm it passes against au-fhir-inferno's
   current master (port anything it reports first). Then merge the initial pull request, then push the tag `inferno-v0.1.0`. `release.yaml`
   packages the chart and pushes it to `oci://ghcr.io/hl7au/charts`.
3. Done 2026-12-02: `inferno-v0.1.0` is published, public and linked to the repository.
4. Allow the source: add `ghcr.io/hl7au/charts` to `sourceRepos` of every AppProject whose
   Applications will use the chart. A repository Secret with `enableOCI` is only needed
   where Argo CD does not already resolve public OCI chart sources; Sparked's Argo CD
   (3.6.2) resolves them as a bare `repoURL` plus `chart`, so it needs none.

### 2. Switch the Applications in sparked-argo, one at a time

For each environment: move the translated values file from `migration/sparked-values/` into
sparked-argo, change the chart source, and compare with `argocd app diff` before syncing.
The expected live difference is the `checksum/presets` annotation (one validator restart);
anything else means stop and investigate.

1. **inferno-dev.** `migration/sparked-values/dev.yaml` becomes
   `apps/inferno-dev/values.yaml`. The chart source becomes
   `repoURL: ghcr.io/hl7au/charts`, `chart: inferno`, `targetRevision: 0.1.0`, with value
   files `$deploy/apps/inferno-dev/values.yaml` then `$deploy/apps/inferno-dev/image-values.yaml`
   (Image Updater keeps writing the latter, unchanged). Add `values.yaml` to the
   `directory.exclude` of the existing manifest source next to `image-values.yaml`, or that
   source will try to apply it as a manifest. Verify staging: pods Ready, a session created
   and a test run completed.
2. **Previews.** `migration/sparked-values/preview.yaml` becomes
   `apps/inferno-previews/values.yaml`, read by both ApplicationSets through a `ref` source on
   sparked-argo. Each ApplicationSet keeps only its per-preview values inline:
   - inferno-previews: `createNamespace: false`, the `pr-N` hostname, the `<sha>-pr` image,
     `postgresql.primary.networkPolicy.enabled: false`.
   - kit-previews: exactly its current inline block.

   Behaviour change to accept: aggregator previews stop rendering the chart from the PR
   head, so a chart change is no longer previewed by an au-fhir-inferno PR. Chart changes are
   tested in this repository instead (`ct install` in kind on every pull request).
   Drop the obsolete `usesWrapper` and `validatorAutoscaling` keys from the inline block: the
   new schema rejects them.
3. **inferno-ci-build.** `migration/sparked-values/ci-build.yaml` becomes
   `apps/inferno-ci-build/values.yaml`; Image Updater's `image-values.yaml` stays last.
4. **inferno-prod.** See step 3 below for the source layout. Cut over outside a
   connectathon or test event: the presets checksum restarts the validator once, and the
   warmer then rebuilds the hot suites.

After each switch, bump `targetRevision` only deliberately, by pull request, after reading
CHANGELOG.md.

### 3. The prod image pin and the prod review gate

Today `build-and-release-package.yaml` in au-fhir-inferno opens a `promote/prod-<sha>` pull
request that edits `infra/helm/inferno/values-prod.yaml` `imageUrl`; merging it is the prod
deploy, `prod-release.yaml` cuts the `vX.Y.Z` tag and GitHub Release on merge, and
CODEOWNERS on `/infra/` (Kyle and Brett) is the prod gate.

**The image pin stays in au-fhir-inferno.** The stage 1 branch (`chore/prod-image-pin`) adds `deploy/prod-image.yaml`
there, a values fragment holding only `inferno.imageUrl` for prod. The promote PR, the tag
and Release cut on merge, and the CODEOWNERS gate (Kyle and Brett on `/deploy/`) all stay
in au-fhir-inferno, unchanged apart from the file path.

At cutover inferno-prod in sparked-argo becomes a multi-source Application:

```yaml
sources:
  - repoURL: ghcr.io/hl7au/charts
    chart: inferno
    targetRevision: 0.1.0
    helm:
      valueFiles:
        - $deploy/apps/inferno-prod/values.yaml   # prod sizing, hostnames, secrets: from migration/sparked-values/prod.yaml, no imageUrl
        - $app/deploy/prod-image.yaml             # LAST: the promoted image
  - repoURL: https://github.com/aehrc/sparked-argo
    targetRevision: HEAD
    ref: deploy
  - repoURL: https://github.com/hl7au/au-fhir-inferno
    targetRevision: master
    ref: app
```

`migration/sparked-values/prod.yaml` already leaves `imageUrl` out, and `render-diff.sh`
passes `prod-image.yaml` last in the same way, so the comparison covers the image.

**What does change in governance:** prod *configuration* (chart version, sizing,
hostnames, secrets, the toleration) moves from au-fhir-inferno's `/infra/` CODEOWNERS gate to
sparked-argo. Add a CODEOWNERS entry for `apps/inferno-prod/` in the pull request that
creates it; whether such an entry is enforced, and who reviews prod configuration there,
depends on that repository's plan and branch rules and is the platform team's decision.
This repository's `.github/CODEOWNERS` names the release owners for chart changes.

Rejected alternative: moving the promote PR into sparked-argo would need a cross-repo token
and would separate the release tag from the deploy merge.

**Ordering constraint.** inferno-prod can only read `$app/deploy/prod-image.yaml` once that
file is on au-fhir-inferno master, while the old inferno-prod source still reads
`infra/helm` until the switch. So the au-fhir-inferno side is two stacked branches:

- `chore/prod-image-pin` (stage 1, merge **before** the prod switch): adds
  `deploy/prod-image.yaml`, has the promote workflow bump both it and `values-prod.yaml`,
  makes quality-control fail if the two differ, and adds the `/deploy/` CODEOWNERS entry.
  Safe to merge any time; nothing reads the new file yet.
- `chore/move-chart-to-inferno-deployment` (stage 3, on top of stage 1): the removal in
  step 4 below.

### 4. Only then remove the chart from au-fhir-inferno

Merge `chore/move-chart-to-inferno-deployment` once every Application above runs the OCI
chart and `argocd app diff` is clean for each. It deletes `infra/helm`, removes the helm
render step from `quality-control.yaml` (this repository's CI carries it) and the
`values-prod.yaml` equality check, and has the promote workflow edit only
`deploy/prod-image.yaml`. Then delete `migration/` here in a follow-up pull request.

## The AWS resources move separately

HL7 AU's database and IAM role are Terraform, not part of this chart. They move from
au-fhir-inferno to the Sparked infrastructure repository on their own schedule, independent
of the Application switch above, and are tracked there.

## Keeping in step until the cutover

While au-fhir-inferno is the source of truth, every change to its `infra/helm/inferno`
(templates, `values.yaml`, `values-*.yaml`, including prod promotions) has to be ported
here before the cutover, or the cutover silently reverts it.

- `.github/workflows/upstream-drift.yaml` runs `render-diff.sh` nightly (and on demand)
  against au-fhir-inferno's current master. It fails when any environment's render differs
  from the old chart by more than the justified residuals in `migration/expected/`.
- To port: make the matching change in `charts/inferno` or `migration/sparked-values/`,
  update `migration/sparked-values/prod-image.yaml` if prod was promoted, move `OLD_REF` in
  `render-diff.sh` to the au-fhir-inferno commit you ported up to, and run
  `migration/render-diff.sh` until it passes. The pull request's CI re-checks it at that
  pinned commit.
- First port (2026-12-02): au-fhir-inferno #236 (validator-wrapper 1.0.86 and its notes,
  warmer AU Core suites back to `au_core_v300_preview1`) and #235 (prod promoted to
  `2efde55e`).

At the cutover, the last port is the one at au-fhir-inferno's final master before the
Applications switch; after it, changes land here and in sparked-argo only.

## Render equivalence

`migration/render-diff.sh` renders the old chart at au-fhir-inferno 6c6aa351 with each
environment's current values (value files plus inline Argo CD values, preview with the
`--set` flags from `quality-control.yaml`) and the new chart with
`migration/sparked-values/`, then compares them. It runs in CI on every pull request.

Normalisation drops only what never reaches the API server or is order-insensitive: YAML
comments, map key order, scalar quoting style, document order. Resource names are compared
as rendered: **every resource name is identical**, so Argo CD updates in place and deletes
nothing. Neither chart renders a `helm.sh/chart` or `app.kubernetes.io/version` label on its
own resources; the Bitnami subchart's labels are unchanged because the subchart is the same
version.

Not compared: the Image Updater files for dev and ci-build (they set only `imageUrl`, stay in
sparked-argo and remain the last value file), and the sample per-PR values for the previews
(`migration/fixtures/`).

### Result

| Environment | Release / namespace | Result |
|---|---|---|
| dev | inferno-dev / dev-inferno | 1 changed value: `checksum/presets` |
| prod | inferno-prod / prod-inferno | `checksum/presets`, and 4 comment lines in the warmer script |
| ci-build | inferno-ci-build / ci-build-inferno | 1 changed value: `checksum/presets` |
| preview | inferno-pr-0 / inferno-pr-0 | 1 changed value: `checksum/presets` |
| kit-preview | aucore-pr-0 / aucore-pr-0 | 1 changed value: `checksum/presets` |

The exact diffs are recorded in `migration/expected/<env>.diff` and CI fails on anything
else.

### Justified residuals

1. **`spec.template.metadata.annotations.checksum/presets` on Deployment `validator-api`
   (all environments).** The annotation hashes the rendered `validator-presets` ConfigMap
   template. The old template carried a long explanation as YAML comments (with em dashes),
   so the hash covered comments. The new template keeps that explanation in a Helm template
   comment, which is not rendered, so the hash now covers only the ConfigMap itself. The
   ConfigMap's data (`presets.json: []`) is unchanged. Effect: the validator pod template
   changes once, so each environment's validator restarts once at its cutover sync and pays
   one cold engine build per suite (~50s each; in prod the warmer rebuilds the hot suites).
   After that, editing the explanation no longer restarts any validator.
2. **`data.warmer.py` in ConfigMap `validator-warmer` (prod only, 4 lines).** Em dashes in
   the script's docstring and one comment became a colon or semicolon (the repository allows
   no em or en dashes). No code changes. The ConfigMap is not hashed into any pod, so nothing
   restarts: the kubelet refreshes the mounted file and the running sidecar keeps the script
   it already loaded; the next restart runs the same logic.

## Where every old file goes

| au-fhir-inferno (infra/helm/inferno/...) | New home |
|---|---|
| `Chart.yaml` | `charts/inferno/Chart.yaml` (renamed `inferno`, 0.1.0, no icon, no appVersion) |
| `Chart.lock`, `charts/postgresql-15.5.17.tgz` | `charts/inferno/` (same subchart version, vendored) |
| `.helmignore` | `charts/inferno/.helmignore` (plus `ci/`) |
| `values.yaml` | `charts/inferno/values.yaml` (generic defaults; see the key map below) |
| `values.schema.json` | `charts/inferno/values.schema.json` (extended for every new value) |
| `files/warmer.py`, `files/warmer-bundle.json` | `charts/inferno/files/` (bundle overridable through `warmer.bundle`) |
| `templates/**` | `charts/inferno/templates/**`, same file names, plus `_helpers.tpl` |
| `values-dev.yaml` | `migration/sparked-values/dev.yaml`, then sparked-argo `apps/inferno-dev/values.yaml` |
| `values-prod.yaml` (all but `imageUrl`) | `migration/sparked-values/prod.yaml`, then sparked-argo `apps/inferno-prod/values.yaml` |
| `values-prod.yaml` `inferno.imageUrl` | au-fhir-inferno `deploy/prod-image.yaml` (stand-in here: `migration/sparked-values/prod-image.yaml`) |
| `values-ci-build.yaml` | `migration/sparked-values/ci-build.yaml`, then sparked-argo `apps/inferno-ci-build/values.yaml` |
| `values-preview.yaml` | `migration/sparked-values/preview.yaml`, then sparked-argo `apps/inferno-previews/values.yaml` |
| sparked-argo `apps/inferno-prod.yaml` inline tolerations | `migration/sparked-values/prod.yaml` |
| sparked-argo `apps/inferno-previews.yaml` inline policy | `migration/sparked-values/preview.yaml` (per-PR keys stay inline) |
| au-fhir-inferno `quality-control.yaml` helm render step | `migration/check-invariants.sh` and `migration/render-diff.sh`, run by `.github/workflows/ci.yaml` |
| au-fhir-inferno `infra/README.md` (Helm part) | `README.md`, `docs/architecture.md`, `docs/operations.md` |
| au-fhir-inferno `infra/aws-impl/` (RDS Terraform) | not moved: AWS account infrastructure for the Sparked databases, out of scope for a generic chart; stays with its owners |

## Values key map (old chart to new chart)

| Old key | New key | Note |
|---|---|---|
| `capacityType: spot` / `on-demand` | `nodeSelector."karpenter.sh/capacity-type"` | the old default was on-demand; the new chart sets nothing |
| (fixed `kubernetes.io/arch: amd64`) | `nodeSelector."kubernetes.io/arch"` | still the default |
| (fixed validator podAntiAffinity) | `validator.affinity` | same rule is the default |
| (fixed `parentRefs: main-gateway/default`) | `httpRoute.enabled`, `httpRoute.parentRefs` | off by default |
| (BackendTrafficPolicy always rendered) | `httpRoute.envoyBackendTrafficPolicy.enabled` | off by default |
| (fixed OTel endpoint on app and worker) | `opentelemetry.endpoint`, `opentelemetry.protocol` | empty by default: no OTEL_* env |
| (fixed `reloader.stakater.com/auto`) | `inferno.deploymentAnnotations` | empty by default |
| (fixed OTel Operator inject-java annotation) | `validator.podAnnotations` | empty by default |
| (NodePort Services) | `validator.service.type`, `redis.service.type` | ClusterIP by default |
| (fixed `redis:8.2-alpine`) | `redis.image` | same default |
| (fixed `presets.json: []`) | `validator.presets` | same default |
| `validator.storageClassName: gp3-encrypted` (default) | `validator.storageClassName` | default now empty (cluster default) |
| `externalSecrets.secretArn` | `externalSecrets.remoteRef.key` | |
| `externalSecrets.roleArn` | `externalSecrets.aws.roleArn` | |
| `externalSecrets.region` (default ap-southeast-2) | `externalSecrets.aws.region` | no default |
| (none) | `externalSecrets.secretStoreRef`, `externalSecrets.refreshInterval`, `externalSecrets.remoteRef.property` | new |
| (none) | `postgresSecret.existingSecret` | new |
| (none) | `warmer.bundle` | new |
| `warmer.enabled: true` (default) | `warmer.enabled` | default now false |
| `ingress.hostnames` default `example.inferno.sparked-fhir.com`, ... | same key | default now `inferno.example.com` |
| `inferno.imageUrl` placeholder | same key | placeholder renamed |
| `inferno.usesWrapper`, `inferno.performanceMonitoring`, `validatorAutoscaling` | removed | were already unread |
| everything else | unchanged | |

## Follow-ups noticed (not done here: no behaviour change in the extraction)

- Replace the Bitnami postgresql subchart (images from the unmaintained `bitnamilegacy`
  archive) with a simple in-chart Postgres for previews or CloudNativePG.
- The validator anti-affinity is namespace-scoped, not cluster-wide as the old comments
  claimed: preview validators in different namespaces can share a node. Add
  `namespaceSelector: {}` in the Sparked values (a scheduling change, so it needs its own
  review).
- INFERNO_HOST: the derivation assumes https and at least one hostname; a plain-HTTP or
  port-forward install must set `inferno.host` by hand. Consider an explicit scheme value or
  a localhost fallback.
- Add the standard `app.kubernetes.io/*` labels (selectors use `app:` and are immutable, so
  only on metadata, or with a planned recreate).
- `imagePullPolicy: Always` on SHA-pinned images; `IfNotPresent` would avoid a registry
  round trip per pod start.
- Template fallbacks are stale and only bite if a value is deleted: `-Xmx8g`,
  `SESSION_CACHE_SIZE` 6, warmer suites `au_core_v100,au_core_v200` and `suite_100preview`.
- The ExternalSecret refreshes every 5s, which is many Secrets Manager calls for a value
  that rotates rarely.
- `POSTGRES_PORT` comes from the subchart's `containerPorts` even for an external database.
- PVC sizes (5Gi, 2Gi, 5Gi) are not configurable.
- A plain `Ingress` alternative to the HTTPRoute for clusters without Gateway API.
- `quality-control.yaml`'s preview flags had drifted from the real inferno-previews block
  (createNamespace true versus false, no NetworkPolicy switch); the shared `preview.yaml`
  removes the duplication.
- Image freshness: the chart's Redis default is 8.2 (8.10.3 on Docker Hub on 2026-11-23) and
  the warmer runs `python:3.12-slim` (3.15.2 current); bump both in a chart release of
  their own.
