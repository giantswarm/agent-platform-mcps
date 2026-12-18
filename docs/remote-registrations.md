# Remote MCPServer values

Each `mcpServers` entry describes one remote endpoint. Registration fields such as `approval`, `timeout`, `suspended`, `progress`, `requestMeta`, `auth.requiredAudiences`, `auth.grantScope` and `auth.authorizationServer` follow the same helm-mcp-lib schema as `muster.mcpServer` in server charts. The keyed map, cluster, group, transport and identity-provider selectors belong to the fleet chart. The chart derives each registration's family, routing labels, token exchange and forwarding policy from those selectors. Existing `auth.mode`, `auth.audiences` and list entries remain accepted.

The fleet chart's auth modes cover anonymous access, interactive OAuth, Dex forwarding, Dex token exchange and ID-JAG. Use a separately managed MCPServer for custom header values and Secret-backed headers, App grants, separate identity forwarding, organization-principal credentials or SigV4. Those settings require a destination and credential policy owned by the operator of that connection. The fleet values schema rejects them.

## Updating the Helm library

The copied schema comes from the exact chart package pinned in `Chart.lock`. Refresh it with the dependency bump so schema generation can use local references. The render job compares it byte for byte with the dependency.

```bash
helm dependency build helm/agent-platform-mcps
tar -xOzf helm/agent-platform-mcps/charts/helm-mcp-lib-*.tgz \
  helm-mcp-lib/schemas/musterMCPServer.schema.json \
  > helm/agent-platform-mcps/schemas/library/musterMCPServer.schema.json
devctl gen precommit --language=generic --repo-name=agent-platform-mcps \
  --flavors=helmchart --k8s-schema-version=v1.33.1
```
