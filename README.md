# common

![Version: 0.3.0](https://img.shields.io/badge/Version-0.3.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square)

Workloads built from container images, Traefik IngressRoutes, VictoriaMetrics scrapes and alert rules for one app, deployed as an extra source of the app's own Argo CD Application

**Homepage:** <https://github.com/Gilk260/helm-common>

A standalone chart, never a dependency of another chart: each app's ApplicationSet adds it as one
more source of the app's own Application, so its version is only ever pinned in infra-gitops.

## Usage

Consumed from git by tag (no Helm repository). Argo CD source:

```yaml
- repoURL: https://github.com/Gilk260/helm-common
  targetRevision: v0.3.0
  path: .
  helm:
    values: |
      global:
        cluster: {{ .cluster }}
        baseDomain: example.com
    valueFiles:
      - $values/apps/<app>/helm-common/values-common.yaml
      - $values/apps/<app>/helm-common/values-{{ .cluster }}.yaml
    ignoreMissingValueFiles: true
```

Alert annotations with `{{ $labels.x }}` belong in the value files, never in the inline
`helm.values`: the ApplicationSet renders inline values as a Go template.

Every kind is a dict keyed by resource name. Resource names are the keys, never prefixed with the
release name, so a resource moved here from another chart keeps its name and is adopted in place.
A per-cluster file changes one entry, disables it with `enabled: false`, or deletes it with `null`.
Unknown keys fail the render (`values.schema.json`).

### IngressRoutes

```yaml
ingressRoutes:
  longhorn:                       # IngressRoute name
    enabled: true
    namespace: ""                 # default: release namespace
    host: ""                      # default: <name>.<global.cluster>.<global.baseDomain>
    ingressClassName: ""          # default: global.ingressClassName (traefik-internal)
    entryPoints: [websecure]
    service:
      name: longhorn-frontend     # default: <name>
      port: 80                    # number or port name
    middlewares:                  # applied in key order
      security-headers:
        namespace: traefik        # optional
    tls: {}                       # default TLSStore
    labels: {}                    # added to the chart labels, which win on a collision
    annotations:                  # e.g. gethomepage.dev/* for homepage auto-discovery
      gethomepage.dev/enabled: "true"
```

`annotations` and `labels` are string maps; a `null` annotation is dropped, so a per-cluster file
can remove one.

`tpl` runs on `host` and `service.name` only, e.g. `name: "{{ .Release.Name }}-grafana"`.

### Scrapes

```yaml
serviceScrapes:                   # VMServiceScrape; podScrapes: VMPodScrape, same fields
  kyverno:
    enabled: true
    namespaces: [kyverno]         # default: release namespace
    selector:                     # required, non-empty
      matchLabels:
        app.kubernetes.io/part-of: kyverno
    endpoints:                    # keyed by port name, fields passed through
      metrics-port:
        interval: 30s
    alertWhenDown: true
```

Each scrape gets a VMRule `<name>-target-down` holding `<Name>TargetDown` (critical, `for: 5m`),
which fires when a target is down or when none exists (scaled to zero):

- VMPodScrape: `up{job="<release namespace>/<name>"}`, the job vmagent sets for a pod scrape.
- VMServiceScrape: `up{namespace=..., endpoint=...}` from `namespaces` and the port names, since
  the job is the Service name. Another scrape of the same port name in the same namespace is
  covered by the same alert.

### Alert rules

```yaml
alertRules:
  kyverno:                        # VMRule name (suffix -target-down is reserved)
    enabled: true
    groups:
      kyverno-policies:           # group name
        interval: 1m              # optional
        rules:
          KyvernoPolicyViolations:  # alert name
            enabled: true
            expr: sum(kyverno_policy_results_total{rule_result="fail"}) > 0
            for: 15m              # optional
            labels:
              severity: warning   # required: critical | warning | info
            annotations:
              summary: "{{ $labels.policy }} fails"
```

Rules are copied verbatim, never through `tpl`.

### Workloads

An app that only ships container images, one or several, is a workload: a Deployment, its
ServiceAccount, its Service, extra Services and a PodDisruptionBudget, all named after the key.

```yaml
workloads:
  ntfy:                           # name of every resource of the workload
    replicas: 2
    containers:                   # keyed by container name, rendered in name order
      ntfy:
        image:
          repository: binwiederhier/ntfy
          tag: v2.11.0            # a string; a tag or a digest is required, latest is rejected
        args: [serve]
        ports:                    # keyed by port name (15 characters at most)
          http:
            containerPort: 8080   # required
            servicePort: 80       # default: containerPort
          metrics:
            containerPort: 9090
            expose: false         # not on the workload's Service
        env:
          NTFY_BASE_URL: https://ntfy.example.com
          NTFY_AUTH_FILE:
            valueFrom:
              secretKeyRef: {name: ntfy, key: auth-file}
        probes:                   # startup, liveness, readiness: default tcpSocket on the first TCP port
          readiness:
            httpGet: {path: /v1/health, port: http}
        resources:
          limits:
            cpu: null             # null deletes a default
      exporter:                   # a second image in the same pod
        image:
          repository: prom/statsd-exporter
          tag: v0.28.0
        ports:
          statsd: {containerPort: 9125, protocol: UDP}
    extraServices:                # one more Service per set of ports
      ntfy-metrics:
        ports: [metrics]
    podDisruptionBudget:
      minAvailable: 1             # replaces the default maxUnavailable: 1
```

Each workload is deep-merged onto `defaults.workload`, each container and init container onto
`defaults.container`, each port onto `defaults.port`, each Service onto `defaults.service`. Maps merge
key by key, lists and scalars replace, `false` and `0` override a default and `null` deletes one.
Setting `defaults` in a per-cluster file changes every workload of the app. Where Kubernetes allows
one variant only, the entry's choice replaces the default: a volume defined in the workload replaces
the default volume of that name, and `strategy.type: Recreate` drops `rollingUpdate`. What the API
would reject fails the render instead: a probe with two handlers, a request above its limit, a mount
of a deleted volume or without `mountPath`, two mounts on one path, a container or port name used
twice, two ports on the same Service port.
Quote numbers in `env`. The Services carry the ports of the containers and of native sidecars
(`initContainers` with `restartPolicy: Always`), never those of run-once init containers.

Built in by default:

- **Security**: non-root, `RuntimeDefault` seccomp, no privilege escalation, read-only root filesystem
  with a writable `emptyDir` on `/tmp`, every capability dropped, no API token, no service links.
- **Resources**: CPU and memory requests and limits on every container.
- **Probes**: startup, liveness and readiness on the first TCP port, unless a handler is given.
- **Availability**: rolling updates that never go below the desired count, soft anti-affinity and a
  topology spread over nodes, a PodDisruptionBudget that lets drains evict unhealthy pods.

The selector labels are `app.kubernetes.io/name: <workload>` and `app.kubernetes.io/instance: <release>`;
a Deployment selector is immutable, so renaming a workload replaces it.

### Volumes

A workload mounts a claim created elsewhere, e.g. by the storage app, by its name. Mounts are keyed
by their own name: `volume` picks the volume (default: the key), so one volume can be mounted at
several paths, one `subPath` each, in any container of the pod:

```yaml
workloads:
  jellyfin:
    volumes:
      media:
        existingClaim: media      # = persistentVolumeClaim: {claimName: media}
      cache:
        emptyDir: {}              # any other source is passed through
    containers:
      jellyfin:
        volumeMounts:
          movies:
            volume: media         # default: the key, movies
            mountPath: /movies
            subPath: movies
          tv:
            volume: media
            mountPath: /tv
            subPath: tv
          cache:
            mountPath: /cache
```

A claim is namespaced: the pod mounts the claim of that name in its own namespace, which the storage
app creates there (see below).

### Namespace quotas

```yaml
resourceQuotas:
  compute:                        # ResourceQuota name, deep-merged onto defaults.resourceQuota
    hard:
      pods: "10"
limitRanges:
  containers:                     # LimitRange name, deep-merged onto defaults.limitRange
    limits:                       # keyed by type: Container, Pod, PersistentVolumeClaim
      Container:
        max: {memory: 4Gi}
```

### Namespaces and volume claims

A volume shared by several apps is declared once, by the app that owns the storage, in the
namespace of the apps that mount it:

```yaml
namespaces:
  media:                          # Namespace name, deep-merged onto defaults.namespace
    labels:
      pod-security.kubernetes.io/enforce: baseline
persistentVolumeClaims:
  media:                          # PVC name, deep-merged onto defaults.persistentVolumeClaim
    namespace: media              # default: release namespace
    storageClassName: longhorn    # default: the cluster's default class
    accessModes: [ReadWriteMany]  # default: [ReadWriteOnce]
    size: 500Gi                   # required
    volumeMode: Filesystem        # optional
    volumeName: ""                # optional: bind a static PersistentVolume
```

Both carry `argocd.argoproj.io/sync-options: Delete=false,Prune=false` by default: deleting the app
or removing the entry never deletes the data, nor a namespace with everything in it. Remove it with
`annotations: {argocd.argoproj.io/sync-options: null}`.

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| Gilk | <Gilk260@gmail.com> |  |

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| alertRules | object | `{}` | VictoriaMetrics `VMRule`s, keyed by resource name, with groups keyed by group name and alerts keyed by alert name. See [Alert rules](#alert-rules). |
| defaults.container.args | list | `[]` | Arguments. |
| defaults.container.command | list | `[]` | Entrypoint override. |
| defaults.container.env | object | `{}` | Environment variables keyed by name: a string or boolean becomes `value`, a map is passed through (`valueFrom`). Quote numbers. Rendered in name order. |
| defaults.container.envFrom | list | `[]` | envFrom, passed through. |
| defaults.container.image.digest | string | `""` | Image digest (`sha256:...`), appended after the tag. |
| defaults.container.image.pullPolicy | string | `"IfNotPresent"` | imagePullPolicy. |
| defaults.container.image.repository | string | `""` | Image repository. Required. |
| defaults.container.image.tag | string | `""` | Image tag. A tag or a digest is required; `latest` is rejected. |
| defaults.container.lifecycle | object | `{}` | lifecycle hooks, passed through. |
| defaults.container.ports | object | `{}` | Ports keyed by port name (15 characters at most), each deep-merged onto `defaults.port`. `containerPort` is required. |
| defaults.container.probes | object | `{"liveness":{"failureThreshold":3,"periodSeconds":10,"timeoutSeconds":1},"readiness":{"failureThreshold":3,"periodSeconds":10,"timeoutSeconds":1},"startup":{"failureThreshold":30,"periodSeconds":5}}` | Probes. Without a handler (`httpGet`, `tcpSocket`, `exec`, `grpc`), a probe checks the container's first TCP port in name order, and is left out when the container has none. `enabled: false` or `null` removes one. A probe has one handler: a second one fails the render. |
| defaults.container.resources | object | `{"limits":{"cpu":"500m","memory":"256Mi"},"requests":{"cpu":"50m","memory":"64Mi"}}` | Requests and limits. The memory limit bounds a leak, the CPU limit a runaway (`limits.cpu: null` removes it, to avoid CPU throttling). A request above its limit fails the render: raise both together. |
| defaults.container.securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"privileged":false,"readOnlyRootFilesystem":true,"runAsNonRoot":true}` | Container securityContext: non-root, no privilege escalation, read-only root filesystem, every capability dropped. |
| defaults.container.volumeMounts | object | `{"tmp":{"mountPath":"/tmp"}}` | Volume mounts keyed by mount name, fields passed through. `volume` picks the volume (default: the key), so a volume can be mounted at several paths, one `subPath` each. `mountPath` is required. |
| defaults.limitRange.limits | object | `{"Container":{"default":{"cpu":"500m","memory":"256Mi"},"defaultRequest":{"cpu":"50m","memory":"64Mi"}}}` | Limits keyed by type (`Container`, `Pod`, `PersistentVolumeClaim`), fields passed through. The defaults apply to containers without resources, which a ResourceQuota on requests and limits would reject. |
| defaults.namespace.annotations | object | `{"argocd.argoproj.io/sync-options":"Delete=false,Prune=false"}` | Annotations. Argo CD never deletes nor prunes a namespace, which would delete everything in it. |
| defaults.namespace.labels | object | `{}` | Labels, on top of the common labels, e.g. Pod Security admission. |
| defaults.persistentVolumeClaim.accessModes | list | `["ReadWriteOnce"]` | Access modes. |
| defaults.persistentVolumeClaim.annotations | object | `{"argocd.argoproj.io/sync-options":"Delete=false,Prune=false"}` | Annotations. Argo CD never deletes nor prunes a claim: removing it from the values or deleting the app leaves the data in place. |
| defaults.persistentVolumeClaim.labels | object | `{}` | Labels, on top of the common labels. |
| defaults.persistentVolumeClaim.namespace | string | `""` | Namespace of the claim. Empty: the release namespace. |
| defaults.persistentVolumeClaim.size | string | `""` | Requested size, e.g. `50Gi`. Required. |
| defaults.persistentVolumeClaim.storageClassName | string | `""` | StorageClass. Empty: the cluster's default class. |
| defaults.persistentVolumeClaim.volumeMode | string | `""` | `Filesystem` or `Block`. Empty: the API default (`Filesystem`). |
| defaults.persistentVolumeClaim.volumeName | string | `""` | PersistentVolume to bind to (a static volume). Empty: provisioned. |
| defaults.port.expose | bool | `true` | Expose the port on the workload's Service, as `servicePort` (default: `containerPort`) targeting the port name. |
| defaults.port.protocol | string | `"TCP"` | Protocol of the port. |
| defaults.resourceQuota.hard | object | `{"limits.cpu":"8","limits.memory":"16Gi","pods":"30","requests.cpu":"4","requests.memory":"8Gi"}` | Hard limits of the namespace. |
| defaults.service.annotations | object | `{}` | Annotations of the Service. |
| defaults.service.type | string | `"ClusterIP"` | Service type. |
| defaults.workload.affinity | object | `{}` | Pod affinity, passed through. A `podAntiAffinity` here replaces the one built from `podAntiAffinity` below. |
| defaults.workload.annotations | object | `{}` | Annotations of the Deployment. |
| defaults.workload.containers | object | `{}` | Containers keyed by name, each deep-merged onto `defaults.container`. |
| defaults.workload.enableServiceLinks | bool | `false` | Service environment variables (`<SVC>_SERVICE_HOST`) in the pods. |
| defaults.workload.extraServices | object | `{}` | More Services keyed by name, each with a set of `ports` (port names) and deep-merged onto `defaults.service`. |
| defaults.workload.imagePullSecrets | list | `[]` | Names of the Secrets used to pull the images. |
| defaults.workload.initContainers | object | `{}` | Init containers keyed by name, each deep-merged onto `defaults.container`. Probes apply only to native sidecars (`restartPolicy: Always`). Run in key order. |
| defaults.workload.nodeSelector | object | `{}` | nodeSelector of the pods. |
| defaults.workload.podAnnotations | object | `{}` | Annotations of the pods. |
| defaults.workload.podAntiAffinity.topologyKey | string | `"kubernetes.io/hostname"` | Node label the replicas are spread over. |
| defaults.workload.podAntiAffinity.type | string | `"soft"` | Spread the replicas over `topologyKey`: `soft` (preferred), `hard` (required) or `none`. |
| defaults.workload.podAntiAffinity.weight | int | `100` | Weight of the `soft` rule. |
| defaults.workload.podDisruptionBudget.enabled | bool | `true` | Create a PodDisruptionBudget named after the workload. |
| defaults.workload.podDisruptionBudget.maxUnavailable | int | `1` | Pods a voluntary disruption (node drain) may take down at once. Setting `minAvailable` replaces it. |
| defaults.workload.podDisruptionBudget.unhealthyPodEvictionPolicy | string | `"AlwaysAllow"` | Evict pods that are not ready even when the budget is exhausted, so a crash-looping pod never blocks a node drain. |
| defaults.workload.podLabels | object | `{}` | Extra labels of the pods, on top of the selector labels. |
| defaults.workload.podSecurityContext | object | `{"runAsNonRoot":true,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod securityContext: non-root, default seccomp profile. |
| defaults.workload.priorityClassName | string | `""` | PriorityClass of the pods. |
| defaults.workload.replicas | int | `1` | Pod count. `null` leaves it to an autoscaler. |
| defaults.workload.revisionHistoryLimit | int | `3` | Old ReplicaSets kept to roll back to. |
| defaults.workload.service.enabled | bool | `true` | Create a Service named after the workload, with every port of its containers whose `expose` is true. None is created without such a port. |
| defaults.workload.serviceAccount.annotations | object | `{}` | Annotations of the ServiceAccount. |
| defaults.workload.serviceAccount.automountToken | bool | `false` | Mount an API token in the pods. Only apps that call the API need one. |
| defaults.workload.serviceAccount.create | bool | `true` | Create a ServiceAccount named `name`, or the workload name. |
| defaults.workload.serviceAccount.name | string | `""` | ServiceAccount name. With `create: false`, an existing one; empty uses the namespace's `default`. |
| defaults.workload.strategy | object | `{"rollingUpdate":{"maxSurge":1,"maxUnavailable":0},"type":"RollingUpdate"}` | Rollout: never below the desired count, one extra pod at a time. `type: Recreate` drops `rollingUpdate`. |
| defaults.workload.terminationGracePeriodSeconds | int | `30` | Seconds between SIGTERM and SIGKILL. |
| defaults.workload.tolerations | list | `[]` | Tolerations of the pods. |
| defaults.workload.topologySpreadConstraints | object | `{"nodes":{"matchLabelKeys":["pod-template-hash"],"maxSkew":1,"topologyKey":"kubernetes.io/hostname","whenUnsatisfiable":"ScheduleAnyway"}}` | topologySpreadConstraints keyed by any name. Without a `labelSelector`, each one selects the workload's pods; `matchLabelKeys` counts only the pods of the current rollout. |
| defaults.workload.volumes | object | `{"tmp":{"emptyDir":{}}}` | Pod volumes keyed by name, fields passed through. `tmp` backs the writable `/tmp` of a read-only root filesystem. A volume the workload defines replaces the default of the same name (a volume has one source). Deleting one fails the render while a container still mounts it. `existingClaim: <name>` mounts a claim created elsewhere, by name. |
| global.baseDomain | string | `""` | Base domain of derived hosts. Required when an IngressRoute derives its host. |
| global.cluster | string | `""` | Cluster name. Required when an IngressRoute derives its host (`<name>.<cluster>.<baseDomain>`). Argo CD sets it from the ApplicationSet. |
| global.ingressClassName | string | `"traefik-internal"` | IngressClass of every IngressRoute without its own. Exposing a route on another Traefik instance (`traefik-external`) is always an explicit line. |
| ingressRoutes | object | `{}` | Traefik IngressRoutes (`traefik.io/v1alpha1`), keyed by resource name. See [IngressRoutes](#ingressroutes) for the fields of an entry. |
| limitRanges | object | `{}` | `LimitRange`s of the release namespace, keyed by name. Each entry is deep-merged onto `defaults.limitRange`. |
| namespaces | object | `{}` | `Namespace`s keyed by name, deep-merged onto `defaults.namespace`. |
| persistentVolumeClaims | object | `{}` | `PersistentVolumeClaim`s keyed by resource name, deep-merged onto `defaults.persistentVolumeClaim`. An entry may live in another namespace than the release, e.g. a volume the storage app declares for the apps. |
| podScrapes | object | `{}` | VictoriaMetrics `VMPodScrape`s, keyed by resource name. Same fields as `serviceScrapes`; `endpoints` become `podMetricsEndpoints`. |
| resourceQuotas | object | `{}` | `ResourceQuota`s of the release namespace, keyed by name. Each entry is deep-merged onto `defaults.resourceQuota`. |
| serviceScrapes | object | `{}` | VictoriaMetrics `VMServiceScrape`s, keyed by resource name. Each one also gets a `<Name>TargetDown` alert unless `alertWhenDown: false`. See [Scrapes](#scrapes) for the fields of an entry. |
| workloads | object | `{}` | Workloads, keyed by name: a Deployment, its ServiceAccount, its Service, extra Services and a PodDisruptionBudget, all named after the key. Each entry is deep-merged onto `defaults.workload`, so an app only sets what differs. See [Workloads](#workloads) for the fields of an entry. |

## License

Apache License 2.0. See [LICENSE](LICENSE).
