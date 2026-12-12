{{/*
Selector labels of a workload's pods. Never changes once deployed: a
Deployment selector is immutable.
Called with (dict "root" $ "name" workload-key).
*/}}
{{- define "common.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{/*
Labels on every resource of a workload: the common labels, which hold the
instance, plus the name, so they include the selector labels.
Called with (dict "root" $ "name" workload-key).
*/}}
{{- define "common.workloadLabels" -}}
{{ include "common.labels" .root }}
app.kubernetes.io/name: {{ .name }}
{{- end }}

{{/*
A workload with every default applied, written into .out. Each level is
deep-merged onto its entry of `defaults`: the workload onto
defaults.workload, each container and init container onto defaults.container,
each port onto defaults.port, each Service onto defaults.service. Disabled and
null entries are dropped, so templates only ever see what is rendered.
Called with (dict "root" $ "name" key "values" entry "out" dict); renders nothing.
*/}}
{{- define "common.workload" -}}
{{- $defaults := .root.Values.defaults }}
{{- $where := printf "workloads.%s" .name }}
{{- $w := .out }}
{{- $_ := include "common.mergeInto" (dict "dst" $w "src" $defaults.workload) }}
{{- $_ = include "common.mergeInto" (dict "dst" $w "src" .values) }}
{{- $_ = unset $w "enabled" }}
{{- $portNames := dict }}
{{- range $field := list "containers" "initContainers" }}
{{- $containers := dict }}
{{- $_ := include "common.mergeEntries" (dict "entries" (get $w $field) "defaults" $defaults.container "out" $containers) }}
{{- range $cname, $c := $containers }}
{{- $ports := dict }}
{{- $_ := include "common.mergeEntries" (dict "entries" $c.ports "defaults" $defaults.port "out" $ports) }}
{{- range $pname, $port := $ports }}
{{- if not $port.containerPort }}
{{- fail (printf "%s.%s.%s.ports.%s.containerPort is required" $where $field $cname $pname) }}
{{- end }}
{{- if hasKey $portNames $pname }}
{{- fail (printf "%s: port name %s is used by both %s and %s; port names are unique in a pod" $where $pname (get $portNames $pname) $cname) }}
{{- end }}
{{- $_ := set $portNames $pname $cname }}
{{- end }}
{{- $_ := set $c "ports" $ports }}
{{- end }}
{{- $_ := set $w $field $containers }}
{{- end }}
{{- if not $w.containers }}
{{- fail (printf "%s needs at least one container: containers.<name>.image" $where) }}
{{- end }}
{{- $service := dict }}
{{- $_ = include "common.mergeInto" (dict "dst" $service "src" $defaults.service) }}
{{- $_ = include "common.mergeInto" (dict "dst" $service "src" ($w.service | default dict)) }}
{{- $_ = set $w "service" $service }}
{{- $extraServices := dict }}
{{- $_ = include "common.mergeEntries" (dict "entries" $w.extraServices "defaults" $defaults.service "out" $extraServices) }}
{{- $_ = set $w "extraServices" $extraServices }}
{{- end }}

{{/*
Image reference: repository, then :tag, then @digest. A tag or a digest is required.
Called with (dict "where" path "image" image-values).
*/}}
{{- define "common.image" -}}
{{- $image := .image | default dict }}
{{- $ref := required (printf "%s.image.repository is required" .where) $image.repository }}
{{- if not (or $image.tag $image.digest) }}
{{- fail (printf "%s.image needs a tag or a digest" .where) }}
{{- end }}
{{- with $image.tag }}
{{- $ref = printf "%s:%s" $ref (toString .) }}
{{- end }}
{{- with $image.digest }}
{{- $ref = printf "%s@%s" $ref . }}
{{- end }}
{{- $ref }}
{{- end }}

{{/*
A container spec as YAML (a map, not a list item). Probes without a handler
check the container's first TCP port, in name order; without one they are
left out. Init containers get probes only as native sidecars
(restartPolicy: Always), the only kind Kubernetes allows them on.
Called with (dict "where" path "name" key "container" merged-container "init" bool).
*/}}
{{- define "common.container" -}}
{{- $c := .container }}
{{- $spec := dict "name" .name "image" (include "common.image" (dict "where" .where "image" $c.image)) }}
{{- with $c.image.pullPolicy }}
{{- $_ := set $spec "imagePullPolicy" . }}
{{- end }}
{{- range $field := list "command" "args" "workingDir" "envFrom" "lifecycle" "restartPolicy" "securityContext" "resources" }}
{{- with get $c $field }}
{{- $_ := set $spec $field . }}
{{- end }}
{{- end }}
{{- $ports := list }}
{{- $probePort := "" }}
{{- range $pname, $port := $c.ports }}
{{- $item := dict "name" $pname "containerPort" $port.containerPort }}
{{- with $port.protocol }}
{{- $_ := set $item "protocol" . }}
{{- end }}
{{- if and (not $probePort) (eq ($port.protocol | default "TCP") "TCP") }}
{{- $probePort = $pname }}
{{- end }}
{{- $ports = append $ports $item }}
{{- end }}
{{- with $ports }}
{{- $_ := set $spec "ports" . }}
{{- end }}
{{- $env := list }}
{{- range $ename, $value := $c.env }}
{{- if kindIs "map" $value }}
{{- $env = append $env (merge (dict "name" $ename) $value) }}
{{- else if not (kindIs "invalid" $value) }}
{{- $env = append $env (dict "name" $ename "value" (toString $value)) }}
{{- end }}
{{- end }}
{{- with $env }}
{{- $_ := set $spec "env" . }}
{{- end }}
{{- if or (not .init) (eq (toString $c.restartPolicy) "Always") }}
{{- range $probe, $field := dict "liveness" "livenessProbe" "readiness" "readinessProbe" "startup" "startupProbe" }}
{{- $p := get ($c.probes | default dict) $probe }}
{{- if include "common.enabled" $p }}
{{- $p = omit $p "enabled" }}
{{- if not (or $p.httpGet $p.tcpSocket $p.exec $p.grpc) }}
{{- if $probePort }}
{{- $_ := set $p "tcpSocket" (dict "port" $probePort) }}
{{- else }}
{{- $p = dict }}
{{- end }}
{{- end }}
{{- with $p }}
{{- $_ := set $spec $field . }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- $mounts := list }}
{{- range $mname, $mount := $c.volumeMounts }}
{{- if include "common.enabled" $mount }}
{{- $mounts = append $mounts (merge (dict "name" $mname) (omit $mount "enabled")) }}
{{- end }}
{{- end }}
{{- with $mounts }}
{{- $_ := set $spec "volumeMounts" . }}
{{- end }}
{{- toYaml $spec }}
{{- end }}
