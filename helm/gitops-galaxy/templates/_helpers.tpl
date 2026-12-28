{{/*
Chart name (overridable).
*/}}
{{- define "gitops-galaxy.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Fully qualified release name. With release "galaxy-dev" this renders
"galaxy-dev-gitops-galaxy", which keeps resource names unique per environment.
*/}}
{{- define "gitops-galaxy.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "gitops-galaxy.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels applied to every object.
*/}}
{{- define "gitops-galaxy.labels" -}}
helm.sh/chart: {{ include "gitops-galaxy.chart" . }}
{{ include "gitops-galaxy.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels - immutable, so keep them minimal. Each workload adds its own
"app: frontend|backend" discriminator on top of these.
*/}}
{{- define "gitops-galaxy.selectorLabels" -}}
app.kubernetes.io/name: {{ include "gitops-galaxy.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Service names, referenced by the nginx proxy config and the Ingress.
*/}}
{{- define "gitops-galaxy.backendServiceName" -}}
{{- printf "%s-backend" (include "gitops-galaxy.fullname" .) }}
{{- end }}

{{- define "gitops-galaxy.frontendServiceName" -}}
{{- printf "%s-frontend" (include "gitops-galaxy.fullname" .) }}
{{- end }}
