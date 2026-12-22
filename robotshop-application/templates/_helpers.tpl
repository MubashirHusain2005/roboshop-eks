{{/*
Pod/container security contexts.

"nonroot": our own stateless services (node, python, java, go). Their images have no
privileged needs, so they run as an unprivileged UID with every capability dropped.

"root": images that must start as root - the official datastore images (mongo, mysql,
redis, rabbitmq) switch to their own user in their entrypoint, apache (ratings) and
nginx (web) bind/drop privileges themselves. They still get seccomp, no privilege
escalation and no raw sockets. Fully hardening them needs a USER in their Dockerfiles.
*/}}

{{- define "robotshop.podSecurityContext.nonroot" -}}
securityContext:
  runAsNonRoot: true
  runAsUser: 1000
  runAsGroup: 1000
  seccompProfile:
    type: RuntimeDefault
{{- end }}

{{- define "robotshop.podSecurityContext.root" -}}
securityContext:
  seccompProfile:
    type: RuntimeDefault
{{- end }}

{{- define "robotshop.containerSecurityContext.nonroot" -}}
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop: ["ALL"]
{{- end }}

{{- define "robotshop.containerSecurityContext.root" -}}
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop: ["NET_RAW"]
{{- end }}

{{/* Workloads must run on the application node pool */}}
{{- define "robotshop.nodeAffinity" -}}
nodeAffinity:
  requiredDuringSchedulingIgnoredDuringExecution:
    nodeSelectorTerms:
      - matchExpressions:
          - key: {{ .Values.global.nodeAffinityKey }}
            operator: In
            values:
              - {{ .Values.global.nodeAffinityValue }}
{{- end }}
