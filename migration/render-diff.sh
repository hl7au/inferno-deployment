#!/usr/bin/env bash
# Render equivalence gate for the Sparked cutover. TEMPORARY: deleted with the rest of
# migration/ once every Sparked environment runs the OCI chart.
#
# For each Sparked environment, render
#   OLD: the chart at hl7au/au-fhir-inferno infra/helm/inferno (pinned commit) with the
#        values files and inline Argo CD values that environment uses today, and
#   NEW: charts/inferno from this repository with migration/sparked-values/,
# normalise both, and diff. The diff must equal migration/expected/<env>.diff, whose every
# line is justified in docs/migration.md. Anything else fails.
#
# Normalisation is semantic, not textual:
#   * YAML comments are dropped (including Helm's "# Source:" lines): they never reach the
#     cluster.
#   * Quoted scalars are re-emitted in plain style where YAML allows it ("x" and x are the
#     same string; yq keeps the quotes a value needs to stay a string).
#   * Map keys are sorted and documents are ordered by kind, namespace and name: neither
#     order is meaningful to the Kubernetes API.
#   * A helm.sh/chart label naming the inferno chart is reduced to "inferno-CHART".
#     (Neither chart renders one today; the rule is there so a future label does not
#     masquerade as drift.)
# Resource names are NOT normalised: they must be identical, or Argo CD would delete and
# recreate the resource.
#
# Usage: migration/render-diff.sh [env ...]     (default: all environments)
# Env:   OLD_CHART_DIR  use this local copy of the old chart instead of fetching it
#        OLD_REF        au-fhir-inferno commit to fetch (default below)
#        UPDATE_EXPECTED=1  rewrite migration/expected/*.diff from the current output
#        HELM, YQ       binaries (default: helm, yq on PATH; yq is mikefarah/yq v4)
set -euo pipefail

HELM=${HELM:-helm}
YQ=${YQ:-yq}
OLD_REPO=${OLD_REPO:-https://github.com/hl7au/au-fhir-inferno}
# au-fhir-inferno master when the chart was extracted. Pinned so the comparison does not
# move under us, and so it keeps working after infra/helm is removed from master.
OLD_REF=${OLD_REF:-6c6aa351afea3f3abb722ba31f9216bdf27dd310}

ROOT=$(cd "$(dirname "$0")/.." && pwd)
MIG="$ROOT/migration"
NEW_CHART="$ROOT/charts/inferno"
VALS="$MIG/sparked-values"
FIX="$MIG/fixtures"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if [[ -z "${OLD_CHART_DIR:-}" ]]; then
  echo "Fetching $OLD_REPO@$OLD_REF (infra/helm/inferno)" >&2
  git -C "$WORK" init -q old
  git -C "$WORK/old" fetch -q --depth 1 "$OLD_REPO" "$OLD_REF"
  git -C "$WORK/old" checkout -q FETCH_HEAD -- infra/helm/inferno
  OLD_CHART_DIR="$WORK/old/infra/helm/inferno"
fi
OLD="$OLD_CHART_DIR"

# The flags au-fhir-inferno's quality-control.yaml passes for its preview render (a mirror
# of the inferno-previews ApplicationSet's inline values).
PREVIEW_OLD_FLAGS=(
  --set createNamespace=true
  --set capacityType=spot
  --set postgresql.enabled=true
  --set externalSecrets.enabled=false
  --set 'postgresql.externaldbhost='
  --set warmer.enabled=false
  --set autoscaling.enabled=false
  --set validatorAutoscaling.enabled=false
  --set inferno.imageUrl=ghcr.io/hl7au/au-fhir-inferno:ci-pr
  --set inferno.usesWrapper=true
  --set inferno.replicas=1
  --set inferno.workerReplicas=1
  --set validator.replicas=1
  --set validator.storageClassName=gp3-encrypted
  --set validator.sessionCacheSize=1
  --set validator.javaOpts=-Xmx2g
  --set validator.resources.requests.memory=3Gi
  --set validator.resources.requests.cpu=250m
  --set validator.resources.limits.memory=4Gi
  --set validator.resources.limits.cpu=2000m
  --set 'ingress.hostnames[0]=pr-0.preview.inferno.sparked-fhir.com'
)

# env -> release name, namespace (as the Argo CD Applications set them)
render() {
  local side=$1 env=$2
  case "$side/$env" in
    old/dev)
      "$HELM" template inferno-dev "$OLD" -n dev-inferno -f "$OLD/values.yaml" -f "$OLD/values-dev.yaml" ;;
    new/dev)
      "$HELM" template inferno-dev "$NEW_CHART" -n dev-inferno -f "$VALS/dev.yaml" ;;
    old/prod)
      "$HELM" template inferno-prod "$OLD" -n prod-inferno -f "$OLD/values.yaml" -f "$OLD/values-prod.yaml" \
        -f "$FIX/old-prod-argo-inline.yaml" ;;
    new/prod)
      "$HELM" template inferno-prod "$NEW_CHART" -n prod-inferno -f "$VALS/prod.yaml" -f "$VALS/prod-image.yaml" ;;
    old/ci-build)
      "$HELM" template inferno-ci-build "$OLD" -n ci-build-inferno -f "$OLD/values.yaml" -f "$OLD/values-ci-build.yaml" ;;
    new/ci-build)
      "$HELM" template inferno-ci-build "$NEW_CHART" -n ci-build-inferno -f "$VALS/ci-build.yaml" ;;
    old/preview)
      "$HELM" template inferno-pr-0 "$OLD" -n inferno-pr-0 "${PREVIEW_OLD_FLAGS[@]}" ;;
    new/preview)
      "$HELM" template inferno-pr-0 "$NEW_CHART" -n inferno-pr-0 -f "$VALS/preview.yaml" \
        -f "$FIX/inferno-previews-inline.yaml" ;;
    old/kit-preview)
      "$HELM" template aucore-pr-0 "$OLD" -n aucore-pr-0 -f "$OLD/values.yaml" -f "$OLD/values-preview.yaml" \
        -f "$FIX/kit-previews-inline.yaml" ;;
    new/kit-preview)
      "$HELM" template aucore-pr-0 "$NEW_CHART" -n aucore-pr-0 -f "$VALS/preview.yaml" \
        -f "$FIX/kit-previews-inline.yaml" ;;
    *) echo "unknown environment: $env" >&2; return 2 ;;
  esac
}

