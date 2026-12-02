#!/usr/bin/env bash
# Sparked environment invariants, ported from the "Helm chart renders" step of
# hl7au/au-fhir-inferno .github/workflows/quality-control.yaml and run against
# charts/inferno with migration/sparked-values/. TEMPORARY: these move to sparked-argo
# with the values files at cutover (or are dropped with migration/).
#
# Every assertion is an explicit if/exit rather than "! grep -q": under set -e bash does
# not exit when a failing command's status is inverted with !, so the negated form would
# pass whether or not the pattern matched.
set -euo pipefail

HELM=${HELM:-helm}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CHART="$ROOT/charts/inferno"
VALS="$ROOT/migration/sparked-values"
FIX="$ROOT/migration/fixtures"

fail() { echo "::error::$*" >&2; exit 1; }
must() { local what=$1 pattern=$2 text=$3; grep -qE -- "$pattern" <<<"$text" || fail "$what: expected /$pattern/"; }
mustnt() { local what=$1 pattern=$2 text=$3; if grep -qE -- "$pattern" <<<"$text"; then fail "$what: unexpected /$pattern/"; fi; }

dev() { "$HELM" template inferno-dev "$CHART" -n dev-inferno -f "$VALS/dev.yaml" "$@"; }
prod() { "$HELM" template inferno-prod "$CHART" -n prod-inferno -f "$VALS/prod.yaml" -f "$VALS/prod-image.yaml" "$@"; }
ci_build() { "$HELM" template inferno-ci-build "$CHART" -n ci-build-inferno -f "$VALS/ci-build.yaml" "$@"; }
preview() { "$HELM" template inferno-pr-0 "$CHART" -n inferno-pr-0 -f "$VALS/preview.yaml" -f "$FIX/inferno-previews-inline.yaml" "$@"; }
kit_preview() { "$HELM" template aucore-pr-0 "$CHART" -n aucore-pr-0 -f "$VALS/preview.yaml" -f "$FIX/kit-previews-inline.yaml" "$@"; }

echo "::group::every environment renders"
for env in dev prod ci_build preview kit_preview; do
  "$env" > /dev/null
  echo "$env renders"
done
echo "::endgroup::"

echo "::group::ci-build invariants"
# Only the ci-build environment registers the CI-build suites and rolls its validator
# with the app image; staging and production must do neither, and production must offer
# no CI-build host to its kit pages.
ci_render=$(ci_build)
must ci-build 'INFERNO_CI_BUILD_SUITES: "true"' "$ci_render"
must ci-build 'checksum/app-image:' "$ci_render"
for env in dev prod; do
  render=$("$env")
  must "$env" 'INFERNO_CI_BUILD_SUITES: "false"' "$render"
  mustnt "$env (would restart its validator on every app deploy)" 'checksum/app-image:' "$render"
done
must prod 'INFERNO_CI_BUILD_HOST: ""' "$(prod)"
echo "::endgroup::"

echo "::group::production rollout invariants"
prod_render=$(prod)
# The old-hostname 301 is a Gateway API RequestRedirect filter; a mistake here loses the
# redirect silently, so assert the filter and its target.
must prod 'type: RequestRedirect' "$prod_render"
must prod 'hostname: "inferno.hl7.org.au"' "$prod_render"
prod_app=$(prod --show-only templates/deployments/inferno.deployment.yaml)
must prod-app 'path: /healthz/live' "$prod_app"
must prod-app 'path: /healthz/ready' "$prod_app"
prod_worker=$(prod --show-only templates/deployments/inferno-worker.deployment.yaml)
must prod-worker 'scripts/sidekiq_health.rb' "$prod_worker"
prod_hpa=$(prod --show-only templates/deployments/inferno.hpa.yaml)
must prod-hpa 'minReplicas: 2' "$prod_hpa"
must prod-hpa 'maxReplicas: 6' "$prod_hpa"
# The nginx layer is gone: no nginx workload may render, and / reaches the app directly.
mustnt prod 'name: redirect-nginx' "$prod_render"
mustnt prod 'name: nginx(-app|-config)?$' "$prod_render"
prod_route=$(prod --show-only templates/configs/inferno-httproute.yaml)
must prod-route 'name: inferno$' "$prod_route"
must prod-route 'port: 4567' "$prod_route"
echo "::endgroup::"

echo "::group::extraction invariants"
# Platform specifics that are values in the generic chart must still be set for Sparked.
for env in dev prod ci_build preview kit_preview; do
  render=$("$env")
  must "$env" 'name: main-gateway' "$render"
  must "$env" 'kind: BackendTrafficPolicy' "$render"
  must "$env" 'karpenter.sh/capacity-type: (spot|on-demand)' "$render"
  must "$env" 'storageClassName: gp3-encrypted' "$render"
  must "$env" 'OTEL_EXPORTER_OTLP_ENDPOINT' "$render"
done
must prod 'karpenter.sh/capacity-type: on-demand' "$prod_render"
must prod 'key: dedicated' "$prod_render"
must prod 'name: session-warmer' "$prod_render"
echo "::endgroup::"

echo "all Sparked invariants hold"
