{{/*
Enabled endpoints of a scrape, as a list: each dict key becomes the `port`,
its value is passed through. A null value deletes the port.
Called with (dict "name" "values key" "scrape" entry); returns YAML.
*/}}
{{- define "common.scrape.endpoints" -}}
{{- $endpoints := list }}
{{- range $port, $endpoint := .scrape.endpoints }}
{{- if kindIs "map" $endpoint }}
{{- $endpoints = append $endpoints (merge (dict "port" $port) $endpoint) }}
{{- end }}
{{- end }}
{{- if not $endpoints }}
{{- fail (printf "%s needs at least one endpoint: endpoints.<port>: {}" .name) }}
{{- end }}
{{- toYaml $endpoints }}
{{- end }}

{{/*
A VMServiceScrape or VMPodScrape.
Called with (dict "root" $ "name" key "scrape" entry "kind" kind "valuesKey" key-in-values "endpointsField" field).
*/}}
{{- define "common.scrape" -}}
{{- $where := printf "%s.%s" .valuesKey .name }}
{{- if not .scrape.selector }}
{{- fail (printf "%s.selector is required: an empty selector scrapes every Service or Pod of the namespaces" $where) }}
{{- end }}
apiVersion: operator.victoriametrics.com/v1beta1
kind: {{ .kind }}
metadata:
  name: {{ .name }}
  namespace: {{ .root.Release.Namespace }}
  labels:
    {{- include "common.labels" .root | nindent 4 }}
spec:
  namespaceSelector:
    matchNames:
      {{- toYaml (.scrape.namespaces | default (list .root.Release.Namespace)) | nindent 6 }}
  selector:
    {{- toYaml .scrape.selector | nindent 4 }}
  {{ .endpointsField }}:
    {{- include "common.scrape.endpoints" (dict "name" $where "scrape" .scrape) | nindent 4 }}
{{- end }}
