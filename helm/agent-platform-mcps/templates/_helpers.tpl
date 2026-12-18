{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label. A branch build's
version (ABS: <semver>-dev.<branch>.<date>.<time>.<sha>) can put a "." or "-"
at the 63rd character; a label value may not end on either, so trim both.
*/}}
{{- define "chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimAll "-." -}}
{{- end -}}

{{/*
Common labels
*/}}
{{- define "labels.common" -}}
app: {{ include "name" . | quote }}
{{ include "labels.selector" . }}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
application.giantswarm.io/team: {{ index .Chart.Annotations "io.giantswarm.application.team" | quote }}
helm.sh/chart: {{ include "chart" . | quote }}
{{- end -}}

{{/*
Selector labels
*/}}
{{- define "labels.selector" -}}
app.kubernetes.io/name: {{ include "name" . | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end -}}

{{/*
Resolve an mcpServers entry name. Pass the entry as the context.
Defaults to "<cluster>-mcp-<group>" when .name is not set.
*/}}
{{- define "mcp.serverName" -}}
{{- if .name -}}
{{- .name -}}
{{- else -}}
{{- printf "%s-mcp-%s" .cluster .group -}}
{{- end -}}
{{- end -}}

{{/* Return the selected grant, legacy forwarding, or no authentication. */}}
{{- define "mcp.serverAuthorization" -}}
{{- $auth := .auth | default dict -}}
{{- $name := include "mcp.serverName" . -}}
{{- if hasKey $auth "authorizationGrant" -}}
{{- $grant := $auth.authorizationGrant -}}
{{- if not (has $grant (list "authorization_code" "token-exchange" "id-jag")) -}}
{{- fail (printf "mcpServers entry %q: unknown auth.authorizationGrant %q" $name $grant) -}}
{{- end -}}
{{- if and (hasKey $auth "mode") (not (and (eq $auth.mode "oauth") (eq $grant "id-jag"))) -}}
{{- fail (printf "mcpServers entry %q: auth.mode conflicts with auth.authorizationGrant" $name) -}}
{{- end -}}
{{- if eq $grant "id-jag" -}}
{{- if or (hasKey $auth "authorizationServer") (hasKey $auth "audiences") (hasKey $auth "requiredAudiences") (hasKey $auth "provider") -}}
{{- fail (printf "%s: id-jag conflicts with authorizationServer, audiences and provider" $name) -}}
{{- end -}}
{{- if not (and (eq (urlParse .url).scheme "https") (urlParse .url).host) -}}
{{- fail (printf "%s: id-jag requires an HTTPS URL" $name) -}}
{{- end -}}
{{- else if and (eq $grant "authorization_code") (hasKey $auth "provider") -}}
{{- fail (printf "mcpServers entry %q: auth.provider requires the token-exchange grant" $name) -}}
{{- else if and (eq $grant "token-exchange") (hasKey $auth "authorizationServer") -}}
{{- fail (printf "mcpServers entry %q: auth.authorizationServer requires the authorization_code grant" $name) -}}
{{- end -}}
{{- $grant -}}
{{- else -}}
{{- $mode := $auth.mode | default "none" -}}
{{- $aliases := dict "none" "none" "forward" "forward" "exchange" "token-exchange" "oauth" "authorization_code" -}}
{{- if not (hasKey $aliases $mode) -}}
{{- fail (printf "mcpServers entry %q: unknown auth.mode %q" $name $mode) -}}
{{- end -}}
{{- get $aliases $mode -}}
{{- end -}}
{{- end -}}

{{/*
Resolve the identity provider referenced by a server's auth.provider, failing
with a clear message if it is missing. Pass a dict {root, server}.
*/}}
{{- define "mcp.provider" -}}
{{- $ref := .server.auth.provider -}}
{{- if not $ref -}}
{{- fail (printf "mcpServers entry %q requires auth.provider for the token-exchange grant" (include "mcp.serverName" .server)) -}}
{{- end -}}
{{- $p := index .root.Values.identityProviders $ref -}}
{{- if not $p -}}
{{- fail (printf "auth.provider %q (used by %q) is not defined under identityProviders" $ref (include "mcp.serverName" .server)) -}}
{{- end -}}
{{- toYaml $p -}}
{{- end -}}

{{/*
Render spec.auth.authorizationServer for an authorization code grant whose
authorization server muster can neither discover nor register with (muster
>= 5.8.0, giantswarm/muster#1144). Mirrors the MCPServer CRD's admission rules
so a bad entry fails at render time, naming the entry, instead of at apply
time. Pass a dict {name, namespace, as}: the rendered server name, the
namespace the MCPServer lands in (the default for the secret reference) and
the entry's auth.authorizationServer block.
*/}}
{{- define "mcp.authorizationServer" -}}
{{- $as := .as -}}
{{- $known := list "issuer" "expectedIssuer" "authorizationEndpoint" "tokenEndpoint" "scopes" "clientCredentialsSecretRef" "grantScope" -}}
{{- range $k, $_ := $as -}}
{{- if not (has $k $known) -}}
{{- fail (printf "mcpServers entry %q: unknown auth.authorizationServer key %q (want one of %s)" $.name $k (join ", " $known)) -}}
{{- end -}}
{{- end -}}
{{- if not $as.issuer -}}
{{- fail (printf "mcpServers entry %q: auth.authorizationServer.issuer is required" .name) -}}
{{- end -}}
{{- if ne (empty $as.authorizationEndpoint) (empty $as.tokenEndpoint) -}}
{{- fail (printf "mcpServers entry %q: auth.authorizationServer.authorizationEndpoint and tokenEndpoint must be set together" .name) -}}
{{- end -}}
{{- if and $as.grantScope (not (has $as.grantScope (list "session" "subject"))) -}}
{{- fail (printf "mcpServers entry %q: auth.authorizationServer.grantScope must be session or subject, got %q" .name $as.grantScope) -}}
{{- end -}}
{{- if and $as.clientCredentialsSecretRef (not $as.clientCredentialsSecretRef.name) -}}
{{- fail (printf "mcpServers entry %q: auth.authorizationServer.clientCredentialsSecretRef.name is required" .name) -}}
{{- end -}}
authorizationServer:
  issuer: {{ $as.issuer }}
  {{- with $as.expectedIssuer }}
  expectedIssuer: {{ . }}
  {{- end }}
  {{- with $as.authorizationEndpoint }}
  authorizationEndpoint: {{ . }}
  {{- end }}
  {{- with $as.tokenEndpoint }}
  tokenEndpoint: {{ . }}
  {{- end }}
  {{- with $as.scopes }}
  scopes: {{ . | quote }}
  {{- end }}
  {{- with $as.clientCredentialsSecretRef }}
  clientCredentialsSecretRef:
    name: {{ .name }}
    namespace: {{ .namespace | default $.namespace }}
    {{- with .clientIdKey }}
    clientIdKey: {{ . }}
    {{- end }}
    {{- with .clientSecretKey }}
    clientSecretKey: {{ . }}
    {{- end }}
  {{- end }}
  {{- with $as.grantScope }}
  grantScope: {{ . }}
  {{- end }}
{{- end -}}

{{/*
URL parsing helpers for agentgateway static targets. Pass the url string as the
context. Examples assume "https://mcp-kubernetes.cluster.example.io/mcp".
*/}}
{{- define "mcp.host" -}}
{{- $noscheme := . | trimPrefix "https://" | trimPrefix "http://" -}}
{{- $noscheme | splitList "/" | first | splitList ":" | first -}}
{{- end -}}

{{- define "mcp.port" -}}
{{- $noscheme := . | trimPrefix "https://" | trimPrefix "http://" -}}
{{- $hostport := $noscheme | splitList "/" | first -}}
{{- $parts := $hostport | splitList ":" -}}
{{- if gt (len $parts) 1 -}}
{{- $parts | last -}}
{{- else if hasPrefix "https://" . -}}
443
{{- else -}}
80
{{- end -}}
{{- end -}}

{{- define "mcp.path" -}}
{{- $noscheme := . | trimPrefix "https://" | trimPrefix "http://" -}}
{{- $rest := $noscheme | splitList "/" | rest -}}
{{- if $rest -}}
/{{ $rest | join "/" }}
{{- else -}}
/
{{- end -}}
{{- end -}}

{{/*
A Dev Portal text of an mcpServers entry (key: displayName or description): the
entry's when it sets the key, else its family's, else "". A blank value (only
whitespace) fails the render, named after where it was set.
*/}}
{{- define "mcp.familyText" -}}
{{- $set := hasKey .entry .key -}}
{{- $v := ternary (get .entry .key) (get .fam .key | default "") $set -}}
{{- if and $v (not (trim $v)) -}}
{{- $source := ternary (printf "mcpServers entry %q: %s" .name .key) (printf "muster.families.%s.%s" .entry.group .key) $set -}}
{{- fail (printf "%s: blank %s %q (want %s, or \"\" for none)" $source .what $v .want) -}}
{{- end -}}
{{- $v -}}
{{- end -}}

{{- define "mcp.namedServers" -}}
{{- $servers := list -}}
{{- range $name, $entry := .entries -}}
{{- if and (hasKey $entry "name") (ne $entry.name $name) -}}
{{- fail (printf "%s.%s.name must match its key" $.field $name) -}}
{{- end -}}
{{- $servers = append $servers (merge (dict "name" $name) $entry) -}}
{{- end -}}
{{- toYaml $servers -}}
{{- end -}}

{{- define "mcp.servers" -}}
{{- $servers := .Values.mcpServers | default list -}}
{{- if kindIs "map" $servers -}}
{{- $servers = include "mcp.namedServers" (dict "field" "mcpServers" "entries" $servers) | fromYamlArray -}}
{{- end -}}
{{- $registrationKeys := dict -}}
{{- range $servers -}}
{{- $_ := set $registrationKeys (printf "%s/%s" (.namespace | default $.Release.Namespace) (include "mcp.serverName" .)) true -}}
{{- end -}}
{{- range include "mcp.namedServers" (dict "field" "mcpServersByName" "entries" .Values.mcpServersByName) | fromYamlArray -}}
{{- if not (hasKey $registrationKeys (printf "%s/%s" (.namespace | default $.Release.Namespace) .name)) -}}
{{- $servers = append $servers . -}}
{{- end -}}
{{- end -}}
{{- toYaml $servers -}}
{{- end -}}
