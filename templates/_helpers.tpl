{{/*
Labels on every resource. Names are never derived from the release: they are
the dict keys the app chooses, so a resource moved here from another chart
keeps its name and is adopted in place.
*/}}
{{- define "common.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
"true" when a dict entry is rendered: a map (null deletes the entry) whose
`enabled` is not false. Empty string otherwise, so it reads as false in `if`.
*/}}
{{- define "common.enabled" -}}
{{- if and (kindIs "map" .) (ne (toString (get . "enabled")) "false") -}}
true
{{- end -}}
{{- end }}