normalise() {
  "$YQ" eval-all '
    [.] | map(select(. != null))
    | sort_by(.kind, .metadata.namespace, .metadata.name)
    | .[]
    | ... comments = ""
    | (.. | select(tag == "!!str" and (style == "double" or style == "single"))) style = ""
    | (.. | select(tag == "!!map" and has("helm.sh/chart")) | ."helm.sh/chart") |= sub("^inferno(-helmd)?-.*$"; "inferno-CHART")
    | sort_keys(..)
    | split_doc
  ' -
}

envs=("$@")
[[ ${#envs[@]} -gt 0 ]] || envs=(dev prod ci-build preview kit-preview)

status=0
for env in "${envs[@]}"; do
  render old "$env" | normalise > "$WORK/$env.old.yaml"
  render new "$env" | normalise > "$WORK/$env.new.yaml"
  # Labels make the diff self-describing; the header lines are stable across runs.
  # Em and en dashes in the old chart's text are spelled out as {U+2014} and {U+2013} so
  # the recorded diffs stay plain ASCII punctuation.
  { diff -u --label "old/$env" --label "new/$env" "$WORK/$env.old.yaml" "$WORK/$env.new.yaml" || true; } \
    | sed -e $'s/\xe2\x80\x94/{U+2014}/g' -e $'s/\xe2\x80\x93/{U+2013}/g' > "$WORK/$env.diff"
  expected="$MIG/expected/$env.diff"
  if [[ "${UPDATE_EXPECTED:-}" == 1 ]]; then
    cp "$WORK/$env.diff" "$expected"
  fi
  if [[ ! -s "$WORK/$env.diff" ]]; then
    echo "$env: renders identical"
  else
    echo "$env: $(grep -c '^[-+][^-+]' "$WORK/$env.diff" || true) changed line(s)"
  fi
  if ! cmp -s "$WORK/$env.diff" "$expected" 2>/dev/null; then
    echo "::error::$env: render diff does not match migration/expected/$env.diff" >&2
    diff -u "$expected" "$WORK/$env.diff" >&2 || true
    status=1
  fi
done
exit $status
