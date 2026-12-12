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
{{- /* A volume has one source: a volume the entry defines replaces the default one. */}}
{{- if kindIs "map" $w.volumes }}
{{- range $vname, $volume := .values.volumes }}
{{- if and (kindIs "map" $volume) (omit $volume "enabled") }}
{{- $_ := unset $w.volumes $vname }}
{{- end }}
{{- end }}
{{- end }}
{{- $_ = include "common.mergeInto" (dict "dst" $w "src" .values) }}
{{- $_ = unset $w "enabled" }}
{{- $strategy := $w.strategy | default dict }}
{{- if eq (toString $strategy.type) "Recreate" }}
{{- $_ = unset $strategy "rollingUpdate" }}
{{- end }}
{{- $volumes := dict }}
{{- range $vname, $volume := $w.volumes }}
{{- if include "common.enabled" $volume }}
{{- $volume = omit $volume "enabled" }}
{{- /* existingClaim: a claim created elsewhere, e.g. by the storage app, mounted by name. */}}
{{- if hasKey $volume "existingClaim" }}
{{- if not (kindIs "string" $volume.existingClaim) }}
{{- fail (printf "%s.volumes.%s.existingClaim is the name of a PersistentVolumeClaim" $where $vname) }}
{{- end }}
{{- if not $volume.existingClaim }}
{{- fail (printf "%s.volumes.%s.existingClaim is empty: name the claim, or remove the volume with null" $where $vname) }}
{{- end }}
{{- with omit $volume "existingClaim" }}
{{- fail (printf "%s.volumes.%s sets existingClaim and %s; a volume has one source" $where $vname (keys . | sortAlpha | join ", ")) }}
{{- end }}
{{- $volume = dict "persistentVolumeClaim" (dict "claimName" $volume.existingClaim) }}
{{- end }}
{{- $_ := set $volumes $vname $volume }}
{{- end }}
{{- end }}
{{- $_ = set $w "volumes" $volumes }}
{{- $portNames := dict }}
{{- $containerNames := dict }}
{{- range $field := list "containers" "initContainers" }}
{{- $containers := dict }}
{{- $_ := include "common.mergeEntries" (dict "entries" (get $w $field) "defaults" $defaults.container "out" $containers) }}
{{- range $cname, $c := $containers }}
{{- if hasKey $containerNames $cname }}
{{- fail (printf "%s: container name %s is used in both containers and initContainers; names are unique in a pod" $where $cname) }}
{{- end }}
{{- $_ := set $containerNames $cname $field }}
{{- /* A mount is keyed by its own name; volume (default: the key) picks the volume,
so one volume can be mounted at several paths, e.g. one subPath each. */}}
{{- $mounts := dict }}
{{- $mountPaths := dict }}
{{- range $mname, $mount := $c.volumeMounts }}
{{- if include "common.enabled" $mount }}
{{- $mwhere := printf "%s.%s.%s.volumeMounts.%s" $where $field $cname $mname }}
{{- $vname := $mount.volume | default $mname }}
{{- if not (kindIs "string" $vname) }}
{{- fail (printf "%s.volume is the name of a volume of the workload" $mwhere) }}
{{- end }}
{{- if not (hasKey $volumes $vname) }}
{{- fail (printf "%s mounts no volume of the workload: add volumes.%s, or remove the mount with null" $mwhere $vname) }}
{{- end }}
{{- if not $mount.mountPath }}
{{- fail (printf "%s.mountPath is required" $mwhere) }}
{{- end }}
{{- if hasKey $mountPaths (toString $mount.mountPath) }}
{{- fail (printf "%s: mountPath %s is also used by volumeMounts.%s; mount paths are unique in a container" $mwhere $mount.mountPath (get $mountPaths (toString $mount.mountPath))) }}
{{- end }}
{{- $_ := set $mountPaths (toString $mount.mountPath) $mname }}
{{- $_ := set $mounts $mname (merge (dict "name" $vname) (omit $mount "enabled" "volume" "name")) }}
{{- end }}
{{- end }}
{{- $_ := set $c "volumeMounts" $mounts }}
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
{{- /* service: null deletes the workload's Service, like any other entry. */}}
{{- $service := dict "enabled" false }}
{{- if kindIs "map" $w.service }}
{{- $service = dict }}
{{- $_ = include "common.mergeInto" (dict "dst" $service "src" $defaults.service) }}
{{- $_ = include "common.mergeInto" (dict "dst" $service "src" $w.service) }}
{{- end }}
{{- $_ = set $w "service" $service }}
{{- $extraServices := dict }}
{{- $_ = include "common.mergeEntries" (dict "entries" $w.extraServices "defaults" $defaults.service "out" $extraServices) }}
{{- $_ = set $w "extraServices" $extraServices }}
{{- end }}

{{/*
A Kubernetes quantity (500m, 1.5, 256Mi, 1G) as a plain number, to compare
two of them. The multipliers are the API's suffixes, not configuration.
*/}}
{{- define "common.quantity" -}}
{{- $q := toString . }}
{{- $number := regexFind "^[0-9]+(\\.[0-9]+)?" $q }}
{{- $multipliers := dict "" 1.0 "m" 0.001 "k" 1e3 "M" 1e6 "G" 1e9 "T" 1e12 "P" 1e15 "E" 1e18 "Ki" 1024.0 "Mi" 1048576.0 "Gi" 1073741824.0 "Ti" 1099511627776.0 "Pi" 1125899906842624.0 "Ei" 1152921504606846976.0 }}
{{- $suffix := trimPrefix $number $q }}
{{- if or (not $number) (not (hasKey $multipliers $suffix)) }}
{{- fail (printf "%s is not a quantity this chart understands (e.g. 500m, 2, 256Mi, 1G)" $q) }}
{{- end }}
{{- mulf (float64 $number) (get $multipliers $suffix) }}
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
{{- $requests := (($c.resources | default dict).requests) | default dict }}
{{- $limits := (($c.resources | default dict).limits) | default dict }}
{{- range $resource, $request := $requests }}
{{- $limit := get $limits $resource }}
{{- if and (include "common.isSet" $request) (include "common.isSet" $limit) }}
{{- if gt (float64 (include "common.quantity" $request)) (float64 (include "common.quantity" $limit)) }}
{{- fail (printf "%s.resources.requests.%s (%v) is above limits.%s (%v): raise the limit, or remove it with null" $.where $resource $request $resource $limit) }}
{{- end }}
{{- end }}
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
{{- $handlers := list }}
{{- range $handler := list "exec" "grpc" "httpGet" "tcpSocket" }}
{{- if get $p $handler }}
{{- $handlers = append $handlers $handler }}
{{- end }}
{{- end }}
{{- if gt (len $handlers) 1 }}
{{- fail (printf "%s.probes.%s has handlers %s; a probe has one, remove the others with null" $.where $probe (join ", " $handlers)) }}
{{- end }}
{{- if not $handlers }}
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
{{- /* Resolved by common.workload: enabled, keyed by mount, name set to the volume. */}}
{{- range $mname, $mount := $c.volumeMounts }}
{{- $mounts = append $mounts $mount }}
{{- end }}
{{- with $mounts }}
{{- $_ := set $spec "volumeMounts" . }}
{{- end }}
{{- toYaml $spec }}
{{- end }}
