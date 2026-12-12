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

{{/*
Deep-merges .src into the map .dst, in place. Maps merge key by key, every
other value (lists included) replaces, and a null deletes the key. Unlike
sprig's merge, false and 0 override a default.
Called with (dict "dst" map "src" map); renders nothing.
*/}}
{{- define "common.mergeInto" -}}
{{- $dst := .dst }}
{{- range $key, $value := .src }}
{{- if kindIs "invalid" $value }}
{{- $_ := unset $dst $key }}
{{- else if and (kindIs "map" $value) (kindIs "map" (get $dst $key)) }}
{{- $_ := include "common.mergeInto" (dict "dst" (get $dst $key) "src" $value) }}
{{- else }}
{{- $_ := set $dst $key (deepCopy $value) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Enabled entries of a dict, each deep-merged onto a copy of .defaults and
stored in .out under its key, without its `enabled` field. Disabled and
null entries are left out.
Called with (dict "entries" dict "defaults" map "out" dict); renders nothing.
*/}}
{{- define "common.mergeEntries" -}}
{{- $out := .out }}
{{- range $key, $entry := .entries }}
{{- if include "common.enabled" $entry }}
{{- $merged := dict }}
{{- $_ := include "common.mergeInto" (dict "dst" $merged "src" $.defaults) }}
{{- $_ = include "common.mergeInto" (dict "dst" $merged "src" $entry) }}
{{- $_ = unset $merged "enabled" }}
{{- $_ = set $out $key $merged }}
{{- end }}
{{- end }}
{{- end }}

{{/*
"true" when a value is set: not null and not an empty string, list or map.
false and 0 are set. Empty string otherwise.
*/}}
{{- define "common.isSet" -}}
{{- if or (kindIs "bool" .) (kindIs "int" .) (kindIs "int64" .) (kindIs "float64" .) (not (empty .)) -}}
true
{{- end -}}
{{- end }}
