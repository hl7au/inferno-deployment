{{/*
Name of the Secret the app and worker read POSTGRES_DB and POSTGRES_PASSWORD from.
postgresSecret.existingSecret wins when set; otherwise the chart's own
postgresql-secret, which is either rendered as a plain Secret
(templates/configs/postgresql-secret.yaml) or written by External Secrets
(templates/configs/external-secrets.yaml). The default name is fixed: renaming it
would make Argo CD delete and recreate the Secret on existing installs.
*/}}
{{- define "inferno.postgresSecretName" -}}
{{- .Values.postgresSecret.existingSecret | default "postgresql-secret" -}}
{{- end -}}

{{/*
nodeSelector and tolerations shared by inferno-app, inferno-worker, inferno-redis and
validator-api. Rendered at the pod spec indent (6 spaces).
*/}}
{{- define "inferno.nodePlacement" -}}
{{- with .Values.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
OpenTelemetry exporter env for a container, rendered only when
opentelemetry.endpoint is set. The app only configures the SDK when the endpoint is
present, so leaving it empty disables tracing. Argument: a dict with "root" (the
chart context) and "service" (OTEL_SERVICE_NAME).
*/}}
{{- define "inferno.otelEnv" -}}
{{- $otel := .root.Values.opentelemetry -}}
{{- if $otel.endpoint }}
- name: OTEL_SERVICE_NAME
  value: {{ .service | quote }}
- name: OTEL_EXPORTER_OTLP_ENDPOINT
  value: {{ $otel.endpoint | quote }}
- name: OTEL_EXPORTER_OTLP_PROTOCOL
  value: {{ $otel.protocol | default "http/protobuf" | quote }}
{{- end }}
{{- end -}}
