{{- define "app.labels" -}}
app.kubernetes.io/part-of: three-tier
app.kubernetes.io/managed-by: argocd
{{- end }}

{{/* Always by digest, so what was scanned is what runs. */}}
{{- define "app.image" -}}
{{- $digest := required (printf "images.%s is empty: run the release workflow first" .name) (index .root.Values.images .name) -}}
{{ required "registry is required" .root.Values.registry }}/{{ .name }}@{{ $digest }}
{{- end }}

{{- define "app.podSecurity" -}}
runAsNonRoot: true
seccompProfile: { type: RuntimeDefault }
{{- end }}

{{- define "app.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities: { drop: [ALL] }
{{- end }}

{{- define "app.spread" -}}
- maxSkew: 1
  topologyKey: kubernetes.io/hostname
  whenUnsatisfiable: ScheduleAnyway
  labelSelector:
    matchLabels: { app: {{ . }} }
{{- end }}
