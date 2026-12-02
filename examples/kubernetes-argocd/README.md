# Inferno with Argo CD

`application.yaml` deploys the `inferno` chart from `oci://ghcr.io/hl7au/charts` with
values from your own configuration repository (`values.yaml` is a starting point).

1. Copy `values.yaml` into your configuration repository and adjust hostnames, the Gateway
   parent, the database and the validator sizing.
2. Edit the second source in `application.yaml` to point at that repository.
3. `kubectl apply -n argocd -f application.yaml`.

To try the chart without Argo CD:

```bash
helm install inferno oci://ghcr.io/hl7au/charts/inferno --version 0.1.0 \
  --namespace inferno --create-namespace -f values.yaml
```

The HL7 AU / Sparked environments use the same pattern with one more source: the prod
image pin lives in the application repository and is listed as the last value file, so a
release promotion is a reviewed pull request there. See
[docs/migration.md](../../docs/migration.md).
