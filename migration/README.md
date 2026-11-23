# migration/ (TEMPORARY)

Everything in this directory exists only for the Sparked cutover from the git-path chart in
hl7au/au-fhir-inferno (`infra/helm/inferno`) to the OCI chart published from this
repository. It is **deleted** once every Sparked environment runs the OCI chart. The plan
and the governance change are in [docs/migration.md](../docs/migration.md).

| Path | What it is | Where it goes at cutover |
|---|---|---|
| `sparked-values/dev.yaml` | inferno-dev values, translated to the new chart | sparked-argo `apps/inferno-dev/values.yaml` |
| `sparked-values/prod.yaml` | inferno-prod values, **without** `inferno.imageUrl` | sparked-argo `apps/inferno-prod/values.yaml` |
| `sparked-values/prod-image.yaml` | test stand-in for the prod image pin | nowhere: the real file is `deploy/prod-image.yaml` in au-fhir-inferno |
| `sparked-values/ci-build.yaml` | inferno-ci-build values | sparked-argo `apps/inferno-ci-build/values.yaml` |
| `sparked-values/preview.yaml` | shared preview policy (both preview ApplicationSets) | sparked-argo `apps/inferno-previews/values.yaml` |
| `fixtures/` | snapshots of inline Argo CD values used by the comparison | nowhere |
| `render-diff.sh` | old-versus-new render comparison | deleted |
| `expected/*.diff` | the accepted residual diff per environment | deleted |
| `check-invariants.sh` | prod and ci-build invariants ported from au-fhir-inferno's quality-control.yaml | sparked-argo CI, or deleted |

These files are not consumed by any deployment from here. Edits made in sparked-argo after
cutover do not flow back.

## The gate

```bash
migration/render-diff.sh            # all environments
migration/render-diff.sh prod       # one
migration/check-invariants.sh
```

`render-diff.sh` renders the old chart at a pinned au-fhir-inferno commit with each
environment's current values (values files plus the inline values in the Argo CD
Applications), renders `charts/inferno` with the translated values, normalises both (YAML
comments, key order, quoting style, document order) and diffs. The result must equal
`expected/<env>.diff`; every line in those files is justified in
[docs/migration.md](../docs/migration.md#render-equivalence). It needs `helm`, `git` and
mikefarah `yq` v4.

The image tags in `dev.yaml` and `ci-build.yaml` are seeds: Argo CD Image Updater's
`image-values.yaml` files in sparked-argo stay the last value file of those Applications
and override them, exactly as today. They are not part of the comparison on either side.

If a chart change legitimately changes a Sparked render, regenerate the expected diffs with
`UPDATE_EXPECTED=1 migration/render-diff.sh` and justify the new lines in
docs/migration.md in the same pull request.
