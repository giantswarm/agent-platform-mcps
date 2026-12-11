[![CircleCI](https://dl.circleci.com/status-badge/img/gh/giantswarm/agent-platform-mcps/tree/main.svg?style=svg)](https://dl.circleci.com/status-badge/redirect/gh/giantswarm/agent-platform-mcps/tree/main)
[![OpenSSF Scorecard](https://api.securityscorecards.dev/projects/github.com/giantswarm/agent-platform-mcps/badge)](https://securityscorecards.dev/viewer/?uri=github.com/giantswarm/agent-platform-mcps)

[Guide about how to manage an app on Giant Swarm](https://handbook.giantswarm.io/docs/dev-and-releng/app-developer-processes/adding_app_to_appcatalog/)

# agent-platform-mcps chart

Giant Swarm offers an agent-platform-mcps App which can be installed in workload clusters.
Here, we define the agent-platform-mcps chart with its templates and default configuration.

**What is this app?**

It renders the **configuration** of MCP server connections from a single list in
`values.yaml` into the custom resources consumed by either
[muster](https://github.com/giantswarm/muster) (`muster.giantswarm.io/v1alpha1`
`MCPServer`) or [agentgateway](https://agentgateway.dev) (`agentgateway.dev/v1alpha1`
`AgentgatewayBackend` + `AgentgatewayPolicy`) — or both at once.

This chart deploys configuration only. The data-plane wiring — the agentgateway
`Gateway`, the `HTTPRoute` that exposes it, and inbound caller (JWT) validation —
is owned by whoever deploys the agentgateway, not by this chart.

**Why did we add it?**

The MCP server connections used to be ~50 near-identical hand-written YAML files
maintained via kustomize across management clusters. This chart makes the server
list the single source of truth, and lets us migrate the fleet from muster to
agentgateway by flipping a toggle instead of rewriting every file.

**Who can use it?**

Giant Swarm internal teams running the Agent Platform on a management cluster.
Deployed once per management cluster (its server list + namespace come from that
cluster's App CR values).

## Installing

There are several ways to install this app onto a workload cluster.

- [Using GitOps to instantiate the App](https://docs.giantswarm.io/tutorials/continuous-deployment/apps/add-appcr/)
- By creating an [App resource](https://docs.giantswarm.io/reference/platform-api/crd/apps.application.giantswarm.io) using the platform API as explained in [Getting started with App Platform](https://docs.giantswarm.io/tutorials/fleet-management/app-platform/).

## Configuring

### Render toggles

| Value                  | Default | Effect                                                                 |
|------------------------|---------|------------------------------------------------------------------------|
| `muster.enabled`       | `true`  | Render `MCPServer` CRs.                                                 |
| `agentgateway.enabled` | `false` | Render `AgentgatewayBackend` + per-target exchange `AgentgatewayPolicy`. |
| `agentgateway.viaMuster` | `false` | Front muster: render a single backend target → muster's aggregator (`agentgateway.musterUrl`) instead of per-server targets. Requires `muster.enabled: true`. |

Both `muster.enabled` and `agentgateway.enabled` may be `true` during the muster → agentgateway
migration.

### Input contract

The input is **abstract** — it does not mirror any one CRD. There are two pieces:

**`identityProviders`** — a map, defined once and referenced by servers. Multiple MCP servers that
share a cluster's Dex point at the same entry instead of repeating the token-exchange config.

**`mcpServersByName`** holds MCP servers keyed by their Kubernetes resource name. See [server registration and ID-JAG](docs/registrations.md) for merge precedence and authorization-server discovery.

**`mcpServers`** is the legacy list. Required per entry: `cluster`, `group`, `url`. Optional: `name`
(defaults to `<cluster>-mcp-<group>`), `namespace` (defaults to the release namespace), `transport`
(default `streamable-http`), `autoStart` (default `true`), `timeout`, `toolPrefix`, and `auth`. The
entry schema is closed (`values.schema.json`): a key the chart does not read fails the values check
instead of being dropped silently.

`auth.authorizationGrant` selects how muster obtains credentials for a server. Muster sends no backend credentials when the entry omits `auth`.

| Chart value | Token request |
|---|---|
| `authorization_code` | Muster redeems an authorization code at the backend authorization server with `grant_type=authorization_code`. [RFC 6749 §4.1.3](https://www.rfc-editor.org/rfc/rfc6749#section-4.1.3) |
| `token-exchange` | Muster exchanges the caller's token at the Dex named by `auth.provider` with `grant_type=urn:ietf:params:oauth:grant-type:token-exchange`. [RFC 8693 §2.1](https://www.rfc-editor.org/rfc/rfc8693#section-2.1) |
| `id-jag` | Muster requests an ID-JAG from its own Dex by token exchange, then redeems it for a backend access token with `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer`. [ID-JAG draft-06](https://datatracker.ietf.org/doc/html/draft-ietf-oauth-identity-assertion-authz-grant-06) |

Ordinary token exchange requires an explicit provider. Muster 5.76 needs that provider’s Dex token endpoint and, for a person’s exchange, its connector. ID-JAG uses muster’s own Dex endpoints and credentials.

The 0.16 compatibility release accepts the existing selectors. `auth.mode: oauth` selects the authorization code grant and `auth.mode: exchange` selects token exchange. Chart 0.15 installations using `mode: oauth` together with `authorizationGrant: id-jag` can drop `mode` once they install the grant-based chart. Other entries that set both keys fail validation. Legacy `mode: none` also sends no credentials. Existing `mode: forward` registrations keep forwarding the verified caller token until their backends migrate.

**`auth.authorizationServer`** (authorization code grant only) describes an authorization server that publishes
no RFC 9728 / RFC 8414 metadata, registers no clients dynamically, or issues tokens that belong to the
person rather than to one login session — GitHub is the prompting case. It is passed through to the
MCPServer's `spec.auth.authorizationServer` (muster ≥ 5.8.0):

| key | meaning |
|---|---|
| `issuer` (required) | Identity under which muster stores this client's grants. Muster uses it for authorization-server metadata discovery unless both endpoints are pinned. |
| `expectedIssuer` | Issuer identifier muster expects in the authorization response's `iss` parameter. Defaults to `issuer`. Set it when two clients need separate stored grants at the same authorization server. [RFC 9207](https://www.rfc-editor.org/rfc/rfc9207) |
| `authorizationEndpoint`, `tokenEndpoint` | pinned endpoints for an issuer without a discovery document; **both or neither** (the CRD's rule, enforced at render time) |
| `scopes` | OAuth scope string, space-separated |
| `clientCredentialsSecretRef` | `{name, namespace, clientIdKey, clientSecretKey}` of a Secret holding a client registered out of band (a GitHub App); `namespace` defaults to the MCPServer's namespace, the keys to `client-id` / `client-secret` |
| `grantScope` | Controls reuse of the stored grant. `session` (default) binds it to the login session. `subject` lets the same person reuse it across sessions. |

Any other key under `auth.authorizationServer`, a missing `issuer`, a lone endpoint or an unknown
`grantScope` fails the render with the entry's name. An older muster CRD would prune the new fields
silently, so upgrade muster first.

```yaml
muster:
  enabled: true
agentgateway:
  enabled: false

identityProviders:
  cluster-b:
    tokenEndpoint: https://dex.cluster-b.example.com/token
    connectorId: giantswarm-gazelle-oidc
    scopes: openid profile email groups
    credentialsSecret:
      name: cluster-b-token-exchange-credentials
      clientIdKey: client-id
      clientSecretKey: client-secret

mcpServers:
  # same-cluster: forward the caller's verified token
  - cluster: cluster-a
    group: kubernetes
    url: https://mcp-kubernetes.cluster-a.example.com/mcp
    auth: { mode: forward }

  # cross-cluster: token exchange, sharing the "cluster-b" provider
  - cluster: cluster-b
    group: prometheus
    url: https://mcp-prometheus.cluster-b.example.com/mcp
    auth: { authorizationGrant: token-exchange, provider: cluster-b }

  # local one-off, anonymous
  - cluster: cluster-a
    group: runbooks
    url: http://mcp-runbooks.mcp-runbooks.svc.cluster.local:8080/mcp
    timeout: 30
    toolPrefix: runbooks

  # hosted server behind an authorization server muster can neither discover
  # nor register with (GitHub): pinned endpoints, a pre-registered client, a
  # grant that belongs to the person. `name` keeps the server addressable as
  # "github" for consumers such as the Dev Portal's plans.muster.server.
  - cluster: cluster-a
    group: github
    name: github
    url: https://api.githubcopilot.com/mcp/
    timeout: 120
    toolPrefix: github
    auth:
      authorizationGrant: authorization_code
      authorizationServer:
        issuer: https://github.com/login/oauth
        authorizationEndpoint: https://github.com/login/oauth/authorize
        tokenEndpoint: https://github.com/login/oauth/access_token
        scopes: "repo read:org project"
        clientCredentialsSecretRef:
          name: github-oauth-client      # keys client-id / client-secret
        grantScope: subject
```

### muster output (`muster.enabled: true`)

Each `mcpServers` entry becomes one `muster.giantswarm.io/v1alpha1` `MCPServer` in the release
namespace, with the abstract input translated to the muster CRD:

- `metadata.name` ← `name` (or `<cluster>-mcp-<group>`); labels include
  `muster.giantswarm.io/management-cluster: <cluster>` and `muster.giantswarm.io/type: mcp-<group>`.
- `spec.type` ← `transport`; plus `spec.url`, `spec.timeout`, `spec.toolPrefix`, `spec.autoStart`.
- All three grants render `spec.auth.type: oauth` and `forwardToken: false`. An authorization code registration can pin `spec.auth.authorizationServer`. Token exchange expands the provider into `spec.auth.tokenExchange`. ID-JAG sets `spec.auth.tokenExchange.idJAG: {}`. Anonymous access renders `type: none`. Legacy forwarding renders `forwardToken: true`. Forwarding and ordinary token exchange inherit `defaults.audiences`.
- `spec.family` is emitted when the entry's `group` is listed under `muster.families` (e.g.
  `kubernetes`, `prometheus`); singleton groups (`pro`, `runbooks`) get none.

muster is itself the MCP client: it makes the outbound connection to each server and handles
HTTPS / OAuth / RFC 8693 token exchange directly. The rendered output is a semantically identical
drop-in for the hand-written `MCPServer` files this chart replaces (verified by diff).

### agentgateway output (`agentgateway.enabled: true`)

The same list renders agentgateway **configuration** (all on OSS agentgateway — no Enterprise
required). The chart owns only per-server config; the `Gateway`, the `HTTPRoute`, and inbound
caller (JWT) validation belong to whoever deploys the agentgateway. **The chart emits no resource
that references a `Gateway`** — everything it produces is either owned outright
(`AgentgatewayBackend`) or attaches to that Backend.

**`AgentgatewayBackend`** — one multiplexed backend; every entry becomes an MCP target:

- `static.host` / `port` / `path` are parsed from `url`; `protocol: StreamableHTTP`.
- `https://` upstreams (e.g. a remote cluster's public MCP route) get `static.policies.tls: {}` so
  agentgateway originates TLS to the backend (system CAs, SNI from host). In-cluster `http://`
  upstreams stay plaintext. Without this, agentgateway would speak plaintext to port 443 and fail.
- `auth.mode: forward` → `static.policies.auth.passthrough: {}` — forwards the verified inbound
  token upstream. Only valid where the upstream trusts that token (i.e. the same cluster).

Each `token-exchange` target gets an **`AgentgatewayPolicy`**:

- Attaches to the `AgentgatewayBackend` via `targetRefs[].sectionName: <target>` (the only way to
  scope a policy to a single MCP target).
- `backend.extAuth` delegates to the muster token-exchange broker
  (`agentgateway.tokenExchange.broker.*`), passing the target's `cluster` and the referenced
  `identityProviders` entry's `tokenEndpoint` / `connectorId` / `scopes` / secret name via
  `grpc.contextExtensions`.
- The broker runs the RFC 8693 exchange (the same logic muster runs today) against **that remote
  cluster's** Dex and injects the exchanged token on the outbound hop. This per-target scoping is
  what makes remote MCPs work: each remote cluster trusts only its own Dex, so a single
  gateway-wide policy could not serve a multiplexed set of remote clusters.
- The broker is a separate muster component — a prerequisite for the agentgateway exchange path.

`auth.audiences` affects only the muster `MCPServer`; on the agentgateway side, inbound
audience/JWT validation is the deployer's responsibility.

> All agentgateway CR shapes above are validated server-side against the live `agentgateway.dev`
> CRDs on a management cluster (a management cluster).

### Fronting muster (`agentgateway.viaMuster: true`)

By default agentgateway connects to each MCP server directly (one target per `mcpServers` entry,
above). Setting `agentgateway.viaMuster: true` instead points agentgateway at **muster's
aggregator MCP endpoint as a single backend target**, so traffic flows
`client → agentgateway → muster → servers`:

```yaml
muster:
  enabled: true          # muster must be running to be fronted
agentgateway:
  enabled: true
  viaMuster: true
  musterUrl: http://muster.agent-platform.svc.cluster.local:8090/mcp
```

- The `AgentgatewayBackend` gets exactly one target (`muster`), parsed from `musterUrl`. An
  `https://` endpoint gets `static.policies.tls: {}`; the verified inbound token is forwarded to
  muster via `static.policies.auth.passthrough`.
- muster keeps doing all of the per-server work — connection, OAuth, RFC 8693 token exchange,
  family aggregation — driven by the same `mcpServers` list (its `MCPServer` CRs are unchanged).
- **No** per-target `AgentgatewayPolicy` and **no** `tokenExchange` broker are rendered in this
  mode: there are no per-server targets to attach them to, and muster owns exchange downstream.
- The win is observability: agentgateway becomes the single MCP choke point, so every tool call is
  visible to the gateway's metrics / traces / access logs. Wiring up that telemetry export
  (OTEL/metrics endpoints) is the agentgateway deployer's responsibility — out of this chart's
  scope, like the `Gateway` / `HTTPRoute` — this chart only provides the topology.

### CRDs

This chart does **not** install CRDs, and does **not** create the agentgateway
`Gateway` or `HTTPRoute`. The `MCPServer` CRD is owned by the muster operator; the
`agentgateway.dev` CRDs and the Gateway/HTTPRoute resources are owned by the
agentgateway / kgateway install. Those must already be present on the cluster.

See our [full reference on how to configure apps](https://docs.giantswarm.io/tutorials/fleet-management/app-platform/app-configuration/) for more details.

## Compatibility

This app has been tested to work with the following workload cluster release versions:

- _add release version_

## Limitations

Some apps have restrictions on how they can be deployed.
Not following these limitations will most likely result in a broken deployment.

- The `MCPServer`, `agentgateway.dev`, and Gateway API CRDs must already be installed
  on the cluster — this chart only renders the custom resources, not their definitions.
- `auth.authorizationServer` with pinned endpoints, a client secret or `grantScope` needs the
  muster chart ≥ 5.8.0; an older `MCPServer` CRD prunes those fields silently.
- Enabling the agentgateway path for token-exchange servers requires the muster
  token-exchange broker to be deployed.

## Credit

- https://github.com/giantswarm/agent-platform-mcps
