# common

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square)

Traefik IngressRoutes, VictoriaMetrics scrapes and alert rules for one app, deployed as an extra source of the app's own Argo CD Application

**Homepage:** <https://github.com/Gilk260/helm-common>

A standalone chart, never a dependency of another chart: each app's ApplicationSet adds it as one
more source of the app's own Application, so its version is only ever pinned in infra-gitops.

## Usage

Consumed from git by tag (no Helm repository). Argo CD source:

```yaml
- repoURL: https://github.com/Gilk260/helm-common
  targetRevision: v0.1.0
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
```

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

## Maintainers

| Name | Email | Url |
| ---- | ------ | --- |
| Gilk | <Gilk260@gmail.com> |  |

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| alertRules | object | `{}` | VictoriaMetrics `VMRule`s, keyed by resource name, with groups keyed by group name and alerts keyed by alert name. See [Alert rules](#alert-rules). |
| global.baseDomain | string | `""` | Base domain of derived hosts. Required when an IngressRoute derives its host. |
| global.cluster | string | `""` | Cluster name. Required when an IngressRoute derives its host (`<name>.<cluster>.<baseDomain>`). Argo CD sets it from the ApplicationSet. |
| global.ingressClassName | string | `"traefik-internal"` | IngressClass of every IngressRoute without its own. Exposing a route on another Traefik instance (`traefik-external`) is always an explicit line. |
| ingressRoutes | object | `{}` | Traefik IngressRoutes (`traefik.io/v1alpha1`), keyed by resource name. See [IngressRoutes](#ingressroutes) for the fields of an entry. |
| podScrapes | object | `{}` | VictoriaMetrics `VMPodScrape`s, keyed by resource name. Same fields as `serviceScrapes`; `endpoints` become `podMetricsEndpoints`. |
| serviceScrapes | object | `{}` | VictoriaMetrics `VMServiceScrape`s, keyed by resource name. Each one also gets a `<Name>TargetDown` alert unless `alertWhenDown: false`. See [Scrapes](#scrapes) for the fields of an entry. |

## License

Apache License 2.0. See [LICENSE](LICENSE).
