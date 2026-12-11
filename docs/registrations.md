# Server registration and ID-JAG

`mcpServersByName` configures one MCP server per map key. Each key is the Kubernetes MCPServer resource name. Set `namespace` inside the entry to override the release namespace. The map lets separate Helm values layers configure different servers. It uses the same entry schema as the legacy `mcpServers` list.

When both inputs identify the same namespace and resource name, the complete list entry takes precedence. The named entry starts applying when the list entry is removed. An installation can therefore migrate the shared local registrations and its remote registrations in either order. To register two resources with the same name in different namespaces, keep at least one in the list or choose distinct map keys. Direct agentgateway routing requires unique target names across all namespaces. Routing through muster supports namespace-distinct registrations.

```yaml
mcpServersByName:
  local-prometheus:
    cluster: local
    group: prometheus
    url: https://prometheus.example.test/mcp
    auth:
      mode: oauth
      authorizationGrant: id-jag
```

`auth.authorizationGrant: id-jag` selects muster's Identity Assertion JWT Authorization Grant support. The chart renders `spec.auth.tokenExchange.idJAG: {}`. Muster discovers the protected resource identifier and a single authorization server on the backend's origin. Deployments with a separate authorization-server origin or multiple authorization servers need an explicit issuer pin, which this chart option does not expose.

This flow requires muster 5.76.0 or a supporting 6.x release (from 6.0.0-rc.58), an HTTPS MCP endpoint, an IdP authorization server configured to issue ID-JAGs for the backend issuer, and a backend that exchanges them for access tokens. Direct agentgateway routing cannot perform this grant. When agentgateway is enabled, use `agentgateway.viaMuster: true`. See [muster's client and backend configuration](https://github.com/giantswarm/muster/blob/v5.76.0/docs/operations/id-jag.md), the [MCP Enterprise-Managed Authorization extension](https://modelcontextprotocol.io/extensions/auth/enterprise-managed-authorization), and [ID-JAG draft-06](https://datatracker.ietf.org/doc/html/draft-ietf-oauth-identity-assertion-authz-grant-06).
