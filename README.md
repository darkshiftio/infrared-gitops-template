# infrared-gitops-template

The template the Infrared operator renders into a customer's **gitops repo**
when it bootstraps a **management cluster**. The result is a kubefirst-style
repo: a **registry** (`registry/clusters/<cluster>/`) holding the root
**app-of-apps**, one Argo CD **Application** per component ordered by
**sync wave**, and the vendored components those Applications point at.

The operator pins a template version (a git tag of this repo) per
installation. Everything below the heading "The rendering contract" is what
the operator relies on; change it only together with the operator.

## The rendering contract

1. The operator renders **every file under `template/`** into the gitops repo,
   preserving relative paths.
2. A file whose name ends in **`.tmpl`** is a Go `text/template` with
   delimiters **`[[` and `]]`**, so Helm's and Argo CD's `{{ }}` pass through
   untouched. It is executed with `missingkey=error`, text/template's builtins
   (`if`, `eq`, `printf`, …) and exactly these helpers, needle first:
   `contains`, `hasPrefix`, `hasSuffix` (e.g.
   `[[ if contains ".dkr.ecr." .BuildRegistry ]]`), `trimPrefix`,
   `trimSuffix`, `replace old new s`, `lower`, `upper`, `quote`,
   `default def v`. Nothing else (no sprig). The `.tmpl` suffix is stripped
   from the output path.
3. Every other file is **copied byte for byte**.
4. Any path **segment exactly equal to `__cluster__`** becomes the cluster
   name (the `.tmpl` suffix is stripped from the path first).
5. A template may render to a file that holds no objects (only comments);
   the file is still written. Argo CD reads it as empty.
   (`aws-load-balancer-controller.yaml` does this on k3s.)

### Data

Every `.tmpl` is executed against this value (JSON names equal Go names):

| Field | Example | Meaning |
|---|---|---|
| `.ClusterName` | `infrared-mgmt` | the management cluster's name; also the `__cluster__` segment |
| `.ClusterFlavor` | `k3s` \| `eks` | selects flavor-specific components |
| `.Region` | `us-east-1` | cloud region (may be empty for k3s outside a cloud) |
| `.OrgName` | `acme` | the Infrared Organization |
| `.GitopsRepoURL` | `https://github.com/acme/gitops.git` | clone URL Argo CD uses for this repo |
| `.GitopsRepoOwner` | `acme` | |
| `.GitopsRepoName` | `gitops` | |
| `.DefaultBranch` | `main` | `targetRevision` of every git-sourced Application |
| `.TemplateVersion` | `v0.1.0` | the tag of this repo that was rendered |
| `.InfraredVersion` | `v0.1.0` | the Infrared appVersion |
| `.InfraredChartRepo` | `us-central1-docker.pkg.dev/darkshift-preprod/infrared/charts` | OCI chart repo, **no `oci://`** (the operator's `INFRARED_CHART_REPO`, chart value `gitops.chartRepository`); the operator registers it with Argo CD (see "What the operator does after rendering") |
| `.InfraredChartVersion` | `0.1.0` | the `infrared` chart version to pin |
| `.InfraredNamespace` | `infrared` | where the release lives |
| `.ImagePullSecret` | `` or `infrared-pull` | name of a pull Secret in `.InfraredNamespace`, empty for none; with `.RegistryToken`, the Secret the token is written to |
| `.BuildRegistry` (JSON `buildRegistry`) | `` or `123456789012.dkr.ecr.us-east-1.amazonaws.com/acme` | registry prefix kpack pushes product images to (the operator's `INFRARED_BUILD_REGISTRY`, chart value `builds.registry`); empty turns builds off |
| `.Edge` | `` \| `traefik` \| `gateway` | the Installation's `spec.edge`. `` and `traefik` both mean Traefik, as before; `gateway` turns on the edge (see "The edge"). Test it with `eq .Edge "gateway"`, never `if .Edge` |
| `.PlatformDomain` | `` or `preprod.example.com` | the Installation's `spec.previews.domain`; in gateway mode zones answer at `<zone>.<PlatformDomain>` |
| `.InfraredHost` | `` or `infrared.preprod.example.com` | the host of the Installation's `spec.previews.signInURL`, lowercase, no port; in gateway mode Infrared's own name |
| `.CustomHostnames` | `false` or `true` | the Installation's `spec.previews.customHostnames`, in gateway mode only: addresses under an org's own domains are Cloudflare for SaaS custom hostnames, whose origin certificates come from Let's Encrypt over HTTP-01 (Issuer `letsencrypt-http`, cert-manager's Gateway API support) |
| `.ACMEEmail` | `` or `alerts@example.com` | the Installation's `spec.previews.acmeEmail`, Let's Encrypt's contact for those certificates; empty registers without one |
| `.DomainTokenKey` | absent or ``, `cloudflare-domain-api-token` | the Installation's `spec.previews.domainTokenKey`, in gateway mode with a `.PlatformDomain` only: the key of the Secret `infrared-platform-tokens` that holds a Cloudflare token for `.PlatformDomain`'s zone, which is not `.InfraredHost`'s (a hosted plane's tenants' domain, infrared-docs-internal ADR 0063). The edge then serves `*.<PlatformDomain>` with a certificate, an issuer and an external-dns of their own on that token (see "The platform domain on a token of its own"); empty, one token serves every name, as before |
| `.TunnelID` | absent or ``, `6ff42ae2-765d-4adf-8112-31c55c1551ef` | the Installation's `spec.tunnel.id`, in gateway mode only: the UUID, lower case, of the Cloudflare Tunnel the edge is reached through (infrared-docs-internal ADR 0064). The edge then binds no node's ports, runs cloudflared beside Envoy, gives the Gateway a certificate from a certificate authority inside the cluster, and leaves external-dns, external-dns-domain and Cloudflare's origin issuer out, so `.DomainTokenKey` is not read (see "Behind a Cloudflare Tunnel"); empty, the edge is on the nodes' own ports, as before |
| `.TunnelCredentialsKey` | absent or ``, `cloudflare-tunnel-credentials` | the Installation's `spec.tunnel.credentialsKey`, with `.TunnelID`: the key of the Secret `infrared-platform-tokens` that holds the tunnel's credentials file, which cloudflared runs it with; empty is `cloudflare-tunnel-credentials` |
| `.TunnelMode` | absent or ``, `beside` | the Installation's `spec.tunnel.mode` `beside`, with `.TunnelID` (infrared-docs-internal ADR 0090): cloudflared runs beside an edge that renders as it does without a tunnel (the nodes' own ports, Cloudflare's Origin CA, external-dns), so each of the edge's names moves onto the tunnel when its record points there (see "Beside the nodes' own ports"); empty, mode `only` or none, is the tunnel alone, as before, and the operator leaves it out of its data |
| `.TunnelPublish` | absent or `false`, `true` | the Installation's `spec.tunnel.publish`, with `.TunnelMode` `beside`: the Gateway `edge` carries external-dns's target annotation under both prefixes, `<TunnelID>.cfargotunnel.com`, so external-dns publishes the edge's names as proxied CNAMEs to the tunnel instead of at the nodes' addresses; `false`, as before |
| `.TunnelHostnames` | absent or `[]`, `["hooks.example.com", "support.example.com"]` | the Installation's `spec.tunnel.hostnames`, with `.TunnelID`, alone or beside (ADR 0090, workspace TODO 745): the other names a record sends to the tunnel, each served on the edge by a listener of its own this template does not render (a name a gitops repo outside it serves, and a zone's own address or a custom hostname once it moves onto the tunnel), sorted, each once, lower case and never `.InfraredHost`. cloudflared gives each a route of its own to Envoy by that name, and answers 404 for a name listed nowhere (see "Beside the nodes' own ports"); empty, the operator leaves it out of its data |
| `.OrgLabels` | absent or `[]`, `["acme", "k7m2xq4d"]` | the Organizations' labels under `.PlatformDomain`, on a gateway edge where the Installation's `spec.previews.orgLabels` is on (ADR 0097): zone `z` of the org labelled `acme` answers at `<z>.acme.<PlatformDomain>`. The zones' listener and cloudflared's route, both `*.<PlatformDomain>`, take a name at any depth, but a wildcard certificate covers one label and cloudflared checks Envoy's certificate against each request's own name, so the certificate that names `*.<PlatformDomain>` (`edge`, or `edge-domain` with `.DomainTokenKey`) names `*.<label>.<PlatformDomain>` for each label too, and nothing else changes; sorted, each once, a lower-case DNS label of 3 to 32 characters; empty, the operator leaves it out of its data |
| `.ZoneEdges` | absent or `[]`, `[{"Cluster": "google-zone-saas-v1", "TunnelID": "0a1b2c3d-1111-4222-8333-444455556666"}]` | the workload clusters that serve their zones' addresses through an edge of their own (ADR 0104 D2, ADR 0068 D11), on a gateway edge with `.PlatformDomain` and `.InfraredHost` and without `.PrivateEdge`: for each, `registry/clusters/__cluster__/components/zone-edges.yaml` gives the cluster, by its name in Argo CD and in the AppProject `zone-edges`, Envoy Gateway (wave 11) and `components/zone-edge` (wave 13): a Gateway `envoy-gateway-system/edge` whose one listener, `https`, takes `*.<PlatformDomain>` over plain HTTP from namespaces labelled `infrared.darkshift.io/zone` (TLS ends at Cloudflare), cloudflared on the cluster's own tunnel `TunnelID` (credentials in the Secret `envoy-gateway-system/cloudflared-credentials`, key `credentials.json`, which the operator copies there), a ClientTrafficPolicy `edge` that drops a visitor's own `X-Infrared-Checked` (see "The headers only Infrared sets"), and `edge-auth`, an nginx that turns Envoy's sign-in check into a `GET https://<InfraredHost>/api/v1/auth/preview` with `X-Forwarded-Host` and `X-Forwarded-Uri`. Every rollout there adds no pod, so it fits on system nodes with no room for one more (workspace TODO 1123): the Envoy Gateway controller (gateway-helm's `deployment.envoyGateway.strategy`), Envoy (the EnvoyProxy's `envoyDeployment.strategy`, two replicas, and `envoyPDB.minAvailable: 1`, so one serves through a rollout or a drain) and cloudflared each roll with `maxSurge: 0`, `maxUnavailable: 1`. Envoy's two replicas never share a node, nor do cloudflared's, and all four (the controller, Envoy, cloudflared, `edge-auth`) are `system-cluster-critical`, so an upgrade of the control plane, whose own pods need room on every node, does not take theirs first: `components/zone-edge-critical`, which the controller's Application applies before it, is the ResourceQuota without which GKE refuses that class outside its own namespaces. Each also gets kube-state-metrics `8.6.0` (v2.21.0, by digest) and `components/zone-metrics` (wave 12, `zone-metrics-<cluster>`, namespace `infrared-metrics`): the ServiceAccount `infrared-metrics-reader`, whose token Secret of the same name the operator copies to the management cluster, allowed only `get` on `services/proxy` `kube-state-metrics:http`, so the management cluster's vmagent scrapes the zones' series through the cluster's API server (workspace TODO 972). Sorted by cluster, each once, a DNS label of at most 24 characters other than `.ClusterName`, each `TunnelID` a lower-case UUID other than `.TunnelID`; empty, the operator leaves it out of its data and every file it touches renders comments only |
| `.SignInPrivate` | absent or `false`, `true` | the Installation's `spec.previews.signInPrivate`, in gateway mode with an `.InfraredHost` and a `.PlatformDomain` only (ADR 0090): Infrared's own name is kept off the edge, which renders no listener `infrared-http` or `infrared-https`, no route `infrared` and no parent `infrared-http` on `https-redirect` (so external-dns publishes nothing for it), no cloudflared route and no certificate name for it, and no edge's proof; the install's own private ingress serves the name. `.InfraredHost` stays set: Grafana's sign-in, the README and the `infrared` Application still name it (see "Infrared's name kept off the edge"); `false`, as before |
| `.EdgeProofSecret` | absent or ``, `infrared-edge-proof` | the operator's `INFRARED_EDGE_PROOF_SECRET`, the Infrared chart's `api.clientAddressProof.enabled`, in gateway mode with an `.InfraredHost` only: the Secret in `.InfraredNamespace` whose key `credential` the edge stamps on every request for Infrared's API, as `X-Infrared-Edge-Proof`, so the API believes the client-address header (`CF-Connecting-IP`) only on a request that came through the edge (workspace TODO 473, F4; infrared-docs-internal ADR 0066 D2). The `infrared` route then has a first rule for the API's paths through the HTTPRouteFilter `infrared-edge-proof`, and the ClientTrafficPolicy `edge` strips a client's copy of it too (see "The edge's proof"); the operator makes the Secret before it renders them. Empty, no stamp, as before |
| `.VisitorLimit` | absent or none, `{"Header": "CF-Connecting-IP", "Infrared": 600, "Zones": 1200, "Spare": "192[.]0[.]2[.][0-9]+"}` | the operator's `INFRARED_EDGE_VISITOR_LIMIT`, the Infrared chart's `edge.visitorLimit`, in gateway mode without `.PrivateEdge` only: how often one visitor may ask. `Header` names the request header that holds a visitor's address; `Infrared` and `Zones` are the requests a minute one visitor may make to Infrared's own name and to one route of any other, in each Envoy; `Count` counts and refuses nobody; `Spare` is a regular expression for the whole of the header's value, the addresses that are never counted (see "How often one visitor may ask"). The operator hands it only with a `Header`, and leaves it out of its data otherwise: no limit, as before |
| `.PrivateEdge` | absent or `false`, `true` | the Installation's `spec.privateEdge`, in gateway mode only (infrared-docs-internal ADR 0100 D2): the edge serves its names inside the cluster alone, with no Cloudflare Tunnel and no public name. It renders as behind a tunnel without cloudflared: Envoy binds no node's ports behind the ClusterIP Service `edge`, the Gateway's certificate comes from the certificate authority inside the cluster, and external-dns, external-dns-domain and Cloudflare's origin issuer are left out, so no Cloudflare token is read, not even `.DomainTokenKey`'s; the `infrared` Application carries `installation.privateEdge: true` (see "The private edge"). The operator hands it only on a gateway edge, with no tunnel and no custom hostnames; were either there all the same, the private edge wins and every file renders as without them. `false`, as before |
| `.ImageRegistry` | `` or `ghcr.io/darkshiftio` | the registry of Infrared's own images (`INFRARED_IMAGE_REGISTRY`); empty keeps the chart's |
| `.Images` | `{"api": {"Tag": "v0.1.0", "Digest": "sha256:…"}, …}` | each component's pin (`INFRARED_IMAGES`), keyed `operator`, `api`, `ui`, `mcp`, `runner`, `agent`, which the chart hands on only when the install sets `agent.image` (the agent's own image; unset, every container runs the runner's), and `code-index`, which the chart hands on only with `codeIndex.enabled` (see "The code index"); empty keeps the chart's. Read an entry with `index .Images "api"` (a missing key is the zero pin; `.Images.api` would fail the render), and test its `.Tag` or `.Digest`: `with` on an entry always runs |
| `.Cloud` | `` \| `aws` \| `linode` \| `gcp` | the cloud of the nodes, from their providerID (`gcp`: GKE's `gce://`); `` is any other, or none |
| `.SubstrateCapable` | `false` | the operator's preflight: whether the cluster can host Agent Substrate. With `.Stores` and `.Registry` too, the template runs Substrate (see "Agent Substrate"); while it is false, or either of those is unset, the template leaves Substrate out |
| `.Stores` | `false` \| `true` | the operator's `INFRARED_STORES`: `true` renders the platform's own stores, CloudNativePG with one Postgres Cluster and SeaweedFS (see "The stores"), and on k3s keeps VMSingle's metrics on an `emptyDir` (see "Metrics with the stores") |
| `.StoresSingleNode` | `false` \| `true` | the operator's `INFRARED_STORES_SINGLE_NODE` (chart value `stores.singleNode`): with `.Stores`, SeaweedFS runs on the cluster's one node, one server of each kind, every file written once (see "The stores"). `false` spreads it over three nodes as before; without `.Stores` it changes nothing |
| `.ObjectStore` | absent, or `{"Provider": "gcs", "Registry": "acme-registry", "Media": "acme-media"}` | the operator's `INFRARED_OBJECT_STORE_PROVIDER`, `INFRARED_OBJECT_STORE_BUCKET_REGISTRY` and `INFRARED_OBJECT_STORE_BUCKET_MEDIA` (chart values `stores.objectStore.*`): with `.Stores`, which it needs, where the stores' objects are. Empty, the default, renders the files as before, SeaweedFS in the cluster; `gcs` keeps them in two buckets on Google Cloud Storage (see "The objects outside the cluster"). Both buckets are required with a provider. `s3` is reserved and refused |
| `.TenantStores` | `false` \| `true` | the operator's `INFRARED_TENANT_STORES` (chart value `operator.tenantStores`, infrared-docs-internal ADR 0120): `true` renders the tenants' store, a Postgres apart from the platform's own for the databases Products' zones ask for, on this cluster with `.Stores` and on each of `.ZoneEdges`' clusters (see "The tenants' store"). `false`, the default, renders the files as before, and the operator leaves the key out |
| `.Valkey` | absent or `false`, `true` | the operator's `INFRARED_CACHE_VALKEY` (chart value `cache.valkey.enabled`, infrared-docs-internal ADR 0122): `true` renders Valkey, Infrared's API's shared cache, in the namespace `infrared-cache`: one replica with no persistence, bounded by `maxmemory`, behind a password that only the API's namespace gets, and fenced to the API's pods (see "The API's cache"). `false`, the default, renders the files as before, and the operator leaves the key out |
| `.Backup` | `{"Bucket": "acme-backups", "Provider": "", "Endpoint": "https://us-east-1.linodeobjects.com", "Region": "us-east-1", "Prefix": "", "Credentials": {"Secret": "", "AccessKeyIDKey": "", "SecretKeyKey": "", "Kind": ""}}` | the Installation's `spec.backup.destination`, which the operator seeds from its `INFRARED_BACKUP`: a bucket outside the cluster that the stores are copied to and the backups written to. `.Backup.Provider` is empty, `linode` or `s3` for an S3-compatible bucket with a key, as before the field existed, or `gcs` for Google Cloud Storage, which the cluster's own identities write and read (below). An empty `.Backup.Bucket` turns backups off, and with `.Stores` false there is nothing to copy. `.Backup.Endpoint` is empty for AWS S3; `.Backup.Region` may be empty. `.Backup.Prefix` is the path everything is kept under in the bucket, `<prefix>` below; empty is `.ClusterName`, as before the field existed. `.Backup.Credentials` is where the bucket's key is: the Secret in `.InfraredNamespace` and its two keys, and the credential's kind; each empty field is today's, `infrared-platform-tokens`, `backup-access-key-id`, `backup-secret-access-key` and `accessKey`, and the operator may send those explicitly, which renders the same files. Day one reads no other Secret or kind (`hack/render` refuses them). With `gcs`, `Kind` is `serviceAccount`, or empty for the same, and no key is read or copied: `.Backup.Endpoint` is `https://storage.googleapis.com` or empty, and `.PostgresArchive.Enabled` is refused, since Barman's archive writes through the S3 API with a key |
| `.Disabled` | `[]` or `["infisical"]` | the operator's `INFRARED_DISABLED_COMPONENTS`: components, by Application name, that the template leaves out (see "Disabled components"), and `substrate-test-actors`, which the Infrared chart sets for its `substrate.testActors` and which changes nothing since Agent Substrate 1.0, which has no test actors (see "Agent Substrate"). No helper tests a list, so a template ranges over it: `[[ range .Disabled ]][[ if eq . "infisical" ]][[ $on = false ]][[ end ]][[ end ]]` |
| `.Forge` | `` \| `gitea` | the forge the org's repos live on: `gitea` when the platform org's GitProvider is the Gitea the Infrared chart runs, `` for GitHub, as before (the operator never passes `github`). Test it with `eq .Forge "gitea"` |
| `.ForgeURL` | `` or `http://gitea-http.infrared.svc.cluster.local:3000` | the forge's root as the cluster reaches it, without a trailing slash: repos are `<ForgeURL>/<owner>/<repo>`. Empty for GitHub |
| `.Registry` | `` or `10.43.0.50:5000` | the operator's `INFRARED_REGISTRY` (chart value `registry.address`): the address of the registry inside the cluster, a private IPv4 address and a port. With `.Stores` the template runs Zot there, its Service's pinned ClusterIP and port, and builds push the builder to it (see "The registry"). Empty: no registry inside the cluster |
| `.Copies` | `{"Recipients": ["age1..."], "Mirror": {"Schedule": "17 * * * *", "Retention": "7d"}}` | the rest of the Installation's `spec.backup` that the template renders (the operator seeds it from its `INFRARED_COPIES`, chart values `backup.*`): the buckets' mirror, its schedule (five cron fields) and how long what a run replaced or deleted is kept (whole days, `spec.backup.retention`), and the age recipients the backups are encrypted to. With the stores, a backup bucket and `.Copies.Recipients`, backups are on: the mirror's run mark names the newest complete backup, and the Postgres roles the backup dumps as reach `.InfraredNamespace` (see "Backups"). Every empty field keeps today's literal |
| `.PostgresArchive` | `{"Enabled": false, "Schedule": "0 0 3 * * *", "Retention": "7d"}` | Barman's WAL archive of the platform's Postgres: `Enabled` is `spec.backup.postgres.archive`, which the `infrared` Application carries, and turns the archive on with the stores and a backup bucket (see "Backups"); `false`, the default, renders no archive, since each backup carries a dump of every consumer database and a restore reads that. `Schedule` is the base backup's (six cron fields, seconds first) and `Retention` the archive's (whole days); each empty one keeps today's literal |
| `.RegistryRetention` | `{"UntaggedAfter": "24h", "KeepTags": ["^v[0-9]"], "KeepNewest": 10, "GCInterval": "1h", "GCDelay": "1h"}` | the operator's `INFRARED_REGISTRY_RETENTION` (chart value `registry.retention`): Zot's garbage collection and retention (see "The registry"). Every zero field keeps today's literal, shown here |
| `.Restore` | `{"Point": "20261006T010500Z", "Artifact": "20261006T010500Z.irbackup", "MirrorRun": "20261006T011700Z"}` | the restore in progress, which the operator reads from the ConfigMap `infrared/infrared-restore` while its phase is `ObjectsRestored` or `Failed`, and zero otherwise: `Point` is the stamp of the backup restored, `Artifact` its object under `<prefix>/backups/`, `MirrorRun` the mirror run the buckets come back from, a run after the point. With the stores and a backup bucket it brings the stores back (see "Restore") |
| `.PostgresServerName` | `` or `postgres-20261003T060000Z` | the server name the platform's Postgres archives under, `<Backup.Bucket>/<prefix>/postgres/<name>/`. The operator chooses one per install, and on a restore a new one: it must name an empty prefix, and it never changes for the life of the install. Empty archives under `postgres`, the Cluster's name, as before the field existed |
| `.SubstrateRegistry` | `` or `us-central1-docker.pkg.dev/darkshift-preprod/infrared/substrate` | the operator's `INFRARED_SUBSTRATE_REGISTRY`: the registry path Agent Substrate's images are pulled from, which must hold each image of `scripts/substrate-images.json` under its own name by the same tag and digest; no scheme, tag or trailing slash. Empty is where upstream publishes them, `ghcr.io/agent-substrate/substrate` (see "Agent Substrate") |
| `.RegistryToken` | `{"GCPServiceAccount": "", "Registry": ""}`, `{"GCPServiceAccount": "registry-reader@darkshift-preprod.iam.gserviceaccount.com", "Registry": "us-central1-docker.pkg.dev"}` or `{"AWSRegion": "us-east-1", "AWSRoleARN": "", "Registry": "123456789012.dkr.ecr.us-east-1.amazonaws.com"}` | the operator's `INFRARED_REGISTRY_TOKEN`, the Infrared chart's `registryToken`: `.ImagePullSecret` is not a lasting credential but a token for the registry host `Registry`, which the chart's CronJob rewrites every 30 minutes: an access token of the Google service account `GCPServiceAccount` (Workload Identity; no key), or on AWS an ECR token of the cluster's role in `AWSRegion` (`AWSRoleARN`, optional, the IRSA role; `Registry` ECR's host in that region). A template reads the AWS fields only where `Registry` is set without `GCPServiceAccount`, so an operator older than them still renders it. The template carries it in the `infrared` Application, leaves the chart's `imagePullSecrets` empty there (the chart names the Secret itself), and copies the pull secret into other namespaces every 5 minutes instead of every hour. `Registry` with exactly one of `GCPServiceAccount` and `AWSRegion`, or nothing, and only with an `.ImagePullSecret`. The zero value is none, as before the field existed |
| `.CloudIdentity` | absent (none), `{"GCPServiceAccount": "infrared-cloud@darkshift-preprod.iam.gserviceaccount.com", "AWSWebIdentity": true}`, `{"AWSRoleARN": "arn:aws:iam::<account>:role/<name>"}` or `{"AWSHostNetwork": true}` | the operator's `INFRARED_CLOUD_IDENTITY`, the chart's `cloudIdentity` (ADR 0033): the ServiceAccount `infrared-cloud`'s Google service account and at most one AWS mode; carried in the `infrared` Application |
| `.RunningChartVersion` | absent (an older operator), `0.1.0-alpha.153` | the chart version of the operator that renders; the `infrared` Application carries Infrared's image pins (`.Images`) only while `.InfraredChartVersion` equals it, so an upgrade that pins a newer chart runs that chart's images, its operator included, which then pins its own |
| `.OIDC` | absent or `false`, `true` | the operator's `INFRARED_OIDC`, the Infrared chart's `oidc.enabled`: Infrared is the OpenID Connect provider of the install's own tools (infrared-docs-internal ADR 0053). With `.GrafanaURL` and `.InfraredHost`, Grafana signs people in through Infrared (see "Grafana's sign-in through Infrared"), and with `.ArgoCDURL` and `.InfraredHost`, Argo CD (see "Argo CD's sign-in through Infrared"); without a tool's address or Infrared's host, it changes nothing |
| `.GrafanaURL` | absent or ``, `https://grafana.infrared-cp-google.private.darkshift.io` | the operator's `INFRARED_OIDC_GRAFANA_URL`, the chart's `oidc.grafanaURL`: Grafana's address in a browser, http(s) with no trailing slash. Grafana's `root_url` is it with a slash, and its redirect URI `<GrafanaURL>/login/generic_oauth`, which infrared-api matches exactly |
| `.ArgoCDURL` | absent or ``, `https://argocd.infrared-cp-google.private.darkshift.io` | the operator's `INFRARED_OIDC_ARGOCD_URL`, the chart's `oidc.argocdURL`: Argo CD's address in a browser, http(s) with no trailing slash. It is `argocd-cm`'s `url`, and Argo CD's redirect URI is `<ArgoCDURL>/auth/callback`, which infrared-api registers for the client `argocd` (workspace TODO 364) |
| `.NetworkPolicies` | absent or `false`, `true` | the operator's `INFRARED_NETWORK_POLICIES`, the Infrared chart's `tenancy.networkPolicies.enabled`: the network fence (infrared-docs-internal ADR 0066 D1). Every platform namespace a component makes gets its ingress NetworkPolicy, Argo CD's own policies admit no org's namespace, and the `infrared` Application carries the setting (see "The network fence"); the operator fences each org's namespaces itself |
| `.RegistryPulls` | absent or `false`, `true` | the operator's `INFRARED_REGISTRY_PULLS`, the Infrared chart's `tenancy.registryPulls.enabled`: the registry by identity (ADR 0066 D3). `zot-base` reads for no one without a login, and every signed-in user reads `platform/`; the operator gives each zone its org's pull credential, a user that only reads, and the `infrared` Application carries the setting (see "The registry") |
| `.StoresSecurity` | absent or `false`, `true` | the operator's `INFRARED_STORES_SECURITY`, the Infrared chart's `tenancy.storesSecurity.enabled`: SeaweedFS under its own security (ADR 0066 D3), mutual TLS on gRPC from cert-manager and signed tokens on the filer's HTTP and on volume writes, the master's HTTP off; the `infrared` Application carries the setting (see "The stores' own security") |
| `.TenantPods` | absent or `""`, one line of JSON | the operator's `INFRARED_TENANT_PODS`, the Infrared chart's `tenancy.tenantPods` as `{"enabled":true,"placement":{...}}`: tenants' pods carry no Kubernetes token, and a zone's pods the install's placement (infrared-docs-internal ADR 0066 D4, D5). The operator does it; the `infrared` Application carries the setting (see "The rest of the tenancy"). `hack/render` refuses anything but one line of JSON with `"enabled":true` and `placement` |
| `.TenantQuotas` | absent or `""`, one line of JSON | the operator's `INFRARED_TENANT_QUOTAS`, the chart's `tenancy.quotas` as `{"enabled":true,"zones":{...},"builds":{...}}`: a tenant org's quotas (ADR 0066 D4), which the `infrared` Application carries |
| `.AdmissionPolicies` | absent or `false`, `true` | the operator's `INFRARED_ADMISSION_POLICIES`, the chart's `tenancy.admissionPolicies.enabled`: the operator's admission policies on tenants' namespaces (ADR 0066 D6), which the `infrared` Application carries |
| `.DenyLogging` | absent or `false`, `true` | the operator's `INFRARED_DENY_LOGGING`, the chart's `tenancy.denyLogging.enabled`: GKE logs the denies of tenants' namespaces (ADR 0066 D10), which the `infrared` Application carries |
| `.ArgoCDRestrictDefaultProject` | absent or `false`, `true` | the operator's `INFRARED_ARGOCD_RESTRICT_DEFAULT_PROJECT`, the chart's `tenancy.argoCD.restrictDefaultProject`: Argo CD's default project takes the platform org's gitops repo alone (ADR 0066 D10), which the `infrared` Application carries |
| `.ArgoCDOrgClusterMemory` | absent or `""`, a quantity such as `4Gi` | the operator's `INFRARED_ARGOCD_ORG_CLUSTER_MEMORY`, the chart's `tenancy.argoCD.orgClusterMemory`: Argo CD runs two application controllers, one of them for the clusters orgs own, each with this memory limit (see "The clusters orgs own"); the `infrared` Application carries the setting |
| `.BuildCaps` | absent or `""`, one line of JSON | the operator's `INFRARED_BUILD_CAPS`, the Infrared chart's `tenancy.buildCaps` as `{"enabled":true,"deadlineMinutes":...,"minutesPerOrgPerDay":...}`: each tenant build's deadline and its org's build minutes a UTC day (workspace TODO 473). The operator keeps them; the `infrared` Application carries the setting (see "The caps"). `hack/render` refuses anything but one line of JSON with `"enabled":true` and those two keys |
| `.TenantStorage` | absent or `""`, one line of JSON | the operator's `INFRARED_TENANT_STORAGE`, the chart's `tenancy.tenantStorage` as `{"enabled":true,"capGi":...,"minDiskGi":...}`: the cap on every tenant org's volumes together (workspace TODO 473), which the `infrared` Application carries |
| `.MetricsStorage` | absent or ``, `40Gi` | the operator's `INFRARED_METRICS_STORAGE`, the Infrared chart's `operator.metricsStorage`: the size of the install's own metrics store, VMSingle's claim, or on k3s with the stores the `emptyDir` its data is on (infrared-docs-internal ADR 0075; see "The metrics store's size"). The canonical form of a whole number above zero of `Mi`, `Gi` or `Ti` (`hack/render` refuses anything else); empty is `10Gi`, as before the field existed |
| `.MetricsAuth` | absent or ``, `door`, `enforced` | the operator's `INFRARED_METRICS_AUTH`, the Infrared chart's `observability.metricsAuth.stage` (infrared-docs-internal `docs/home-defense.md`, step 5; see "The metrics' door"): `door` puts vmauth in front of the metrics store and Alertmanager, with a user for Grafana, which reads through it, and with `.MetricsAuthIssuer` and `.MetricsAuthAudience` one each for Infrared's API and operator; `enforced` also closes the stack's back doors by NetworkPolicy. The chart's `clients` is `door` here, since what it changes is the chart's (`hack/render` refuses it); empty renders as before the field existed |
| `.MetricsAuthIssuer` | absent or ``, `https://container.googleapis.com/v1/projects/<project>/locations/<location>/clusters/<cluster>` | with `.MetricsAuth`, the cluster's service account issuer, which the operator reads from the Kubernetes API's discovery document at start: the door's users for the API and the operator check a token against it, by the discovery document and keys the issuer publishes, so it must publish them (GKE's and EKS's do; k3s's does not). An `https` URL with no query or fragment; empty renders no such user |
| `.MetricsAuthAudience` | absent or ``, `infrared-metrics` | with `.MetricsAuth`, the operator's `INFRARED_METRICS_TOKEN_AUDIENCE`, the chart's `observability.metricsAuth.audience`: the `aud` claim those users match, a DNS label (vmauth reads the value as a regular expression) |
| `.NodeExporterAuth` | absent or `false`, `true` | the operator's `INFRARED_NODE_EXPORTER_AUTH`, the chart's `observability.nodeExporterAuth.enabled`: node-exporter answers only behind kube-rbac-proxy, which vmagent's own token gets through (see "The metrics' door") |
| `.AlertsSlack` | absent or `false`, `true` | the operator's `INFRARED_ALERTS_SLACK`, the chart's `observability.alerts.slack.enabled` (workspace TODO 1117): Alertmanager sends the install's own alerts labelled `infrared_slack`, the copy of Grype's database's, to Slack too, through the incoming webhook a person adds to `infrared-platform-tokens` as `alerts-slack-webhook` (see "Slack"); with the metrics stack left out, nothing |
| `.MediaStore` | absent or ``, `both`, `objectStore` | the operator's `INFRARED_MEDIA_STORE`, the Infrared chart's `summaryvideo.store` (infrared-docs-internal ADR 0087 D4 and D7): with `.Stores`, Infrared's API keeps its videos and pictures in SeaweedFS's bucket `media`, which the S3 identity `media` alone reaches and only the API holds, beside `storage-reader`, which lists each bucket for the storage views; media joins the hourly copy and the restore, and the stores' fence admits the API's pods to the S3 gateway (see "The bucket media"). Both values render the same files: the chart and the API tell them apart. The `infrared` Application does not carry it, since the install's values file moves `summaryvideo.store` both ways and a value carried there would win over it. Empty, the chart's `volume`, renders as before the field existed; without `.Stores` it changes nothing; `hack/render` refuses any other value |
| `.StoresOrgLayout` | absent or `false`, `true` | the Installation's `status.storage.layout` is `org` (infrared-docs-internal ADR 0087 D2, D3): the operator sets it only once a migration between the stores' layouts has copied, verified and deleted every repository's files into the layout, never from the chart's `stores.orgLayout.enabled`, so Zot moves root only after its files. With `.Stores` and `.Registry`, Zot's repositories sit at the bucket's root (`zot-base`'s S3 driver has no `rootdirectory`, and Zot's pods carry an annotation naming the root, so a change of root rolls them), and the platform's own are `platform/images/kpack-builder` and `platform/images/substrate/<name>` (see "The stores' org layout"). The `infrared` Application does not carry it |
| `.RegistryPaused` | absent or `false`, `true` | the operator's, while a migration between the stores' layouts is in its phases `Pausing`, `Copying` or `Rooting` (ADR 0087 D7): with `.Stores` and `.Registry`, Zot's Application renders `replicaCount: 0`, so no Zot process reads or writes the bucket while its files are copied, verified and deleted, and nothing else changes |
| `.StorePaths` | absent or `false`, `true` | the operator's `INFRARED_STORES_POLICIES`, the Infrared chart's `stores.policies.enabled` (ADR 0087 D10): with `.Stores`, the stores' applier, the CronJob `stores/seaweedfs-paths`, which applies the path rules the operator writes to `stores/infrared-store-paths`, daily and in each Job the operator starts from it (see "The stores' applier") |
| `.StoresMigration` | absent or `false`, `true` | the operator's, while a migration between the stores' layouts runs (the Installation's `status.storage.migration` has a phase other than `Done`) or another move it drives through the journal `stores/infrared-store-moves`: the migration starts the applier's Jobs from the CronJob by its name, so with `.Stores` the CronJob renders even without `.StorePaths`, its own schedule suspended, so only the operator's Jobs run while files move |
| `.AgentPool` | absent, or `{Workers, MinWorkers, MaxWorkers, CPU, Memory, RequestCPU, RequestMemory, NodeSelector, Tolerations}` | the operator's, from the Infrared chart's `runner.actors` (`INFRARED_AGENT_ACTORS`, on) and `runner.placement` (infrared-docs-internal ADR 0089): with Agent Substrate (`.Stores`, `.Registry`, `.SubstrateCapable`), the WorkerPool `agents` in `ate-workers`, where an org's agent steps run as actors: `Workers` warm gVisor workers, each with `CPU` and `Memory` at its limits and `RequestCPU` and `RequestMemory` as its requests, on the nodes `NodeSelector` picks with `Tolerations`, which atelet then tolerates too (see "The agents' WorkerPool"). `MaxWorkers` above 0 (`runner.actors.maxWorkers`) makes it elastic: the operator sets its replicas from `MinWorkers` to `MaxWorkers`, `Workers` is its size until it first does, and the Application leaves the replicas to it. Absent renders as before the field existed, and so do `MinWorkers` and `MaxWorkers` at 0, left out of the data; `hack/render` refuses 0 or more than 64 workers for a fixed pool, a floor not under a ceiling of at most 64 or workers outside them for an elastic one, a size that is no quantity, a selector or toleration Kubernetes would not take |

The operator's JSON uses camelCase names for the older fields (`clusterName`,
…) and the Go names for the newer ones (`Edge`, `PlatformDomain`, …);
encoding/json matches them case-insensitively, so `hack/render -data` reads
either, and `Backup`'s keys as `INFRARED_BACKUP` spells them (`bucket`, …).
`hack/render` takes `-stores` (with `-stores-single-node`, and `-object-store` as JSON), `-backup` as JSON and `-disabled` as a JSON
array, exactly as the operator's environment carries them, `-forge` with
`-forge-url`, and `-registry`; `-registry-retention` as JSON, as
`INFRARED_REGISTRY_RETENTION` carries it (camelCase keys); `-copies`,
`-postgres-archive` and `-restore` as their Data in JSON (camelCase keys too);
`-postgres-server-name`; `-oidc` with `-grafana-url` and `-argocd-url`;
`-domain-token-key` (with `-edge gateway` and `-platform-domain`); `-tunnel-id` with
`-tunnel-credentials-key` (with `-edge gateway`; the key's default is
`cloudflare-tunnel-credentials`); `-tunnel-mode beside` (with `-tunnel-id`)
and `-tunnel-publish` (with `-tunnel-mode beside`); `-tunnel-hostnames` as a
JSON array (with `-tunnel-id`); `-sign-in-private` (with
`-edge gateway`, `-platform-domain` and `-infrared-host`);
`-edge-proof-secret` (with `-edge gateway` and `-infrared-host`, never with
`-sign-in-private`); `-visitor-limit` as its Data in JSON (with
`-edge gateway`, never with `-private-edge`); `-private-edge` (with
`-edge gateway`, never with `-tunnel-id`); `-network-policies`; `-registry-pulls` and
`-stores-security`; `-metrics-storage`; `-media-store`;
`-stores-org-layout` and `-registry-paused`; `-store-paths` and
`-stores-migration`; `-tenant-stores`; `-valkey`; and `-alerts-slack`.

The zero value of every newer field renders exactly the files the template
rendered before the field existed, with one exception, decided on 2026-10-06:
`.PostgresArchive.Enabled` `false` leaves Barman's WAL archive out, which a
backup bucket turned on by itself before (the Barman Cloud plugin and its
certificates, the Cluster's WAL archiver, `postgres/backup.yaml`, and the
waits for them); with it `true`, those files render as they did. Only `.Edge`, `.Stores`, `.Disabled`,
`.Forge`, `.Registry`, `.SubstrateCapable`, on a gateway edge with a
`.PlatformDomain` `.DomainTokenKey`, on a gateway edge `.TunnelID` and with it
`.TunnelMode`, `.TunnelPublish` and `.TunnelHostnames`, on a gateway edge
`.PrivateEdge` and, without it, `.VisitorLimit`, and on a gateway edge with an
`.InfraredHost` `.SignInPrivate` and `.EdgeProofSecret` turn anything on or off: a Traefik
cluster that carries `spec.previews` by hand, on any cloud, renders the same
files as one without (`make verify` checks it). A `.Backup` without the stores
changes only what the `infrared` Application carries (see "The install's
settings"); `.Forge` `gitea` turns Gitea on there and, with builds on, swaps
GitHub's token job for the operator's `gitea-git` (see "Builds"). `.Registry`
runs Zot only with `.Stores`, and turns builds to the registry inside the
cluster when they are on; with neither, it changes only what the `infrared`
Application carries. `.Cloud` only picks the StorageClass of the Postgres
volume, when `.Stores` is on, and of Gitea's, for `.Forge` `gitea` (Linode's
Retain class on `linode`). `.SubstrateCapable` runs Agent Substrate only with
`.Stores` and `.Registry` both set; without either, the preflight's yes changes
no file, so a Traefik cluster without the stores renders the same files
whatever its preflight says (`make verify` checks it). `.Copies`,
`.PostgresArchive`, `.RegistryRetention`, `.PostgresServerName` and
`.Backup.Prefix` change only settings that render today's literal when empty,
`.StoresSingleNode` changes only SeaweedFS's topology, the repo's README and
what the `infrared` Application carries, and only with `.Stores`,
and `.Backup.Credentials` renders today's files with its defaults, empty or
spelled out. `.Copies.Recipients` turns backups on, with the stores and a
backup bucket: the Postgres roles' copy into `.InfraredNamespace` and the
backup in the mirror's run mark. `.Restore` adds the restore's pieces, with the
same two: with neither, both change only what the `infrared` Application
carries (`make verify` checks it). `.OIDC` with `.GrafanaURL` and
`.InfraredHost` changes only the `victoria-metrics-k8s-stack` Application, its
Grafana; with any of the three unset, nothing (`make verify` checks it).
`.OIDC` with `.ArgoCDURL` and `.InfraredHost` changes only the `argocd`
Application, its patches; with any of the three unset, nothing (`make verify`
checks it). The operator leaves `.OIDC`, `.GrafanaURL` and `.ArgoCDURL` out of
its data while they are unset.
`.DomainTokenKey` changes only the edge (its certificates, the listener
`https`, the comments of its routes, of `external-dns` and of the store), adds
`external-dns-domain`, and changes the README and the `infrared` Application;
`hack/render` refuses it without `.Edge` `gateway` and a `.PlatformDomain`,
and the operator leaves it out of its data while it is unset (`make verify`
checks it). `.TunnelID` changes only the edge (its Envoy, certificate, wait,
routes' comments and cloudflared), the files of what it leaves out
(external-dns, external-dns-domain and the origin issuer, which then hold no
objects), the Envoy Gateway Application's comment, the store, the README and
the `infrared` Application; `hack/render` refuses it without `.Edge`
`gateway`, and the operator leaves both tunnel fields out of its data while
the tunnel is unset (`make verify` checks it). `.TunnelMode` `beside` puts
back what the tunnel alone leaves out and changes only cloudflared (its routes
and volumes), the edge's comments, its kustomization, its fence (cloudflared on
10080 too), the store's comment, the edge Application's comment, the README
and the `infrared` Application; `.TunnelPublish` changes only the Gateway (the
annotation), the routes' and cloudflared's comments, the README and the
`infrared` Application; `.SignInPrivate` changes only the edge's Gateway,
routes, certificate and cloudflared, the edge Application's comment, the README
and the `infrared` Application, never Grafana's sign-in. `hack/render` refuses
`.TunnelMode` other than `beside` or empty, or without `.TunnelID`,
`.TunnelPublish` without `beside`, and `.SignInPrivate` without a gateway edge,
an `.InfraredHost` and a `.PlatformDomain`, or with `.EdgeProofSecret`; the
operator leaves all three out of its data while they are unset (`make verify`
checks it). `.TunnelHostnames` changes only cloudflared (a route each, the
annotation and the comments) and the `infrared` Application, which carries
them, alone or beside, and an empty list renders as none; `hack/render`
refuses it without `.TunnelID`, with a name that is no lower-case DNS name, a
wildcard, a name twice, `.InfraredHost` among them, or more than 100, and the
operator leaves it out of its data while it is empty (`make verify` checks
it). `.PrivateEdge` changes what a tunnel changes but cloudflared: the edge
(its Envoy, certificate and wait, with `.NetworkPolicies` its fence, and the
comments of its routes), the files of what it leaves out (external-dns,
external-dns-domain and the origin issuer, which then hold no objects), the
comments of the Envoy Gateway and edge Applications, the store, the README
and the `infrared` Application, which carries it; the edge's kustomization
and `tunnel.yaml` render as without it, and the edge's objects and the
store's are the tunnel's, but cloudflared's. `hack/render` refuses it without `.Edge` `gateway`, with
`.TunnelID` or with `.CustomHostnames`, and the operator leaves it out of its
data while it is unset (`make verify` checks it). `.NetworkPolicies` adds a
`fence.yaml` to the components that make a platform namespace (`builds`,
`edge`, `external-dns`, `postgres`, `substrate`, `substrate-actors`,
`substrate-podcert`, `telemetry`), each of which holds no objects without
it, and changes the Applications that carry a policy in their chart's
values (`cert-manager`, `external-secrets`, `victoria-metrics-k8s-stack`),
the `argocd` Application (its patches) and the `infrared` Application; the
operator leaves it out of its data while it is unset (`make verify` checks
it). `.RegistryPulls` changes `zot-base`, the comments of `zot`'s
Application, of the builder and of the builds README, and the `infrared`
Application; `.StoresSecurity` changes SeaweedFS's Application, its PreSync
hook and the `infrared` Application; without `.Stores` and `.Registry` each
changes the `infrared` Application alone. The operator leaves both out of
its data while they are unset (`make verify` checks it).
`.TenantPods`, `.TenantQuotas`, `.AdmissionPolicies`, `.DenyLogging` and
`.ArgoCDRestrictDefaultProject` change the `infrared` Application alone, with or
without the stores and the registry: the operator does all of it. It leaves
each out of its data while it is unset (`make verify` checks it).
`.BuildCaps` and `.TenantStorage` do the same.
`.ArgoCDOrgClusterMemory` changes the `argocd` and the `infrared` Application.
`.MetricsStorage` changes only the `victoria-metrics-k8s-stack` Application,
nothing in it but VMSingle's claim, or on k3s with the stores its `emptyDir`
and the comment that names its size; the operator leaves it out of its data
while it is unset (`make verify` checks it). `.MetricsAuth` and
`.NodeExporterAuth` change the `victoria-metrics-k8s-stack` Application and the
README alone, and the stack's values beyond the door's as they were;
`.MetricsAuthIssuer` and `.MetricsAuthAudience` change only the door's users,
and `hack/render` refuses either without `.MetricsAuth`. The operator leaves
each out of its data while it is unset (`make verify` checks it). `.AlertsSlack`
changes the `victoria-metrics-k8s-stack` Application (Alertmanager's receiver
`slack`, its two routes, its message and its optional mount, and the
ExternalSecret that copies the webhook), the store `infrared-platform` (the
namespace `monitoring` and its comment) and the README; on an install whose
store renders for nothing else, it renders the store, its wait, its
kustomization and its Application too, and with the metrics stack left out
nothing at all. The operator leaves it out of its data while it is false
(`make verify` checks it). `.MediaStore` changes SeaweedFS's
Application, its identities, its PreSync hook and its hourly copy, the store
`infrared-stores` and its Application, the restore's copy, the stores' fence
and the README, and only with `.Stores`; the `infrared` Application never
carries it. The operator leaves it out of its data while it is unset or
`volume` (`make verify` checks it). `.StoresOrgLayout` changes `zot-base`
(no `rootdirectory` and its comment), Zot's Application (an annotation and its
comment), the builder and the builds README, and the README, and only with
`.Stores` and `.Registry`; `.RegistryPaused` changes
Zot's `replicaCount` alone, and only with both. The operator leaves each out
of its data while it is false (`make verify` checks it). `.StorePaths` and
`.StoresMigration` render the applier (`components/seaweedfs/paths.yaml` and
its two scripts) into the SeaweedFS component and change the README, and only
with `.Stores`; the two differ only in the CronJob's `suspend`. The operator
leaves each out of its data while it is false (`make verify` checks it).

### What the operator does after rendering

1. Runs a kustomize build of **`components/argocd`** and **server-side
   applies** it (the CRDs outgrow the last-applied annotation). This
   directory is verbatim and needs no network to build.
2. Writes the Argo CD repository Secrets: one for the gitops repo itself, and
   **`argocd/infrared-oci-charts`** (labels
   `argocd.argoproj.io/secret-type: repository`; `type: helm`,
   `url: <.InfraredChartRepo>`, `enableOCI: "true"`, and the credential for
   its registry from `.ImagePullSecret` when one is set). The template does
   not create either: it registers no repository of the `infrared` chart, so
   there is one entry for that URL, the operator's. The operator writes the
   charts' Secret again at every reconcile, so a pull secret that changes, a
   registry token above all, reaches Argo CD within one resync.
3. Applies **`registry/clusters/<cluster>/registry.yaml`**, the root
   Application `registry-<cluster>`. Everything else follows from it.

### Labels the operator selects on

Every Application this template creates carries
**`app.kubernetes.io/part-of: infrared-gitops`**. The template cannot know the
`<namespace>.<name>` of the GitopsRepo object, so the operator falls back to
this label to find the Applications it reports Synced/Healthy on.

Infrared's API reads **`infrared.darkshift.io/layer`** for the layer an
Application belongs to (see "Layers and wave bands").

### The infrared Application and adoption

The first `helm install` of the chart creates the release and its Secrets
(`infrared-setup`, `infrared-session`, `infrared-mcp-token`,
`infrared-api-tokens`) using `lookup`. Argo CD renders charts with
`helm template`, where `lookup` returns nothing, so the wave-40 `infrared`
Application sets `setup.existingSecret`, `session.existingSecret` and
`mcp.existingSecret`, which stop the chart rendering those Secrets at all.
Adoption therefore never rotates them. It uses `releaseName: infrared`,
`ServerSideApply=true`, and carries no resources finalizer, so deleting the
Application never deletes the CRDs and with them every Infrared object.

#### The install's settings

Argo CD renders the chart from the Application's values alone, so every setting
the install gave `helm install` has to be in them too. Until then it survives
only while Helm still owns the field, and the next change drops it: the stores,
for one, which the operator reads at every render of this repo. The template
writes each setting from the Data the operator hands it, and only when it is
set, so a cluster without it renders the same file as before:

| Data | Chart value |
|---|---|
| `.ImageRegistry`, `.Images` | `image.registry`, each `<component>.image` (see "Images") |
| `.Edge` `gateway` | `installation.edge: gateway` |
| `.PlatformDomain` and `.InfraredHost`, in gateway mode | `installation.previews.domain`, and `installation.previews.signInURL: https://<InfraredHost>`; with `.DomainTokenKey`, `installation.previews.domainTokenKey` too |
| `.PrivateEdge`, in gateway mode | `installation.privateEdge: true` |
| `.TunnelID`, in gateway mode without `.PrivateEdge` | `installation.tunnel: {id, credentialsKey}`, the key `.TunnelCredentialsKey` or `cloudflare-tunnel-credentials`, with `mode: beside` for `.TunnelMode` `beside`, `publish: true` for `.TunnelPublish` and `hostnames` for `.TunnelHostnames`; its credentials stay in `infrared-platform-tokens` |
| `.SignInPrivate`, in gateway mode with the previews | `installation.previews.signInPrivate: true` |
| `.Stores` | `stores.enabled: true` |
| `.StoresSingleNode`, with `.Stores` | `stores.singleNode: true` |
| `.ObjectStore`, with a provider | `stores.objectStore` (`provider`, `buckets.registry`, `buckets.media`) |
| `.Backup.Bucket` (with its `.Endpoint`, `.Region` and `.Prefix` when set) | `backup` (`bucket`, `endpoint`, `region`, `prefix`) |
| `.Copies.Recipients`, `.Copies.Mirror.Schedule`, `.Copies.Mirror.Retention` and `.PostgresArchive.Enabled`, each that is set | `backup` (`recipients`, `mirror.schedule`, `retention`, `postgres.archive: true`), beside the bucket, or alone |
| `.Disabled` | `components.disabled`, without `substrate-test-actors` |
| `.Stores` and `.Registry`, with `substrate-test-actors` not in `.Disabled` | `substrate.testActors: true`, the chart's setting, which renders nothing else since Agent Substrate 1.0 (see "Agent Substrate") |
| `.Forge` `gitea` | `gitea.enabled: true`, `giteaAdmin.existingSecret: infrared-gitea-admin`, and on `.Cloud` `linode` `gitea.persistence.storageClass: linode-block-storage-retain` |
| `.Registry` | `registry.address` |
| `.RegistryRetention`, each field that is set | `registry.retention` (`untaggedAfter`, `keepTags`, `keepNewest`, `gcInterval`, `gcDelay`) |
| `.Images` `code-index`, with `.ImageRegistry` | `codeIndex: {enabled: true, image: {tag, digest}}`, and `platformTokens.existingSecret: infrared-platform-tokens` (see "The code index") |
| `.InfraredChartRepo`, always | `gitops.chartRepository` |
| `.RegistryToken` | `registryToken: {gcpServiceAccount, registry}`, or on AWS `registryToken: {aws: {region, roleArn}, registry}` (`roleArn` only when set), and `imagePullSecrets: []` in place of `.ImagePullSecret`, which the chart derives from the token |
| `.CloudIdentity` | `cloudIdentity: {gcpServiceAccount, aws: {roleARN}}`, or `aws: {hostNetwork: true}` or `aws: {webIdentity: true}` instead of `roleARN`; each part only when set, and nothing without `.CloudIdentity` |
| `.Images` (operator, api, ui, runner, agent, mcp, and the code index's `image`) | each component's `image: {tag, digest}`, only while `.InfraredChartVersion` is `.RunningChartVersion` (or that is absent) |
| `.NetworkPolicies` | `tenancy.networkPolicies.enabled: true` |
| `.RegistryPulls` | `tenancy.registryPulls.enabled: true` |
| `.StoresSecurity` | `tenancy.storesSecurity.enabled: true` |
| `.TenantPods` | `tenancy.tenantPods`, the JSON as it is (a YAML flow mapping) |
| `.TenantQuotas` | `tenancy.quotas`, the JSON as it is |
| `.AdmissionPolicies` | `tenancy.admissionPolicies.enabled: true` |
| `.DenyLogging` | `tenancy.denyLogging.enabled: true` |
| `.ArgoCDRestrictDefaultProject` | `tenancy.argoCD.restrictDefaultProject: true` |
| `.ArgoCDOrgClusterMemory` | `tenancy.argoCD.orgClusterMemory` |
| `.BuildCaps` | `tenancy.buildCaps`, the JSON as it is |
| `.TenantStorage` | `tenancy.tenantStorage`, the JSON as it is |

The edge and its previews are carried in gateway mode only. The operator writes
`spec.edge` and `spec.previews` to the Installation only while each is empty, so
on a Traefik cluster they are the Installation's own, often set by a person,
and the chart never had them: carrying them would change that cluster's files
for nothing. `installation.previews` is rebuilt from the two names the Data has,
so a previews setting with more fields (`managedRoots`, `ingressHost`, ...)
loses them in Argo CD's render, which matters only if the Installation's
`spec.previews` is ever emptied.

`restore` is never carried: Argo CD's render of the chart is never a restore,
so the chart's restore Jobs and settings stay the install's alone.

`giteaAdmin.existingSecret` keeps Gitea's site admin as the install made it,
like the Secrets above: the chart generates `infrared-gitea-admin` once, and
`lookup` returns nothing under Argo CD. Gitea's volume keeps the install's
size only while that is the chart's default, 10Gi: Argo CD would try to shrink
a larger claim, which Kubernetes refuses, so a larger size goes in the org's
values file as well.

### The org's values file

The `infrared` Application has two sources: the chart first, then this gitops
repo at `.DefaultBranch` as `ref: values`. The chart takes the org's own values
from **`registry/clusters/<cluster>/values/infrared.yaml`** (`valueFiles` with
`ignoreMissingValueFiles: true`, so the file is optional). That path is
reserved for the org: the template never renders anything under
`registry/clusters/<cluster>/values/`, and hydration never deletes or
overwrites a file it does not render, so the file survives every template
bump. A bump re-renders `infrared.yaml` itself and keeps only its chart pin,
which the operator reads as the first `targetRevision` that starts with a
digit; the chart source comes first so that a branch name can never be taken
for it. Org settings such as `ui.extensions` therefore belong in the values
file, never in `infrared.yaml`. Argo CD gives `valuesObject` precedence over
`valueFiles`, so the values the template sets (cluster name, template version,
pull secret, existing Secrets, build registry, and the install's settings in
"The install's settings") win over the file.

## Components

| Wave | Application | Source | Pin |
|---|---|---|---|
| — | `registry-<cluster>` (root) | this repo, `registry/clusters/<cluster>/components` | `.DefaultBranch` |
| 0 | `appprojects` | `components/appprojects` | — |
| 1 | `api-priority` | `components/api-priority`: a PriorityLevelConfiguration and a FlowSchema (see "The controllers' lane at the Kubernetes API") | — |
| 1 | `cluster-dns` (`.Cloud` `gcp` only; and `cluster-dns-<cluster>` on each of ZoneEdges' clusters) | `components/cluster-dns`: a PodDisruptionBudget (see "The cluster's own DNS") | — |
| 10 | `cert-manager` | https://charts.jetstack.io `cert-manager` | v1.21.4 |
| 10 | `external-secrets` | https://charts.external-secrets.io `external-secrets` | 2.15.0 |
| 10 | `aws-load-balancer-controller` (eks only) | https://aws.github.io/eks-charts | 3.5.0 |
| 11 | `platform-tokens` (gateway, backups, Substrate's pull secret, or the code index) | `components/platform-tokens`: ClusterSecretStore `infrared-platform` | — |
| 11 | `envoy-gateway` (gateway only) | `docker.io/envoyproxy` `gateway-crds-helm` (its own CRDs) and `gateway-helm` | v1.9.5 |
| 11 | `origin-ca-issuer` (gateway only, without a tunnel or the private edge) | `ghcr.io/cloudflare/origin-ca-issuer-charts` `origin-ca-issuer`, CRDs from https://github.com/cloudflare/origin-ca-issuer `deploy/crds` | chart 0.6.12, v0.15.2 |
| 12 | `external-dns` (gateway only, without a tunnel or the private edge) | https://kubernetes-sigs.github.io/external-dns/ `external-dns` + `components/external-dns` | 1.24.0 (v0.24.0) |
| 12 | `external-dns-domain` (gateway, with `.DomainTokenKey`, without a tunnel or the private edge) | the same chart as `external-dns`, release `external-dns-domain` in the namespace `external-dns`, + `components/external-dns-domain` | 1.24.0 (v0.24.0) |
| 13 | `edge` (gateway, with a name) | `components/edge`; with `.TunnelID` cloudflared too (see "Behind a Cloudflare Tunnel" and "Beside the nodes' own ports") | with a tunnel, `docker.io/cloudflare/cloudflared` 2026.12.2, by digest |
| 15 | `infisical` | cloudsmith `infisical-standalone` + `components/infisical` | 1.11.0 |
| 16 | `cloudnative-pg` (Stores only) | https://cloudnative-pg.github.io/charts `cloudnative-pg`, with a backup bucket and the WAL archive (`.PostgresArchive.Enabled`) also `plugin-barman-cloud` + `components/cloudnative-pg` | chart 0.29.2 (CloudNativePG 1.30.3), chart 0.8.1 (Barman Cloud plugin 0.15.1), by digest |
| 17 | `postgres` (Stores only) | `components/postgres` | PostgreSQL 18.7, by digest |
| 17 | `tenant-stores` (TenantStores only; on this cluster with Stores, and `tenant-stores-<cluster>` with `tenant-stores-<cluster>-cloudnative-pg` at 16 on each of ZoneEdges' clusters) | `components/tenant-stores` | PostgreSQL 18.7, by digest |
| 18 | `seaweedfs` (Stores only) | https://seaweedfs.github.io/seaweedfs/helm `seaweedfs` + `components/seaweedfs` | chart 4.48.0 (SeaweedFS 4.48, by digest) |
| 18 | `stores-restore` (Stores and a backup bucket, while a restore is in progress) | `components/stores-restore`: the buckets' copy back, once the restore has brought Postgres's records back | rclone 1.76.1, by digest |
| 19 | `stores-credentials` (Stores, with Registry or the backups' recipients) | `components/stores-credentials`: ClusterSecretStore `infrared-stores` | — |
| 20 | `zot` (Stores and Registry) | https://zotregistry.dev/helm-charts `zot` + `components/zot` | chart 0.1.125 (Zot v2.1.24, by digest) |
| 20 | `substrate-crds` (Stores, Registry and SubstrateCapable) | `components/substrate-crds`, vendored from Agent Substrate | v1.1.0 (`16a64bf`, see "Agent Substrate") |
| 21 | `substrate-podcert` (the same) | `components/substrate-podcert` | the same, upstream's images by digest |
| 22 | `substrate` (the same) | `components/substrate` | the same, upstream's images by digest |
| 23 | `substrate-actors` (the same) | `components/substrate-actors` | the same |
| 25 | `kpack` | `components/kpack` (vendored `release-0.18.0.yaml`) | v0.18.0, its webhook's memory limit 512Mi, not upstream's 200Mi |
| 26 | `builds` (only with `.BuildRegistry`) | `components/builds` | Paketo buildpacks and stack, and the buildpacks lifecycle 0.21.32, by digest |
| 30 | `victoria-metrics-k8s-stack` | https://victoriametrics.github.io/helm-charts/, beside `components/victoria-metrics-k8s-stack`, the dashboards (see "The dashboards"); VMSingle keeps its data on a 10Gi claim of the default class, but on k3s with the stores on an `emptyDir` of up to 10Gi, each `.MetricsStorage` instead when it is set (see "Metrics with the stores" and "The metrics store's size"; on Google Cloud with a gcs backup bucket, copied there every night, see "The metrics' nightly copy") | 0.95.0, with the operator v0.75.2 by tag (the chart takes no digest), VictoriaMetrics v1.158.0 and Alertmanager v0.35.1 by tag (the operator reads their versions from it), and Grafana 13.4.0, k8s-sidecar 2.18.0, node-exporter v1.13.1 and kube-rbac-proxy v0.23.1 by digest, each ahead of the chart's own |
| 30 | `telemetry` (with `.Telemetry.URL`, and the metrics stack left out) | `components/telemetry`: one vmagent that remote-writes to that URL (see "The telemetry plane") | vmagent v1.158.0, by digest |
| 40 | `infrared` | `.InfraredChartRepo` `infrared`, values from this repo's `registry/clusters/<cluster>/values/infrared.yaml` | `.InfraredChartVersion` |
| 41 | `code-index` (with the code index's pin and `.ImageRegistry`) | `components/code-index`: Infrared's code index, Zoekt and the code service | `<ImageRegistry>/infrared-codeindex`, the pin in `.Images` |
| 41 | `valkey` (`.Valkey` only) | `components/valkey`: Valkey, Infrared's API's shared cache, in the namespace `infrared-cache` (see "The API's cache") | Valkey 9.2.2 (`docker.io/valkey/valkey:9.2.2-alpine`), by digest |
| 100 | `argocd` | `components/argocd` (vendored `install.yaml`) | v3.6.7, its Redis 8.10.5-alpine by digest |

Every component Application has a sync wave, `SkipDryRunOnMissingResource=true`
(on an empty cluster CRDs arrive from sibling Applications in the background),
`CreateNamespace=true` where it owns a namespace, `ServerSideApply=true` where
it ships large CRDs, and `retry: {limit: 5, backoff: {duration: 10s, factor: 2,
maxDuration: 3m}}`, because Argo CD does not retry a failed automatic sync of
the same commit without one, and waves do not wait for a child Application to
be Healthy.

`components/argocd` patches upstream with `server.insecure: "true"` (access
is by port-forward), `kustomize.buildOptions: --enable-helm` and
`application.resourceTrackingMethod: annotation`, and leaves the bundled Dex's
six objects out (v0.1.56; zero replicas in v0.1.55): Argo CD signs people in
through Infrared or not at all, and nothing sets `dex.config`. The `argocd`
Application does not prune automatically, so an install that ran Dex keeps its
objects, OutOfSync, until they are deleted once by hand (the commands are in
`components/argocd/argocd-dex-server.yaml`). With `.OIDC`, `.ArgoCDURL` and `.InfraredHost`,
its own patches give `argocd-cm` and `argocd-rbac-cm` Argo CD's sign-in through
Infrared (see "Argo CD's sign-in through Infrared"), beside the network fence's
when it is on; `components/argocd` stays as vendored, so the operator's
bootstrap never depends on Infrared.

### The controllers' lane at the Kubernetes API

A controller that elects a leader renews a Lease every two seconds, and exits when it has not managed to for ten. The
Kubernetes API sorts requests into lanes (API Priority and Fairness) and keeps one for leader election, `leader-election`,
but only for `kube-system`'s accounts. Every other account's renewals wait in `workload-low` with everything else asked
there, so on a busy API several controllers can lose their leases at once, restart, and add what they read at the start to
the crowd.

`components/api-priority` (wave 1) gives the platform's controllers a lane of their own, `controllers-leader-election`, of
the same size as Kubernetes' own: a PriorityLevelConfiguration, then the FlowSchema that sends their Lease requests, and
nothing else, to it. It cannot reuse `leader-election`: GKE refuses a FlowSchema that names that lane, and one whose lane does
not exist yet, which is why the lane has the earlier wave. The rule names the platform's namespaces and never every service
account, or a pod of an org or an agent could fill the lane too; a component that elects a leader in another namespace adds
its own there. To see it at work, the API server's own count of what the rule has let through:

```bash
kubectl --context <cluster> get --raw /metrics |
  grep 'apiserver_flowcontrol_dispatched_requests_total{.*controllers-leader-election'
```

### The cluster's own DNS

GKE runs two `kube-dns` pods. It only prefers them on two machines and gives them no budget, so emptying machines for an
upgrade can end both at once, and a new one takes up to 50 seconds to be ready. Until then nothing in the cluster finds a
name, the edge's sign-in check among them. `components/cluster-dns` (wave 1) is that budget, `kube-system/kube-dns`: one of
the two stays up. It renders where the nodes are Google Cloud's (`.Cloud` `gcp`), in the project `platform`, and on each of
`.ZoneEdges`' clusters, in the project `zone-edges`, which gains the namespace `kube-system` on them for it.

A pod under two budgets can never be evicted, which would hold every drain up. EKS's CoreDNS carries the same label and has a
budget of its own, so the selector leaves it out, whatever cloud a workload cluster runs on. If GKE ever ships a budget for
`kube-dns`, take this one away (`cluster-dns` among the disabled components does it on the management cluster at once).

### Layers and wave bands

Infrared shows the management cluster's platform layer by layer, in the order
the layers become available, each one Ready, Partly ready or Not ready and
naming what blocks it; the sync waves stay one click away. The API computes
the layers (infrared-api `internal/server/layers.go`): from Argo CD's
Applications, a few workloads Argo CD keeps no health for, the stores' backups,
and the operator's record of which components a hydration rendered and why it
left the others out (`GitopsRepo` `status.components`, in the words of the
comment a file renders when it holds no objects).

An Application names its layer with the label **`infrared.darkshift.io/layer`**.
The root app-of-apps and the ten Applications that existed before layers
(`appprojects`, `argocd`, `aws-load-balancer-controller`, `builds`,
`cert-manager`, `external-secrets`, `infisical`, `infrared`, `kpack`,
`victoria-metrics-k8s-stack`) carry none, so a gitops repo hydrated before this
renders the same files; the API knows their layers by their names. Every other
Application carries the label, and `make verify` refuses one without it, or one
whose value is not a layer the API knows.

| # | Layer (label value) | Applications, by wave | What else the API reads |
|---|---|---|---|
| 1 | Infrared (`infrared`) | `infrared` (40), sync only; `code-index` (41); `valkey` (41) | the chart's operator, api, ui and mcp Deployments |
| 2 | Version control (`version-control`) | none | Gitea's Deployment, from the chart (`gitea.enabled`) |
| 3 | GitOps (`gitops`) | `registry-<cluster>`, `appprojects` (0), `api-priority` (1), `argocd` (100) | Argo CD's application controller and repo server |
| 4 | Secrets (`secrets`) | `external-secrets` (10), `platform-tokens` (11), `infisical` (15), `stores-credentials` (19) | |
| 5 | Certificates (`certificates`) | `cert-manager` (10) | |
| 6 | Edge and DNS (`edge`) | `aws-load-balancer-controller` (10), `envoy-gateway` (11), `origin-ca-issuer` (11), `external-dns` (12), `external-dns-domain` (12), `edge` (13); the cluster's own: `cluster-dns` (1) | |
| 7 | Databases (`databases`) | `cloudnative-pg` (16), `postgres` (17) | |
| 8 | Object storage (`object-storage`) | `seaweedfs` (18) | |
| 9 | Registry (`registry`) | `zot` (20) | |
| 10 | Agent runtime (`agent-runtime`) | `substrate-crds` (20), `substrate-podcert` (21), `substrate` (22), `substrate-actors` (23) | |
| 11 | Build runtime (`build-runtime`) | `kpack` (25), `builds` (26) | |
| 12 | Observability (`observability`) | `victoria-metrics-k8s-stack` (30), `telemetry` (30) | |
| 13 | Backups (`backups`) | `stores-restore` (18), only while a restore is in progress | the last run of the Infrared operator's CronJob `infrared-backup` in `.InfraredNamespace` and of the CronJob `stores/seaweedfs-backup`; with the WAL archive, the archive and the last base backup of `stores/postgres` |

Which members serve a layer and which only support it, the layers each one
needs, and how a state is judged are the API's; this repo only places each
Application in its layer. A Product's zones and a workload cluster's registry
belong to no layer and appear in the sync waves alone.

No sync wave moved for the layers. Waves order what Argo CD applies, and on a
fresh cluster a wave never waits for the one before it ("Order on a fresh
cluster"); the layers order what a person reads. The waves still fall in bands
that follow the layers, and a new component takes a wave in the band of its
layer:

| Waves | Band |
|---|---|
| 0 | the AppProjects |
| 10 to 13 | secrets, certificates, and the edge with its DNS |
| 15 to 19 | Infisical, then the stores: CloudNativePG, Postgres, SeaweedFS and the stores' credentials |
| 20 to 23 | the registry inside the cluster, and Agent Substrate |
| 25 to 26 | builds |
| 30 | observability |
| 40 to 41 | Infrared adopting itself, then its code index and its cache |
| 100 | Argo CD managing itself |

### An Application's size

A cluster stores no object over 1.5 MiB (etcd's limit). Argo CD keeps an
Application's whole manifest, the chart's values with it, in the Application
itself: once for each sync of its history (ten, or its `revisionHistoryLimit`),
and six times more, as the spec, as what was last applied, as the operation
under way, twice in that operation's state, and as what the cluster was compared
to. So the metrics stack, with a history of three, holds nine copies, and every
other Application sixteen. Past the limit Argo CD cannot write down that a sync
has ended (`etcdserver: request is too large`), tries again every second and
starts no other sync of that Application. What it holds goes on running, and it
reads Synced and Healthy.

So what is large and no value of the chart is a file under `components/<name>/`,
which the Application reads as a source of its own beside the chart: the metrics
stack's dashboards are. `make verify` refuses an Application that could grow
past 1 MiB, and `InfraredApplicationsNotAtRest` tells of a sync that does not
end (see "An install's own alerts").

### Builds

With `.BuildRegistry` set, the wave-26 `builds` Application syncs
`components/builds`: namespaces `builds` (Pod Security restricted, where
products' kpack Images live) and, for ECR, `build-credentials` (privileged,
for the ECR login job's hostNetwork), ClusterStore `paketo`, ClusterStack
`noble`, ClusterLifecycle `buildpacks-lifecycle` (upstream's lifecycle, which the
builder names instead of kpack's `default-lifecycle`, whose launcher was built
with an older Go), ClusterBuilder `infrared-builder` (tag `<BuildRegistry>/kpack-builder`),
ServiceAccount `builds/builder`, and two credential jobs: `ecr-login` (ECR
only, node IAM role, every 6h) writes `builds/registry-push`, and
`github-token` (Infrared's GitHub App for the org, every 45m) writes
`builds/github-git` and `builds/git-credentials`. For a non-ECR registry the
org creates `builds/registry-push` itself. With `.BuildRegistry` empty, every
file of the component and `builds.yaml` render to a comment only.
`components/builds/README.md` is the operator's and org's reference.

With `.Forge` `gitea` the org's repos are on Gitea: there is no `github-token`
job and no ConfigMap of its scripts, and the builder lists `gitea-git` where it
listed `github-git`. The operator writes `builds/gitea-git` once the namespace
exists: `kubernetes.io/basic-auth`, the org's bot user with its read-only token
as the password, annotation `kpack.io/git: <ForgeURL>`. A product's kpack Image
clones `<ForgeURL>/<owner>/<repo>.git`.

The `infrared` Application passes `builds.registry: .BuildRegistry` to the
chart, so Argo CD's render keeps the operator's `INFRARED_BUILD_REGISTRY`.

With `.Registry` too, builds push to the registry inside the cluster (see "The
registry"), by its address. The ClusterBuilder's tag is
`<Registry>/platform/kpack-builder`, pushed as the user `platform` with the
ServiceAccount `kpack/infrared-builder`, which lists `kpack/registry-push`: the
operator writes that Secret once the namespace `kpack` exists, and no platform
credential lives in `builds`. There is no `builds/builder`, no ECR login job and
no namespace `build-credentials`. A Sync hook, `builds/registry-wait` (wave -1),
holds the builder (wave 1) until Zot's Service has a ready endpoint and the
Secret exists: kpack retries a failed push with a delay that doubles each time.
Each organization's builds run as the operator's `builds/builder-<org>`, which
lists `builds/registry-push-<org>`, and push under `<org>/`; the source
credentials are as above.

### Images

With `.ImageRegistry` set the `infrared` Application also passes
`image.registry`, and for each entry of `.Images` that component's
`<component>.image.tag` and `.digest` (`operator`, `api`, `ui`, `runner`,
`agent`, and `mcp.image` beside the MCP Secrets), so Argo CD's adoption keeps
every image where the install pinned it. A template version that is not a `v`
tag (a commit SHA) renders quoted, so a SHA of digits stays a string.

### The edge

With `.Edge` `gateway` the cluster is served by one Envoy Gateway behind
Cloudflare's proxy, with an origin certificate from Cloudflare. Each file of
it renders to a comment only otherwise.

| Application | What |
|---|---|
| `platform-tokens` | ClusterSecretStore `infrared-platform` (Kubernetes provider) reading the Secret `infrared-platform-tokens` in `.InfraredNamespace`, which the Infrared chart keeps, as ServiceAccount `platform-tokens-reader` (get on that one Secret). `conditions` limit it to the namespaces below. With Agent Substrate and an `.ImagePullSecret`, it also reads that Secret, for Substrate's namespaces (see "Agent Substrate"), and renders even without a Gateway; so it does with the code index, for whose namespace it copies the install's record and credential (see "The code index"). |
| `envoy-gateway` | Envoy Gateway's CRDs and controller. The Gateway API CRDs are the cluster's (k3s ships them) and are never installed here. |
| `origin-ca-issuer` | Cloudflare's origin issuer and its CRDs. Left out behind a tunnel and with the private edge. |
| `external-dns` | Cloudflare, every record proxied, TXT owner `.ClusterName` (prefix `_edns.`). It publishes only HTTPRoutes labelled `infrared.darkshift.io/dns=edge` on the Gateway `edge`, and changes or deletes only records it owns. No domain filter: Cloudflare would match it against zone names and hide the zone; the label, the listener hostnames and the token's zones bound what it writes. Its token: ExternalSecret `external-dns/cloudflare-api-token`. Left out behind a tunnel and with the private edge. |
| `external-dns-domain` | Only with `.DomainTokenKey`. The same chart, version and values as `external-dns` on the platform domain's own token: release `external-dns-domain` in the namespace `external-dns`, its token from the ExternalSecret `external-dns/cloudflare-domain-api-token` (wave -1, after a PreSync wait for the store). See "The platform domain on a token of its own". Left out with `external-dns`, or by its own name. |
| `edge` | Needs `.PlatformDomain` or `.InfraredHost`. GatewayClass and EnvoyProxy `edge`, Gateway `edge` (namespace `envoy-gateway-system`), OriginIssuer `cloudflare-origin` with its token (ExternalSecret `envoy-gateway-system/cloudflare-api-token`), Certificate `edge` (Secret `edge-tls`), BackendTrafficPolicy `edge` (no request timeout), HTTPRoute `https-redirect`, HTTPRoute `edge-name` (with `.PlatformDomain`) and HTTPRoute `.InfraredNamespace`/`infrared`. Envoy's Service is named `edge`. With `.DomainTokenKey` also the ExternalSecret `envoy-gateway-system/cloudflare-domain-api-token`, the OriginIssuer `cloudflare-origin-domain` and the Certificate `edge-domain` (Secret `edge-domain-tls`), and `edge` then holds `.InfraredHost` alone. In waves: the tokens' copies (-5), the issuers (-4), the certificates (-3), EnvoyProxy (-2), GatewayClass (-1), then the rest. Behind a tunnel, the objects and waves of "Behind a Cloudflare Tunnel" below; beside one, these and cloudflared ("Beside the nodes' own ports"); with the private edge, the tunnel's but cloudflared's ("The private edge"). With `.SignInPrivate`, no listener, route or certificate name for `.InfraredHost` ("Infrared's name kept off the edge"). On every gateway edge, the ClientTrafficPolicy `edge` (wave 0, the Gateway's); see "The headers only Infrared sets". With `.EdgeProofSecret`, also the HTTPRouteFilter `.InfraredNamespace`/`infrared-edge-proof` (wave -1), and the route `infrared` has a first rule; see "The edge's proof". With `.VisitorLimit`, the BackendTrafficPolicy `edge` also holds how often one visitor may ask, and Infrared's own name has a BackendTrafficPolicy of its own, `edge-infrared`; see "How often one visitor may ask". |

All that read or make a token wait first, in a PreSync hook (see "Order on
a fresh cluster"): `platform-tokens` for External Secrets' webhook,
`external-dns` and `external-dns-domain` for the store, and `edge` for the
store, cert-manager's webhook and the CRDs it uses.

The Gateway's listeners:

| Listener | Hostname | Who attaches |
|---|---|---|
| `http` | `*.<PlatformDomain>` | the redirect only (same namespace) |
| `https` | `*.<PlatformDomain>` | zones: namespaces labelled `infrared.darkshift.io/zone` |
| `infrared-http` | `.InfraredHost` | the redirect only |
| `infrared-https` | `.InfraredHost` | `.InfraredNamespace` only; an exact name beats the wildcard, so nothing else can answer for Infrared |
| `http-any` | none | the redirect only: plain HTTP for any other name, a zone's own address among them |

A zone's own addresses (names outside `.PlatformDomain`, under a Domain its org
verified) are not the template's: Infrared adds them as one ListenerSet per
zone in `envoy-gateway-system`, an HTTPS listener per address with its own
certificate, admitting routes from that zone's namespace only. The Gateway's
`allowedListeners` admits ListenerSets from its own namespace alone.

No load balancer is ever made: on Linode a LoadBalancer Service is a
NodeBalancer. Without a tunnel (below), Envoy runs as a DaemonSet that binds
each node's ports 80 and 443 (hostPort onto its 10080 and 10443), and its
Service is NodePort with
`externalTrafficPolicy: Local`, which makes Envoy Gateway report the
ExternalIP of every node with a ready Envoy as the Gateway's addresses.
external-dns publishes those, so a rebuilt node's address reaches DNS by
itself. The redirect route names no host, so it takes each listener's: one
proxied wildcard record `*.<PlatformDomain>`, which covers every zone, and one
for `.InfraredHost` (`http-any` has no host, so it adds none). The route
`edge-name` publishes `edge.<PlatformDomain>` by name, the target Infrared
points a zone's own addresses at (proxied CNAMEs). The certificate is `*.<PlatformDomain>`, plus
`.InfraredHost` when the wildcard does not cover it; with `.DomainTokenKey`,
two certificates (below). The cluster's firewall
must admit only Cloudflare to ports 80 and 443; nothing here opens the node
ports to anyone.

#### The platform domain on a token of its own

A hosted plane serves its tenants' environments under a domain of their own,
in another Cloudflare zone than Infrared's own name, with a token that can
touch that zone alone (infrared-docs-internal ADR 0063: saas1's
`<zone>.darkshift.cloud`, while `saas1.darkshift.io` keeps the darkshift.io
token). Cloudflare's Origin CA checks a token against each name's zone, so one
certificate for both names would need one token for both zones. With
`.DomainTokenKey`, the key of `infrared-platform-tokens` that holds the
domain's token, the edge splits by zone:

| Name | Certificate (Secret) | OriginIssuer | Token's copy, from | DNS records |
|---|---|---|---|---|
| `*.<PlatformDomain>`, the listener `https` | `edge-domain` (`edge-domain-tls`) | `cloudflare-origin-domain` | `envoy-gateway-system/cloudflare-domain-api-token`, key `.DomainTokenKey` | `external-dns-domain`: the wildcard and `edge.<PlatformDomain>` |
| `.InfraredHost`, the listener `infrared-https` | `edge` (`edge-tls`), that name alone | `cloudflare-origin` | `envoy-gateway-system/cloudflare-api-token`, key `cloudflare-api-token` | `external-dns`: Infrared's own record |

`cloudflare-origin` still signs the certificates Infrared asks for a zone's own
addresses. Both external-dns read the same labelled routes, and each reaches
only the zones its token may edit: it skips the names in a zone its token
cannot see, and with `policy: sync` deletes only records it owns, in its own
zones. `external-dns-domain` runs in the namespace `external-dns`, under a
release name of its own, so the store `infrared-platform` admits no namespace
more. When the wildcard would cover `.InfraredHost` (one label under the
domain), the certificate `edge` still names it, on `cloudflare-api-token`, so
only set the key when the two names are in different zones. The operator hands
the key only on a gateway edge with a previews domain; without it every file
renders as before.

With `.CustomHostnames` the edge also has the Issuer `letsencrypt-http`
(wave 1, after the Gateway its solver names), which answers Let's Encrypt's
HTTP-01 challenges on `http-any`: cert-manager attaches a route for the one
challenge path and host, more specific than the redirect, and the challenge
arrives the way visitors do, through Cloudflare's proxy (proven on
infrared-cp-google 2026-10-10: Cloudflare forwards plain HTTP for the path
unredirected, and Full (strict) accepts the Let's Encrypt certificate where it
refuses a self-signed one with 526). The `cert-manager` Application then sets
`config.enableGatewayAPI`. Infrared asks the Issuer for a custom hostname's
certificate only once Cloudflare has activated the hostname.

#### Behind a Cloudflare Tunnel

A hosted plane can be reached through a Cloudflare Tunnel of its own instead
of its nodes' ports (infrared-docs-internal ADR 0064): cloudflared runs in the
cluster and dials out to Cloudflare on port 7844 (QUIC on UDP, or HTTP/2 on
TCP), Cloudflare's edge sends each request for the edge's names down that
connection, and the nodes take no traffic from outside. The tunnel is locally
managed, so its routes are this template's, rendered from the Installation's
names. With `.TunnelID` (the Installation's `spec.tunnel.id`) on a gateway
edge:

| What | Without a tunnel | Behind a tunnel |
|---|---|---|
| Envoy | a DaemonSet on each node's ports 80 and 443 (hostPort), its Service `edge` a NodePort | the same DaemonSet and listeners on no host port, its Service `edge` a ClusterIP |
| The Gateway's certificate | `edge` from Cloudflare's Origin CA (`cloudflare-origin`), and with `.DomainTokenKey` `edge-domain` too | `edge` (Secret `edge-tls`), `*.<PlatformDomain>` and `.InfraredHost` unless the wildcard covers it, from the CA Issuer `edge-ca`, whose authority, the Certificate `edge-ca` (Secret `edge-ca`, ten years, renewed on the same key), the self-signed Issuer `edge-self-signed` makes |
| Cloudflare tokens | `cloudflare-api-token`, copied for external-dns and the issuer, and with `.DomainTokenKey` the domain's own | none: `.DomainTokenKey` is not read |
| DNS | external-dns (and external-dns-domain) publish the edge's names at the nodes' addresses | proxied CNAMEs to `<TunnelID>.cfargotunnel.com`, made once by a person; `external-dns`, `external-dns-domain` and `origin-ca-issuer` are left out, with their components |
| cloudflared | none | `components/edge/tunnel.yaml`, in `envoy-gateway-system`: the ExternalSecret `cloudflared-credentials` (key `credentials.json`, from the key `.TunnelCredentialsKey` of `infrared-platform-tokens`), the ConfigMap `cloudflared`, the Deployment `cloudflared` (two replicas on two nodes, not root, a read-only filesystem, no ServiceAccount token) and a PodDisruptionBudget of one |

cloudflared's routes, the first that matches wins; a route whose name is empty
is left out:

| Name | To | As |
|---|---|---|
| `.InfraredHost` | `https://edge.envoy-gateway-system.svc.cluster.local:443` | that name (`originServerName`) |
| each of `.TunnelHostnames` | the same | that name (`originServerName`) |
| `*.<PlatformDomain>` | the same | the request's own name (`matchSNItoHost`) |
| anything else | a 404 from cloudflared, custom hostnames or not | |

Each route checks Envoy's certificate against the edge's authority (`caPool`,
the Secret `edge-ca`'s `ca.crt`, mounted alone) and speaks HTTP/2 to Envoy.
Cloudflare's edge shows visitors its own certificate, which covers a name one
label under a zone, and the zones' SSL/TLS mode no longer governs the hop to
the origin. cloudflared sends every request to Envoy's HTTPS port, so plain
HTTP is for Cloudflare's edge to redirect, with each zone's Always Use HTTPS
on: the redirect route and `http-any` stay, and nothing from outside reaches
them. cloudflared reads its config and credentials only at start, so its pods
carry the tunnel, the key and the routes in the annotation
`infrared.darkshift.io/tunnel`, and a change of any rolls them.

In the edge's waves: cloudflared's credentials (-7), the self-signed issuer
(-6), the authority (-5), its issuer (-4), the certificate (-3), EnvoyProxy
(-2), GatewayClass (-1), the Gateway and its routes (0), cloudflared (1), and
with `.CustomHostnames` the Issuer `letsencrypt-http` (2), so the tunnel never
waits for Let's Encrypt. The edge's PreSync wait asks for cert-manager's
Issuer CRD in place of the origin issuer's. The store `infrared-platform`
admits `envoy-gateway-system` alone for the edge, and the `infrared`
Application carries `installation.tunnel`.

Not yet behind a tunnel: a zone's own addresses. Infrared asks
`cloudflare-origin`, which a tunnel leaves out, for the certificate of an
address under a managed root, and cert-manager's HTTP-01 challenge for a custom
hostname arrives through cloudflared at Envoy's HTTPS port, never `http-any`.
A plane behind a tunnel serves its zones under `.PlatformDomain` alone until
that changes.

#### Beside the nodes' own ports

An install that serves zones' own addresses or custom hostnames, which the
tunnel alone does not serve yet, can run its tunnel beside the edge on the
nodes' own ports and move its names onto it one record at a time
(infrared-docs-internal ADR 0090, workspace TODO 745). With `.TunnelMode`
`beside` (the Installation's `spec.tunnel.mode`) and a `.TunnelID`, the edge
renders exactly as without a tunnel (host ports, the NodePort Service `edge`,
Cloudflare's Origin CA, external-dns and the origin issuer, the waves and the
wait), the store `infrared-platform` admits `external-dns` as before, and
`components/edge/tunnel.yaml` adds cloudflared as behind the tunnel: the same
ExternalSecret, ConfigMap, Deployment and disruption budget, but no volume of
`edge-ca`, which no one renders here. A name reaches Envoy through the tunnel
once its record is a proxied CNAME to `<TunnelID>.cfargotunnel.com`, and
through the nodes' ports until then, so a move and its way back are one record
each. cloudflared's routes, the first that matches wins; a route whose name is
empty is left out:

| Match | To | As |
|---|---|---|
| the path `^/\.well-known/acme-challenge/`, any name | `http://edge.envoy-gateway-system.svc.cluster.local:80` | plain HTTP, the request's own name: a custom hostname's Let's Encrypt challenge reaches the solver on `http-any` through the tunnel too |
| `.InfraredHost`, unless `.SignInPrivate` | `https://edge.envoy-gateway-system.svc.cluster.local:443` | that name (`originServerName`) |
| each of `.TunnelHostnames` | the same | that name (`originServerName`) |
| `*.<PlatformDomain>` | the same | the request's own name (`matchSNItoHost`) |
| anything else | a 404 from cloudflared: the name never reaches Envoy | |

Every name Envoy serves on a listener of its own has a route of its own,
whose name is fixed. Envoy picks a listener by the TLS name (SNI) a
connection carries, and finds a name's routes only on its listener; cloudflared
keeps one pool of connections to Envoy for each route (one `http.Transport`
each, cloudflared 2026.12.2's `ingress/ingress.go` and
`ingress/origin_service.go`), and reuses a connection for any request the
route takes. With `matchSNItoHost` a route sets the TLS name only when it dials
a new connection, so a route that took two such names would send one name's
request down a connection made for the other, and Envoy would answer 404
(`NR`): what infrared-cp-google's access log showed on 2026-11-21, a request
for a custom hostname on a connection whose TLS name was `support.darkshift.io`.
The zones share one listener, the wildcard `https`, which every name one label
under `.PlatformDomain` reaches whatever its TLS name, so their one route may
take each request's own. `.TunnelHostnames` names the rest: the names a gitops
repo outside this template serves on the edge, and, until Infrared lists them
itself, a zone's own addresses and the custom hostnames once their records, or
the custom hostnames' fallback origin, point at the tunnel. A name listed
nowhere gets cloudflared's 404, so it reaches Envoy through the nodes' ports
alone: list a name before its record moves. A zone address two labels or more
under `.PlatformDomain` has a listener of its own too, and needs listing as
well. The challenge path is the one route for any name, and takes plain HTTP
to Envoy, where the solver answers a challenge it holds and everything else is
redirected.

No route carries a `caPool`: every certificate the edge shows comes from
Cloudflare's Origin CA or, for custom hostnames, Let's Encrypt, and cloudflared
holds both roots (the system's and Cloudflare's, built in). Each HTTPS route
speaks HTTP/2 to Envoy. With `.NetworkPolicies`, the fence admits cloudflared
on Envoy's 10080 as well as 10443. The pods' annotation
`infrared.darkshift.io/tunnel` carries `beside acme` with the routes, each of
`.TunnelHostnames` among them, so a change of mode or of a name rolls them. In
the edge's waves cloudflared's credentials come first (-7) and cloudflared last
(2), after the Gateway and, with `.CustomHostnames`, the Issuer
`letsencrypt-http` (1), which keeps its wave alone; every other object keeps
its wave without a tunnel.

With `.TunnelPublish` (the Installation's `spec.tunnel.publish`), the Gateway
`edge` carries `external-dns.alpha.kubernetes.io/target` and
`external-dns.kubernetes.io/target`, both `<TunnelID>.cfargotunnel.com`
(external-dns v0.24.0 reads only the second by default, older releases only
the first), which external-dns reads from the Gateway (and
from a ListenerSet without one of its own): the names it publishes from the
edge's labelled routes (`*.<PlatformDomain>`, `edge.<PlatformDomain>` and
`.InfraredHost`) become proxied CNAMEs to the tunnel, and a zone's own
addresses, CNAMEs to `edge.<PlatformDomain>`, follow. Without it they stay at
the nodes' addresses, and a person points a name at the tunnel by its record.
The `infrared` Application carries `installation.tunnel` with `mode: beside`,
`publish: true` and its `hostnames`.

#### The private edge

An install that nothing outside its cluster may reach, such as install
conformance's throwaway install or the rehearsal of a restore beside the
install it copies (infrared-docs-internal ADR 0100 D2), keeps its edge inside
the cluster: no Cloudflare Tunnel, no public name and no DNS record, and so no
Cloudflare credential. With `.PrivateEdge` (the Installation's
`spec.privateEdge`) on a gateway edge, the edge renders as behind a tunnel
("Behind a Cloudflare Tunnel", above) without cloudflared:

| What | Behind a tunnel | Private |
|---|---|---|
| Envoy | the DaemonSet on no host port, its Service `edge` a ClusterIP | the same |
| The Gateway's certificate | `edge` from the CA Issuer `edge-ca`, whose authority the self-signed Issuer `edge-self-signed` makes; `.DomainTokenKey` not read | the same |
| DNS | proxied CNAMEs to the tunnel, made once by a person | none |
| `external-dns`, `external-dns-domain`, `origin-ca-issuer` | left out, with their components | the same |
| cloudflared | `components/edge/tunnel.yaml`, its credentials copied through `infrared-platform` | none: `tunnel.yaml` holds no objects, and the edge's kustomization does not list it |
| The store `infrared-platform` | admits `envoy-gateway-system`, for cloudflared's credentials | admits it as well, though nothing there copies a token; never `external-dns` |
| The edge's PreSync wait | the store, cert-manager's webhook and the CRDs the edge uses, cert-manager's Issuer's among them | the same |
| The network fence | Envoy admits the operator, cloudflared and vmagent, no one from outside the cluster | the same, and no cloudflared runs |
| The `infrared` Application | `installation.tunnel` | `installation.privateEdge: true` |

Every name the edge serves answers inside the cluster alone: Infrared's
operator dials the Service `edge` for its check of a zone's addresses, and a
person reaches a name by a port-forward, checking the certificate against the
authority's:

```bash
kubectl -n envoy-gateway-system get secret edge-ca -o jsonpath='{.data.ca\.crt}' | base64 -d >edge-ca.crt
kubectl -n envoy-gateway-system port-forward svc/edge 8443:443
curl --cacert edge-ca.crt --resolve <name>:8443:127.0.0.1 https://<name>:8443/
```

Nothing the edge renders reads `infrared-platform-tokens`, so an install with
a private edge needs no Cloudflare token or tunnel credentials there. The
operator hands `.PrivateEdge` on a gateway edge alone, and leaves out of its
data with it what reaches an edge from outside: a tunnel and custom
hostnames, which `hack/render` refuses beside it. Were either there all the
same, the private edge wins and every file renders as without them: no
cloudflared, no tunnel in the `infrared` Application, no Let's Encrypt issuer
and no Gateway API support in cert-manager (`make verify` checks it).

#### Infrared's name kept off the edge

With `.SignInPrivate` (the Installation's `spec.previews.signInPrivate`) on a
gateway edge, `.InfraredHost` is served by the install's own private ingress
(a VPN's proxy, such as darkshiftio/private-access) and not by the edge
(infrared-docs-internal ADR 0090): the Gateway has no listener `infrared-http`
or `infrared-https`, `https-redirect` no parent `infrared-http`, so
external-dns publishes nothing for the name (and deletes a record of it that it
owns), there is no route `infrared` in `.InfraredNamespace`, no cloudflared
route for the name, behind a tunnel or beside one, no name for it on the
certificate `edge` (with `.DomainTokenKey`, no certificate `edge` at all), and
no edge's proof, which the operator then leaves out of its data. `.InfraredHost`
stays the sign-in address: Grafana's `auth_url` and the `infrared` Application,
which carries `installation.previews.signInPrivate: true`, still name it. Keep
the name outside `*.<PlatformDomain>`, whose listener `https` would take a
name one label under it.

#### The headers only Infrared sets

A visit carries two headers that only Infrared may set, so the edge drops a
visitor's own copy of each before routing and any filter. The one
ClientTrafficPolicy `envoy-gateway-system`/`edge` does it, for the Gateway as a
whole, so on every listener, a ListenerSet's included; it is in the Gateway's
wave, 0, never before it (Envoy Gateway writes no status on a policy whose
Gateway is not there yet, and Argo CD would wait on it for ever on a fresh
install), and the edge's PreSync wait asks for its CRD.

| Header | Who sets it | Where it is dropped |
|---|---|---|
| `X-Infrared-Checked` | the sign-in check, on a visit it let in to a zone behind sign-in; the zone's route may answer that visit alone (the Infrared chart's `edge.checkedVisits`) | every gateway edge, a workload cluster's own (`.ZoneEdges`) too |
| `X-Infrared-Edge-Proof` | the edge itself, on Infrared's API's paths ("The edge's proof") | the management cluster's edge, with `.EdgeProofSecret` |

The policy holds these removals alone, its other settings at the listeners'
defaults (Envoy Gateway v1.9.5 sets TLS 1.2 to 1.3 on a TLS listener a policy
reaches, which is Envoy's own default). Envoy Gateway takes one policy for the
Gateway as a whole, and one that names a listener takes that listener over: any
later policy for the edge keeps every removal here. A policy it cannot
translate makes every route on its listeners answer 500.

#### The edge's proof

Behind Cloudflare, infrared-api counts sign-in failures by the address in the
client-address header the install names (`api.clientAddressHeader`,
`CF-Connecting-IP`), and any caller that reaches the UI's nginx or the API
inside the cluster could send that header too. With `.EdgeProofSecret` (the
operator's `INFRARED_EDGE_PROOF_SECRET`, which the Infrared chart sets from
`api.clientAddressProof.enabled`, on a gateway edge with an `.InfraredHost`),
the edge stamps every request it takes for Infrared's API with
`X-Infrared-Edge-Proof`, the value of that Secret's key `credential`, and the
API believes the client-address header only on a request that carries it
(workspace TODO 473, F4; infrared-docs-internal ADR 0066 D2). The API arms the
check on the first request that carries the proof; until then it counts as it
did without one.

| Object | What |
|---|---|
| HTTPRouteFilter `.InfraredNamespace`/`infrared-edge-proof` | Envoy Gateway's credential injection: header `X-Infrared-Edge-Proof`, `overwrite: true`, the value from the Secret `.EdgeProofSecret`'s key `credential`, in the route's namespace. Wave -1, before the route that names it, and `PruneLast=true`, after the route that stops naming it: a rule that names a missing filter answers 500 |
| HTTPRoute `.InfraredNamespace`/`infrared`, first rule | `PathPrefix /api`, `Exact /.well-known/oauth-authorization-server/api/v1/oidc` and `Exact /.well-known/openid-configuration/api/v1/oidc`, the paths the UI's nginx sends to the API and no others, through the filter, to the Service `infrared:80`. `/mcp`, `/.well-known/oauth-protected-resource/` and the extensions' `/ext/` stay on the second rule, `/` as before, and never see the proof. No filter on the first rule may remove the header: a route's own header removal runs after the injection |
| ClientTrafficPolicy `envoy-gateway-system`/`edge` | every gateway edge's own ("The headers only Infrared sets"), with `X-Infrared-Edge-Proof` in its `headers.earlyRequestHeaders.remove` too, which runs before routing and any filter, so a client's own copy never reaches anything |

The edge's PreSync wait asks for the filter's CRD too. The template
renders no Secret and nothing in the `infrared` Application: the operator
makes the Secret in `.InfraredNamespace` before it renders these files (on
every pass of the platform's gitops repo, so a deleted one is back within its
resync), and infrared-api makes it at its start, each with 32 random bytes,
base64url, and neither ever changes a value that is there. Envoy Gateway reads
the Secret again on every change to it, and infrared-api within 15 seconds,
accepting the previous value for 2 minutes after a change.

What to know before turning it on, or off:

- **The Secret.** While it, or its key `credential`, is missing, the rule
  answers 500 on every API path and Envoy Gateway marks the route
  `Accepted=False` (UnsupportedValue), which Argo CD shows as a Degraded
  `edge`; `/` still serves the UI, so sign-in through the edge is down while
  a port-forward still works. It heals once the Secret is back. To rotate the
  proof, replace its value in place, with no trailing newline; never delete
  the Secret.
- **Turning it off.** Turn the chart's value off first: the API restarts
  without the proof, and the operator hydrates the edge without it, the filter
  pruned after the route. Never move the template back to a version without
  the proof while the value is on: the API, once armed, would count every
  visitor by the UI pod's address, and ten failed sign-ins by anyone would
  refuse sign-in to everyone for 15 minutes.
- **Who reaches Envoy.** On a hosted plane behind its tunnel and the fence,
  only cloudflared, the operator and vmagent do; Infrared's name is the
  listener `infrared-https`, which only `.InfraredNamespace` may attach to,
  and a tenant's org cannot reference the Secret (a ReferenceGrant its project
  refuses).

`scripts/edge-proof-check.sh` checks it on an install: the route, the filter,
the policy and the Secret read-only, and on request the probes that prove it
through the edge; and, on a throwaway kind cluster with Envoy Gateway v1.9.2, the
behaviour itself with an echo server standing in for Infrared.

#### How often one visitor may ask

With `.VisitorLimit` (the operator's `INFRARED_EDGE_VISITOR_LIMIT`, which the
Infrared chart sets from `edge.visitorLimit`, on a gateway edge that is not
private) the edge holds one visitor to so many requests a minute: on the
management cluster's edge, and on the edge of each of `.ZoneEdges`. A visitor
is one value of the header `Header`, which the proxy in front of the edge must
set on every request it sends, as Cloudflare sets `CF-Connecting-IP`. A request
without the header is not counted, so whatever reaches the edge another way,
from inside the cluster or over a VPN, is not.

| Object | What |
|---|---|
| BackendTrafficPolicy `envoy-gateway-system`/`edge` | beside the request timeout it holds anyway, Envoy Gateway's local rate limit: `Zones` requests a minute for each value of `Header`, on each route of the Gateway, a zone's ListenerSet's included, in each Envoy |
| BackendTrafficPolicy `envoy-gateway-system`/`edge-infrared` | the same with `Infrared` requests a minute, on the listener `infrared-https` alone, where the edge serves Infrared's own name. A policy that names a listener takes it over from the Gateway's, so this one carries the request timeout too |
| EnvoyProxy `edge` | `filterOrder`: Envoy counts before the sign-in check of a zone behind sign-in, which Envoy Gateway runs first by default, so a request past the limit never reaches Infrared's API |
| `components/zone-edge`'s BackendTrafficPolicy `edge` and EnvoyProxy `edge` | the same on a workload cluster's own edge, with `Zones` |

What to know before turning it on:

- **The figure is a bucket.** A visitor may spend the whole figure at once, and
  gets it back evenly over the minute. Each Envoy counts in its own memory, so
  a visitor whose requests spread over three of them may make up to three times
  the figure, and an Envoy that restarts begins again.
- **Everything counts**: pages, their files and API calls. Set the figures from
  the busiest minute a visitor really has, one browser that opens a heavy page
  or one office behind one address.
- **Count first.** With `Count` nobody is refused, and Envoy's metric
  `envoy_http_local_rate_limit_shadow_mode` counts what would have been.
  Without it, `envoy_http_local_rate_limit_enforced` counts what was.
- **The addresses never counted.** `Spare` is one regular expression for the
  whole of the header's value. The operator writes it from the addresses and
  ranges the install lists.
- **What a refused visitor reads.** 429 with `Retry-After: 60` and "Too many
  requests. Try again in a minute." An app's own 429 goes through as the app
  wrote it: only Envoy's own answer is put in words.
- **A route's own policy wins.** A BackendTrafficPolicy on a route, with no
  `mergeType`, takes the Gateway's place there, limit and timeout alike.

### The stores

With `.Stores` the template runs the platform's own stores, owned once: one
Postgres for every consumer that needs a database and one object store for
every consumer that needs a bucket, both in the namespace `stores`.

| Application | What |
|---|---|
| `cloudnative-pg` | The CloudNativePG operator and its CRDs, in `cnpg-system`. Its webhook CA is its own, so the webhook configurations' `caBundle` is ignored. |
| `postgres` | `components/postgres`: the Cluster `postgres`, one instance (PostgreSQL 18.7 with the standard extensions, pgvector among them, by digest), and a `DatabaseRole` and a `Database` for each consumer: `seaweedfs`, SeaweedFS's filer metadata, and `substrate`, Agent Substrate's records before Substrate 1.0, ready before Substrate is installed; with Agent Substrate, also `substrate_v1`, its 1.0's, with two NOLOGIN roles and a login in each (see "Agent Substrate"). A PreSync hook makes each login role's Secret `postgres-<role>` (its underscores as dashes; `kubernetes.io/basic-auth`, label `cnpg.io/reload`) once and never replaces it; CloudNativePG sets the role's password from it, and the consumer reads the same Secret. |

The Cluster has one volume of 20 GiB, for its data and its WAL together. On
`.Cloud` `linode` its StorageClass is `linode-block-storage-retain`, the Retain
class of Linode's volume driver (CSI 1.1.4), which the cluster brings: the
driver is installed with the nodes, so the template never installs it. Every
Linode volume is a service on the Linode account, which holds a limited
number, so the Cluster and, with `.Forge` `gitea`, Gitea's volume (through the
`infrared` Application's values) are the only things that name a Linode class,
and `make verify` checks it. On any other cloud the volume comes from the
cluster's default StorageClass. A deleted node takes no data with it: the
instance starts again on another node, on the same volume. There is no
disruption budget, which would keep one instance from moving on a drain.

None of the three carries a resources finalizer. Leaving one out, or
turning `.Stores` off, stops managing it but deletes nothing: deleting the
operator's CRDs or the Cluster would delete the data. A person removes them on
purpose. SeaweedFS's data stays on the nodes' disks either way.

To add a consumer: a file in `components/postgres/` with its `DatabaseRole`
(wave 1) and `Database` (wave 2), its role in the PreSync hook's list and in
its Role's `resourceNames`. The consumer reads `postgres-<role>`.

`seaweedfs` (wave 18) is SeaweedFS 4.48 across the nodes: three masters (Raft),
a volume server on each node with its data under `/var/lib/seaweedfs` on the
node's own disk, two filers and two S3 gateways, each pod on a node of its own.
Every file is written to two volume servers (replication `001`), so with
SeaweedFS stopped on any one node every object still reads. Every 17 minutes the
masters' leader copies under-replicated volumes back to two servers
(`volume.fix.replication`), e.g. onto a node that replaced a lost one; there is
no erasure coding, which needs more servers than three nodes give. Then it moves
volumes from the fullest server to the emptiest (`volume.balance`), ten a run at
the most and 50 MB a second, until they are as full as each other to within a
volume: a lost node's copies land on the servers that stayed, and a server with
less than 10% of its disk free takes no new file, so a push fails while the
others have room. The filers
keep every entry in the platform's Postgres (database `seaweedfs`), so they are
stateless. No SeaweedFS object claims a volume, so none is a Linode volume.

On a cluster of one node (`.StoresSingleNode`, the chart's `stores.singleNode`,
which a local install on one machine sets) the same chart runs one master, one
volume server, one filer and one S3 gateway, and writes every file once
(replication `000`, the masters' default): three masters would never form a
Raft quorum there, since the chart's anti-affinity keeps two of them from the
one node, and there is no second server to copy a file to. The one S3 gateway
carries no rule against a second gateway on its node: it is a Deployment,
which rolls by starting the new pod beside the old one (a new set of
identities, or `.StoresSecurity`), and that rule would leave the new pod
Pending on the one node, with the old one serving the old config. A gateway
that still carries the rule rolls once by hand: delete its old pod. The node's disk is
then the only copy, so a lost node loses the buckets, except what the backups
copied outside. The setting is the install's, never derived from the nodes it
sees: a cluster of three rendered while one node had joined would keep
unreplicated stores until its next hydration, and then move SeaweedFS from one
Raft peer to three with every old volume still at `000`. It is off by default,
and changes nothing without the stores.

S3 answers at `http://seaweedfs-s3.stores.svc:8333`. The chart's bucket hook
makes the buckets `ate-snapshots` (Agent Substrate's snapshots) and `registry`
(the registry's images and charts) after each sync, with `weed shell` (under
the stores' own mutual TLS, the PostSync Job `seaweedfs-buckets` instead: see
"The stores' own security"). Each
bucket has an S3 identity that reaches it alone (Read, Write, List and Tagging
on that bucket; no identity is an administrator); with Agent Substrate,
`ate-snapshots` has two, `ate-snapshots` from before Substrate 1.0, kept and
unused, and `ate-snapshots-v1`, its 1.0's (see "Agent Substrate"), in
`components/seaweedfs/identities.yaml`, which holds no key: each key is an
environment variable of the gateway, from the Secret
`seaweedfs-s3-<identity>` (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`) that a
PreSync hook makes once and never replaces. A consumer reads the same Secret.
The hook also waits for the platform's Postgres to answer before the filers
start. A new set of identities changes the gateways' annotation
`infrared.darkshift.io/s3-identities`, so they restart and read it.

### The objects outside the cluster

With `.ObjectStore.Provider` `gcs` the stores are on and their objects are in
two buckets on Google Cloud Storage, which the install's owner makes; nothing
here creates a bucket or a grant. Nothing in the cluster holds a key: each
consumer signs in as its own Kubernetes ServiceAccount (Workload Identity).

| ServiceAccount | `.ObjectStore.Registry` | `.ObjectStore.Media` |
|---|---|---|
| `registry/zot` (the name Zot's chart gives it) | read and write | none |
| `infrared/infrared-api` | list and read | read and write |

- **Zot** uses its driver `gcs`, its repositories under `zot/` in the bucket:
  `gs://<Registry>/zot/<repository>/...`. The root is `/zot` in the stores' org
  layout too, unlike on SeaweedFS: Zot puts `/zot` itself where this driver is
  given no root. `dedupe` stays off, as everywhere. Its garbage collection and
  retention are as before. Its one wait is for the operator's two Secrets.
- **Left out**: SeaweedFS with its identities, its hourly copy, its applier
  (`.StorePaths`, `.StoresMigration`) and its security (`.StoresSecurity`); the
  platform's Postgres; `stores-credentials`; `stores-restore`, and every wait
  for it, since a restore finds the objects where they were; and Agent
  Substrate, whatever the preflight says. Nothing renders in the namespace
  `stores`.
- **CloudNativePG** is left out too, unless `.TenantStores` is on: the tenants'
  store keeps its own gate, and on this cluster it needs the operator.
- **`.MediaStore`** changes nothing: the API reaches its bucket by itself.
- **Backups** go to `.Backup` as before. They hold no dump of Postgres, which
  there is none of, and no copy of the objects: the buckets' own versioning and
  retention are their owner's.

This is for a new install. Nothing here moves the objects of an install that
runs SeaweedFS, and its `seaweedfs` and `postgres` Applications have no
finalizer: turning `.ObjectStore` on there leaves both running and unread.

### The tenants' store

With `.TenantStores` (infrared-docs-internal ADR 0120) the template runs a second Postgres, `tenant-stores/postgres`,
for the databases Products' zones ask for (`delivery.zones[].database`). It is apart from the platform's own
`stores/postgres` on purpose: a tenant's load, a full volume or a fault in it reaches no record of the install.

- **Where.** On this cluster when it runs CloudNativePG (`.Stores`, and `cloudnative-pg` not disabled; with
  `.ObjectStore` it runs there for this store alone): the Application `tenant-stores`, wave 17, in the project `platform`. On each of `.ZoneEdges`' clusters:
  `tenant-stores-<cluster>-cloudnative-pg` (wave 16, CloudNativePG at the version this cluster runs) and
  `tenant-stores-<cluster>` (wave 17), in the project `zone-edges`, which gains the two namespaces and CloudNativePG's
  chart repository. None has the resources finalizer: removing an Application leaves the Cluster and its data.
- **What.** `components/tenant-stores`: the Cluster (one instance, 20 GiB from the default StorageClass, the image the
  platform's Postgres runs) and its NetworkPolicy. The operator makes a `DatabaseRole` and a `Database` of the same
  name for each zone that asks, and the Cluster's `pg_hba` lets a role into the database of its own name alone
  (`sameuser`) and refuses every other sign-in over the network.
- **Who reaches it.** Any namespace labelled as a zone, on 5432 alone; CloudNativePG's operator; vmagent. The policy is
  rendered with the store whether or not the network fence is on. The way out of a zone is the operator's, a
  NetworkPolicy in each zone that asks for a database.
- **Not yet.** No backup of it (ADR 0120's step 2), no second instance, and TLS offered but not required.

### The bucket media

With `.MediaStore` (`both` or `objectStore`, the Infrared chart's
`summaryvideo.store`; infrared-docs-internal ADR 0087 D4) and `.Stores`,
Infrared's API keeps its videos and pictures in SeaweedFS's bucket `media`, at
`<org>/<kind>/<name>`, rather than on its own volume alone:

| What | How |
|---|---|
| The bucket | made with the others: by the chart's bucket hook, or under the stores' own mutual TLS by the PostSync Job `seaweedfs-buckets` |
| The identity `media` | Read, Write, List and Tagging on `media` alone. Its Secret `seaweedfs-s3-media` is made once by the PreSync hook, and the store `infrared-stores` copies its keys into `.InfraredNamespace` as `infrared-media-s3` (wave 2), the only namespace that gets them. Only the API reads them: it serves every file itself, never at a presigned or public URL, since a presenter is a person's likeness; no bucket policy is anonymous |
| The identity `storage-reader` | List on each bucket, nothing else, for the storage views' figures by org; copied the same way as `infrared-storage-reader-s3` |
| The copies | `media` joins the hourly copy to the outside bucket (the identity `backup` reads and lists it) and a restore's copy back (the identity `restore` writes it). A copy outside made before the bucket existed holds none, and a restore skips it |
| The fence | with `.NetworkPolicies`, the stores' fence admits the API's pods (`app.kubernetes.io/part-of: infrared`, `app.kubernetes.io/component: api`) in `.InfraredNamespace` to the S3 gateway, 8333, beside the Storage tab's 8080 and 8888 (below) |

`both` and `objectStore` render the same files: the chart mounts the API's
volume read-write or read-only, and the API copies, verifies and then reads
the bucket. The `infrared` Application does not carry the value: the install's
values file moves `summaryvideo.store` from `volume` to `both`, then to
`objectStore`, and back, and a carried value would win over it. Without the
value, nothing of it renders.

### Backups

With `.Stores` and a `.Backup.Bucket`, the stores are copied to that bucket,
outside the cluster, under `<Bucket>/<prefix>/`, and kept seven days, where
`<prefix>` is `.Backup.Prefix`, or `.ClusterName` when that is empty.
`.Backup.Endpoint` is the S3 endpoint (empty for AWS S3) and `.Backup.Region`
its region. The keys are the platform's: the Secret `infrared-platform-tokens`
keys `backup-access-key-id` and `backup-secret-access-key`
(`.Backup.Credentials`), which the store `infrared-platform` copies into
`stores` (`postgres-backup`, `seaweedfs-backup`); the store's `conditions` then
admit `stores` as well, and `platform-tokens` renders even without a Gateway.

With `.Backup.Provider` `gcs` the bucket is on Google Cloud Storage and there
is no key: the mirror's CronJob runs as a ServiceAccount of its own,
`stores/seaweedfs-backup`, rendered beside it, and the copy back as
`stores/stores-restore`, and the cluster grants each the bucket's role through
Workload Identity (the cluster's root does; nothing in this template names a
Google identity). Both use rclone's own `google cloud storage` backend
(`env_auth`, `bucket_policy_only`, `no_check_bucket`), the ExternalSecret
`seaweedfs-backup` is not rendered, and `.Backup.Endpoint` is
`https://storage.googleapis.com` or empty. The paths below keep their shape.
`.PostgresArchive.Enabled` is refused with `gcs`: Barman's archive writes
through the S3 API with a key. The other providers render as before.

| What | How | Where | Kept |
|---|---|---|---|
| SeaweedFS's buckets `ate-snapshots` and `registry`, and with `.MediaStore` `media` | every hour at 17 past, CronJob `seaweedfs-backup`: rclone 1.76.1 makes `current/<bucket>/` match the bucket, and keeps what that run replaced or deleted under `archive/<run>/<bucket>/`; a mark `runs/<run>.json` says the run finished | `<Bucket>/<prefix>/seaweedfs/` | archives and marks for seven days, by the run's name |
| Postgres's WAL, with `.PostgresArchive.Enabled` | continuously: CloudNativePG's Barman Cloud plugin archives each segment as it is written (the Cluster's plugin, `isWALArchiver`) | `s3://<Bucket>/<prefix>/postgres/` | seven days of point-in-time recovery (`retentionPolicy: 7d` on the ObjectStore `backup`) |
| Postgres's base backup, with `.PostgresArchive.Enabled` | every day at 03:00 UTC, and once at the first sync (ScheduledBackup `postgres-daily`, `method: plugin`) | the same | the same |

`.Copies.Mirror` sets the mirror's schedule and how long its archives and
marks are kept. `.PostgresArchive.Enabled` (`spec.backup.postgres.archive`, off
by default; decided on 2026-10-06) turns Barman's WAL archive on: off, nothing
of Postgres leaves the cluster but the dump in each backup (below), and the
Barman Cloud plugin, its certificates, the ObjectStore `backup`, the
ScheduledBackup and the ExternalSecret `postgres-backup` are not rendered; on,
`.PostgresArchive.Schedule` is the base backup's schedule (six cron fields,
seconds first) and `.PostgresArchive.Retention` the archive's retention. Each
retention is whole days. Empty, each is the default above. `.PostgresServerName`
is the archive's server name, `<server name>` below `postgres/`. Empty archives
under `postgres`, the Cluster's own name.

With `.Copies.Recipients` as well, the install makes a backup every hour: the
Infrared operator's CronJob, not this template, writes one artifact per backup
straight to `<Bucket>/<prefix>/backups/`, `<stamp>.irbackup`, encrypted with
age to the recipients (Infrared's objects, Gitea's dump and a dump of each
consumer database of the platform's Postgres), and its clear manifest
`<stamp>.json`. The template's part:

| What | How |
|---|---|
| The backup's Postgres roles | the backup dumps each consumer database as that database's own role. The store `infrared-stores` copies each role's Secret (`username`, `password`) from `stores` into `.InfraredNamespace` under its own name, today `postgres-substrate` (`components/stores-credentials/backup.yaml`, wave 2, after the store), and its `conditions` then admit that namespace too. The database `seaweedfs` is not dumped: a restore's copy back of the buckets makes the file index again. Nor, yet, is `substrate_v1`, Agent Substrate 1.0's: the operator's backup names the databases it dumps, `substrate` among them, which holds the records from before 1.0 |
| The mirror's mark | each run's mark also names the newest complete backup when the run started, `{"run", "finished", "buckets", "backup"}`: the newest `<stamp>` under `<prefix>/backups/` with both `<stamp>.irbackup` and `<stamp>.json`, the artifact's size the manifest's own `size`; `""` while there is none. The run looks before it copies any bucket, so the buckets in `current/` are never older than the backup a mark names, and a restore pairs a backup with a run that names it or a newer one. The mirror never reads an artifact; the restore checks its sha256 |

No recipient, no backup: an install changes nothing until a person makes the
key.

A copy of every object at every hour would take 168 times the buckets' size,
so the buckets are kept as one mirror and the hourly changes to it. rclone reads
SeaweedFS as the S3 identity `backup`, which may only read and list the
buckets. With the archive, the plugin (chart 0.8.1, `plugin-barman-cloud`
0.15.1 and its sidecar, by digest) is a second chart of `cloudnative-pg`; its
mTLS certificates come from `components/cloudnative-pg`, in waves of their own
ahead of the charts, with the chart's own turned off.

With the archive, a Cluster built again from nothing writes its WAL to the same
prefix, which Barman refuses while an older server's archive is there. So each
install archives under a server name of its own, `.PostgresServerName`, and a
restore under a new one.

### Restore

The Infrared chart restores an install at install time, and the operator hands
the restore to the template as `.Restore`, from the ConfigMap
`infrared/infrared-restore`, while it is in progress. With the stores and a
backup bucket, the template then brings the stores back. The objects are the
operator's; the template does not render them.

| What | How |
|---|---|
| Postgres | the Cluster bootstraps empty, with `initdb`, as on any install, and no archive is recovered: the Infrared chart's restore Job brings each consumer database's records back from the backup's dump, into the empty Postgres, and then marks `postgres` in the ConfigMap `stores/restore-stores`. With an archive, the new Cluster archives under a new `.PostgresServerName` |
| SeaweedFS's file index | nothing to reset: the filers keep it in Postgres, which started empty, so no entry names data that went with the lost nodes, and the copy back makes the index again. (The Job `stores-index-reset` that dropped a recovered index went with the archive's recovery) |
| SeaweedFS's buckets | the Job `stores/stores-restore` waits for the mark `postgres`, then copies each bucket back from `<prefix>/seaweedfs/current/` of the copy outside, as the S3 identity `restore` (Read, Write, List on every bucket, only during a restore), and never overwrites an object that is there. A bucket whose copy lists empty is skipped; a listing that fails (a key, the network, a missing bucket) fails the Job, which runs again, so it never marks a bucket it did not copy |
| The order | the marks in the ConfigMap `stores/restore-stores`, each a UTC time: `point`, then `postgres` by the Infrared chart's restore Job, then `buckets` by `stores-restore`. SeaweedFS's sync waits for `postgres`; Zot's and Agent Substrate's for `buckets`, each in a PreSync hook that reads that ConfigMap alone; the hourly mirror copies nothing and fails until `buckets`, so it never makes the copy outside match empty buckets |
| The end | the operator marks the restore Complete once `buckets` is marked, and stops passing `.Restore`: the next render drops the `stores-restore` Application, the identity `restore` and the waits |

`stores-restore` (wave 18, layer `backups`) holds the one Job. A PreSync hook
in `.InfraredNamespace` first waits for Postgres's Service `postgres-rw` to have
a ready endpoint, which is when Postgres has started. The Job is never deleted
by a timer: Argo CD would make a deleted one again, and run it again.

### The registry

With `.Registry` and `.Stores` the template runs the registry inside the
cluster: Zot v2.1.24 (chart 0.1.125, by digest) in the namespace `registry`,
every layer and manifest in SeaweedFS's bucket `registry`. Its Service
`registry/zot` is a ClusterIP pinned to `.Registry`'s address, on its port, plain
HTTP: each node mirrors that address to it (k3s's `registries.yaml`, written when
the node is made, so the template never sets it), and anything in the cluster
pulls without a login, unless the install pulls by identity (below). Builds name
the registry by that address, never by a name: go-containerregistry, which kpack
and the buildpack lifecycle push with, falls back to plain HTTP only for a
private address.

| Application | What |
|---|---|
| `stores-credentials` (wave 19) | ClusterSecretStore `infrared-stores` (Kubernetes provider), which reads the Secrets the stores keep for their consumers in `stores`, each by name, as the ServiceAccount `stores/stores-credentials-reader`; `conditions` admit `registry`, and with Agent Substrate `ate-system` too, for `seaweedfs-s3-ate-snapshots-v1`, `postgres-substrate-v1-owner-user` and `postgres-substrate-v1-readwrite-user`; with `.Copies.Recipients` and a backup bucket, `.InfraredNamespace` too, for the Postgres roles the backup dumps as (`postgres-substrate`), which its ExternalSecret copies there (wave 2, after the store), and then it renders without `.Registry` as well; with `.MediaStore`, `.InfraredNamespace` too, for Infrared's API's keys to the bucket `media` (`infrared-media-s3`, `infrared-storage-reader-s3`, wave 2), and then it renders without `.Registry` or backups as well. A new consumer adds its Secret to the Role and its namespace to the conditions. It waits, in a PreSync hook in `.InfraredNamespace`, for External Secrets' webhook and SeaweedFS's S3 gateway, and never creates `stores`. |
| `zot` (wave 20) | `components/zot`: the ConfigMap `zot-base`, the ExternalSecret `zot-s3` (the S3 identity `registry`'s keys, from `stores/seaweedfs-s3-registry`) and two waits; and the chart: one replica, `strategy: Recreate`, not root, a read-only root filesystem, and the Service above. |

With `.ObjectStore` the images are in a bucket outside the cluster: there is no `stores-credentials`, no `zot-s3` and no
wait for SeaweedFS, and what this section says of S3 and its keys does not apply (The objects outside the cluster).

Zot's config and its users are split between the template and the operator:

| Object | Written by | What |
|---|---|---|
| ConfigMap `registry/zot-base`, key `config.json` | the template | storage on S3, with no keys (Zot's S3 driver reads `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from its environment, the Secret `zot-s3`), garbage collection and the retention rules (`.RegistryRetention`; by default every hour, a blob an hour after its last use, untagged images after a day, every v-tag and each repository's ten newest tags kept), `compat: ["docker2s2"]` (Paketo's images are Docker schema 2, which Zot otherwise refuses), htpasswd at `/etc/zot-auth/htpasswd` and API keys, and the rules: anyone reads, the user `platform` writes under `platform/`, the user `infrared` reads and deletes anywhere |
| Secret `registry/zot-config`, key `config.json` | the operator | `zot-base` with one rule per organization added under `http.accessControl.repositories` (`<org>/**`, user `<org>`; pulling by identity, its pull user `<org>_pull` reads in each rule of the organization's and does nothing else, and `storage_reader` reads in every rule, `zot-base`'s own and each organization's, and does nothing else), mounted at `/etc/zot` |
| Secret `registry/zot-auth`, key `htpasswd` | the operator | the bcrypt hashes of `infrared`, `platform` and each organization's user, and, pulling by identity, of the users that only read, `platform_reader`, `storage_reader` and each organization's `<org>_pull`, mounted at `/etc/zot-auth` |

Zot rereads both Secrets within seconds of a change, without a restart: its
watch also compares each file's identity, so a Secret volume's swap reaches it.
Nothing rolls the pod when they change. The operator writes them once `zot-base`
and the namespace exist, so the `zot` Application holds its sync twice: a
PreSync hook waits for the store `infrared-stores` and SeaweedFS's S3 gateway,
and a Sync hook at wave -1, after `zot-base` (-3) and the S3 keys (-2), waits for
`zot-config`, `zot-auth` and `zot-s3` before Zot starts (0). A PreSync wait for
the operator's Secrets would never end on a fresh install, because `zot-base` is
applied by the same sync.

Zot's own database, the users' API keys among it, is on the pod's disk: a new pod
reads every repository back from the bucket, so an image outlives every registry
pod and an API key does not. The pods carry `app.kubernetes.io/name: zot`, which
the operator's network rule for publishing steps selects. Removing the `zot`
Application removes Zot and nothing in the bucket.

**Pulls by identity.** With `.RegistryPulls` (the Infrared chart's
`tenancy.registryPulls.enabled`; infrared-docs-internal ADR 0066 D3, workspace
TODO 473) no one reads the registry without a login, so no pod pulls another
org's images. In `zot-base`, `"**"` grants neither anonymous nor default read,
and `platform/**` gives read to every signed-in user: kpack's builder, which
each org's builds run as the org's own user. The operator's rule for each org
reads for others as `"**"` does, so for no one, and only the org's own users
read `<org>/`: its user, which writes there, and its pull user, `<org>_pull`,
which only reads (workspace TODO 789). Beside them reads `storage_reader`, which
the operator names, reading alone, in every rule, `zot-base`'s and each org's,
and never in `adminPolicy`: infrared-api's Storage page lists the whole
registry as it (workspace TODO 790). Agent Substrate's atelet reads nothing
here without a login (the anonymous read of `platform/substrate/` that its test
actors had went with them at Substrate 1.0): on GKE it pulls an actor's image as
the node does.

| Who pulls | With what |
|---|---|
| A zone's pods | The Secret `zot-pull`, the org's pull user `<org>_pull`, which reads under `<org>/` and writes nowhere, so a zone cannot overwrite the org's images, its build cache or its evidence. The operator writes it into each of the org's zone namespaces on this cluster and lists it on the namespace's `default` ServiceAccount: every pod made there without image pull secrets of its own pulls with it, a scaffolded zone's included. A pod that runs as another ServiceAccount, or names its own image pull secrets, lists `zot-pull` itself. Until Zot knows the pull user, `zot-pull` signs in as the org's own user; the operator then rewrites the same Secret in place. |
| A build's pods (`builds-<org>`, `builds`) | The org's push credential, as before: its builder ServiceAccount lists it among its image pull secrets, and it reads `platform/`. |
| Anything that only reads kpack's builder | `kpack/registry-pull`, the user `platform_reader`, which reads `platform/` and writes nowhere. |
| infrared-api's Storage page, which reads every repository's tags, manifests and configs | The Secret `registry-storage-reader` in `.InfraredNamespace`, `kubernetes.io/basic-auth`, of the user `storage_reader`, which reads every repository and writes nowhere. The operator writes it once Zot reads as that user; without it the API reads with no login. |
| A publishing step | Its API key, the org's user, as before. Its agent holds no credential, so it reads nothing from the registry. |
| atelet | Nothing here: Substrate 1.0 runs no image from this registry yet. |
| The operator | `infrared`, which reads and deletes anywhere. |

The nodes' mirror stays as it is: the kubelet hands each pull its pod's
credential, and the registry answers an anonymous request with a challenge.
Turning it on, the operator writes the zones' credentials at once, while
`zot-base` still reads for anyone; turning it off, it keeps them until
`zot-base` reads for anyone again.

Three checks run against a cluster, never from CI:

```bash
scripts/registry-check.sh <context> <org>    # D1, D2: <org> pushes only under <org>/, a copy outlives Zot's pod, and the admin's delete of it leaves the source's blobs
scripts/registry-build-check.sh <context>    # D3: kpack pushes a whole build to the registry's address over plain HTTP, and a node runs it by digest
scripts/registry-pulls-check.sh <context> <org> <another org>    # ADR 0066 D3: no anonymous read, each org reads only its own, each zone pulls only its org's images, zot-pull and kpack/registry-pull push nowhere, and the API's storage_reader reads the admin's catalog and pushes nowhere
```

Each reads the registry as `infrared` when it refuses anonymous reads.

### The stores' org layout

With `.StoresOrgLayout` (the Installation's `status.storage.layout` `org`;
infrared-docs-internal ADR 0087 D2, D3) every store keeps an org's files under
`<store>/<org>/<kind>/`. The template renders the registry's part of it, with
`.Stores` and `.Registry`:

| What | Before the layout | In the layout |
|---|---|---|
| Zot's root | `/zot` in the bucket `registry`, which Zot's S3 store writes twice: `/buckets/registry/zot/zot/<repository>/` | the bucket's root, `/buckets/registry/<repository>/`: `zot-base`'s S3 driver names no `rootdirectory` |
| A repository's name | `<org>/<product>`, and what a run publishes under it | `<org>/<kind>/<name>`, the kind `images`, `charts`, `artifacts` or `evidence`: the operator names them, and its rule for each org writes only there |
| The builder | `platform/kpack-builder` | `platform/images/kpack-builder` |
| Substrate's images in the registry | `platform/substrate/<name>` | `platform/images/substrate/<name>` |

The render follows the files, never the chart's value: the operator sets the
layout only once a migration has moved every repository. While it moves them,
`.RegistryPaused` stops Zot (`replicaCount: 0`, the only change), so no Zot
process reads or writes the bucket; the stores' applier, the CronJob
`stores/seaweedfs-paths` the operator starts a Job from, copies each
repository to its new name, verifies the copy and only then deletes the old
one, never a move in place (see "The stores' applier"). The layout then
renders the new
root, which Zot reads only when it starts: the pod annotation
`infrared.darkshift.io/storage-root: s3://registry/` rolls the pod whenever the
root changes, either way. Turning the chart's `stores.orgLayout.enabled` off
moves every repository back the same way, and the render back after it.

Agent Substrate 1.0 has no test actors, and its snapshots go under one
cluster-wide location, `s3://ate-snapshots/v1/` (see "Agent Substrate"), not
under `platform/`. The test actors of the Substrate before it, `counter-v1`
and `sandbox-v1` (in the layout `-v2`), were records in that Substrate's
database; their snapshots stay where they are in `ate-snapshots`
(`platform/counter-v1/`, `platform/sandbox-v1/`, and what a move copied to
`platform/snapshots/`), unused, and no Substrate restores them.

`scripts/registry-check.sh` follows the layout the Installation reports: the
copy goes to `<org>/images/registry-check`, and the default source is
`platform/images/substrate/counter`.

### The stores' applier

With `.Stores` and `.StorePaths` (the Infrared chart's `stores.policies.enabled`)
or `.StoresMigration` (a migration between the stores' layouts runs), the
template renders the stores' applier (infrared-docs-internal ADR 0087 D5 to
D7, D10): the CronJob `stores/seaweedfs-paths`
(`components/seaweedfs/paths.yaml`), which carries out the two contracts the
operator holds, format 1 (its `internal/controller/storage_policies.go` and
`storage_moves.go`). The operator starts a Job from it whenever either wants
something (`seaweedfs-paths-<hash>`, `seaweedfs-moves-<want>`) and waits for
it by name; it also runs daily at 03:17 UTC, putting back a rule changed by
hand, except while a migration runs (`.StoresMigration`: `suspend: true`), so
that only the operator's Jobs run while files move. `concurrencyPolicy:
Forbid`, `backoffLimit: 0`: a failed run is a result the operator reads.

| Contract | What a run does |
|---|---|
| `stores/infrared-store-paths` (`format`, `hash`, `rules`, `purge`, `pruneLogDays`) | Refuses it unless the hash is its keys' and every line is an org's kind, a deleted org's media or snapshots, or the platform's other files. Each rule not exactly as wanted at its prefix is deleted, then written whole (`fs.configure` merges into a rule, and an empty TTL never clears one); a rule as wanted is left alone. The rules it wrote before (`-applied`'s `rules`) and no longer wanted are deleted, and no other rule. Each purge prefix is removed (`fs.rm -r`), a deliberate deletion, and looked up to be gone. `/topics/.system/log/<day>/` older than `pruneLogDays` is pruned. Then the sweep deletes the registry's stale upload sessions (below). Then `stores/infrared-store-paths-applied`: `format`, `hash`, `at`, `result`, `message`, the `rules` it holds, the prefixes `purged`, and the sweep's `staleUploads`. |
| `stores/infrared-store-moves` (the journal) | When its `wantHash` hashes its `id`, `seq` and `want`, and has no outcome: each want in turn (`measure`, `copy <n>`, `delete <n>`, `vacuum`; for the registry's move with Zot serving all along but for a window, `measure delta`, `precopy <n>`, `final <n>`, `unmark <n>`, `mark <n>`, `retire <n>` and `discard <n> [own]`, which the CronJob names in its annotation `infrared.darkshift.io/store-moves-wants`), each step a line of `state.<n>`, then the `outcome`. `scripts/store-paths.sh` says what each want does. |

Every move is a copy, a verification and only then a deletion, never a move
in place (no `fs.mv`, no rename): nothing is deleted before its copy is
verified at its new path (the owner, 2026-11-17).

- **copy** records `copying`, read back, before the first file. Each of the
  source's files the destination lacks is copied as new data, S3 CopyObject
  with `If-None-Match: *`, which writes new chunks and never over a file; a
  destination file of the same size and SHA-256 keeps its data; one that
  differs is never written over (`mismatch`). Each copy then takes its
  source's modification time, which Zot takes as the push time, through the
  filer (`StreamMutateEntry`, the entry as it is, its chunks untouched, only
  the time changed). `copied` counts the source's files the destination holds.
- **verify**, right after: the same files on both sides, each of the same
  size, SHA-256, bytes read and time, every `blobs/sha256/<hex>` of SHA-256
  `<hex>`, and every one of the source's files compared: `verified` with the
  counts and the listing's digest, else `mismatch`.
- **delete** takes a move whose last step of this migration is `verified`, as
  the journal reads at that moment, and whose copy still holds every file left
  at the source at the same size and time (a repository's, as many files and
  bytes as were verified); it removes the source's files one by one, then its
  own folders if empty (`fs.rm` without `-r`, which the filer refuses for a
  folder that holds anything). Else `failed`, and nothing is removed.
- **measure** counts each move's files at its source and destination, the
  free space (the least, over the volume servers, of a server's free disk less
  a tenth of its disk, times the servers, over the bucket's copies), and the
  repositories found below `from`; a registry move whose source holds stale
  upload sessions (below) has a line `stale <n> <files> <bytes>` after its
  `entry`, which leaves them out at either side, and one that holds none has
  no such line.
  **vacuum** compacts the bucket's volumes with a tenth or more deleted.

A repository's own files are those directly in its folder and every file
under its `blobs/`, `.uploads/` and `.sync/`; any other folder is another
repository's. The journal may carry `scope: tree`, an addition to format 1 that
an operator from before it never writes: a move then owns every file below its
folder, and its destination may hold others' files, which it leaves alone and
does not count. That was the `-v1` test actors' snapshots, copied to
`platform/snapshots/` (moves `counter-v1/atespaces` and `sandbox-v1/atespaces`
to `atespaces`, from `/buckets/ate-snapshots/platform/` to
`/buckets/ate-snapshots/platform/snapshots/`). Agent Substrate 1.0 overtook
that move: its new install leaves those snapshots, and the records that named
them, where they are, unused (see "Agent Substrate").

A stale upload session is a file directly in a registry repository's
`.uploads/` modified more than `STALE_UPLOADS` seconds before the run began:
a day, unless the container's environment sets another positive whole
number (anything else stops the run before it does anything). Zot v2.1.21 on
S3 commits a session there before it checks the blob's digest and moves it,
and leaves it when that fails; its GC cannot delete one (on S3 its `Cancel`
only aborts a multipart upload), and nothing expires them (workspace TODO
729: 41 of them, 21 GB, at the home, kept a move from holding). A session
still in progress is an S3 multipart upload, which SeaweedFS stages in the
bucket's own `.uploads/` at its root, never in a repository's: nothing here
touches it.

- **A registry move leaves them where they are**, at its source and its
  destination alike: they are none of its own files, and no step counts,
  copies, verifies, compares or deletes one. `measure`'s `entry` leaves them
  out of both sides' counts, and its delta out of the delta; `final`'s
  `copied` and `verified` lines count and list the rest; `retire` deletes the
  rest of a source, whose folder stays while they remain; `discard`, with
  `own` too, leaves them. A destination that holds only stale sessions counts
  as empty, so a move back is not refused for those a move left at its old
  paths. A young session is copied and verified as any other file. No step's
  line gains a field.
- **The sweep deletes them.** The path rules' run (daily, and on a change,
  with `stores.policies.enabled`) deletes every stale session in the bucket
  `registry`, in either layout (`zot/zot/<repository>/.uploads/` before the
  org layout, `<org>/<kind>/<name>/.uploads/` in it, a nested repository's and
  what `retire` left of one too), file by file with `fs.rm` (never `-r`), each
  looked up to be gone and logged with its path, bytes and time. Never the
  bucket's own `.uploads/`, a file outside a repository's `.uploads/` or in a
  folder below it, or a session younger than the threshold. A run that
  carries a migration's want leaves the sweep to the next run without one, so
  it never lengthens a step or Zot's window; the move's steps ignore stale
  sessions, so a sweep between them fails none. In
  `stores/infrared-store-paths-applied`, `staleUploads` is
  `<at> deleted|failed <files> <bytes> [why]`, what the sweep deleted: a
  sweep that fails says so there and in the log, and never changes the path
  rules' `result`.

Two containers, each with one kind of credential, meet in an `emptyDir`:

| Container | Holds | Does |
|---|---|---|
| `journal`, a sidecar (an init container that restarts) | the pod's only Kubernetes token, for the Role `seaweedfs-paths`: get `infrared-store-paths`; get and patch `infrared-store-paths-applied` and `infrared-store-moves`, by name | reads the three ConfigMaps at the start, then writes the applier's own keys and no other: each write carries the `resourceVersion` it read and is read back, and one on a journal whose `id` changed is refused (stale), which stops the run |
| `weed` | SeaweedFS's `weed` (copied from its pinned image) and grpcurl, in `alpine/k8s` for `jq` and `curl`; the S3 keys of the identities `registry` and `ate-snapshots`; under mutual TLS the security config, the CA's certificate and the client certificate that the Job `seaweedfs-buckets` mounts; no token | the work: `weed shell`, the filer's and master's gRPC (TLS or plain as the stores run), S3 to the gateway, signed with curl's `--aws-sigv4` |

Both run in `stores`, inside the stores' fence, which admits the namespace's
own pods to every server: the applier needs no new door. Under
`.StoresSecurity` it never uses the filer's HTTP, whose tokens it holds no key
for.

Every `curl` call gives up on a connection not made in 10 seconds, the name's
lookup included, and on a call still running at its time limit: a minute for
a volume server's `/status`; for an S3 read or copy, a minute and a second
more for each MiB of the file, so a large blob is not cut off (an hour for a
size it cannot read). A call that times out fails as any failed call does:
the move's step records `failed`, nothing is copied over or deleted, and the
next run takes it up again.

`scripts/store-applier-test.sh` runs the two scripts as the template renders
them against a pretend SeaweedFS and API (`scripts/testdata/store-applier`):
the path rules, the refusals, and every step of a migration, among them that
a destination file that differs is never written over, that a copy that
fails or does not match leaves the source and is never deleted, that a stopped
run resumes, that a call that stalls times out and fails its step and the next
run resumes, that a delete whose copy changed since its verification deletes
nothing, that a journal another migration took stops the run, and that a
move leaves stale upload sessions where they are, at a source or a
destination, while the sweep deletes them and nothing else, between a
migration's steps too. `make verify` runs it. A real SeaweedFS is the proof
on kind (P2).

### Agent Substrate

With `.Stores`, `.Registry` and `.SubstrateCapable` together the template runs
Agent Substrate 1.1, the agent runtime: actors in gVisor sandboxes on warm
worker pods, suspended to SeaweedFS and resumed on demand. Four Applications,
each labelled `infrared.darkshift.io/layer: agent-runtime`, in the waves 20 to
23:

| Wave | Application | What |
|---|---|---|
| 20 | `substrate-crds` | WorkerPool and SandboxConfig at `ate.dev/v1`, and the ValidatingAdmissionPolicy every SandboxConfig passes. A PreSync hook first retires any CRD of Substrate's still at `ate.dev/v1alpha1` (below). No resources finalizer: removing it leaves them. It makes `ate-system` when it is missing, for its hook, and leaves the namespace's labels to `substrate`. |
| 21 | `substrate-podcert` | The pod-certificate controller, in `podcertificate-controller-system` (Pod Security baseline): it signs each component's short-lived certificate through the cluster's `certificates.k8s.io/v1beta1` and publishes their trust bundles. A PreSync hook makes its three CAs. |
| 22 | `substrate` | The control plane, in `ate-system` (privileged): the API (two replicas) with its `objectstore-plugin` sidecar, the identity provider `ate-idp-server` (two replicas), the controller, atelet with its sidecar on every node but those with a taint it does not tolerate (it tolerates `ate.dev/sandboxClass` and GKE's `cloud.google.com/compute-class`), the router and the egress gateway, and the NetworkPolicies on the API and the router. A PreSync hook makes the actor-identity and egress CA pools, writes the API's authentication settings and waits for what the control plane needs; a Sync hook makes the Postgres grants before the API starts. |
| 23 | `substrate-actors` | The namespace of the platform's worker pools, `ate-workers` (privileged), with its wait. No WorkerPool runs there yet: the agents' pool comes with its own setting. |

The manifests are upstream's at the release in `scripts/substrate-images.json`
(its tag and the commit it names), vendored by `scripts/vendor-substrate.sh`
with every image upstream's own, published for the release
(`ghcr.io/agent-substrate/substrate/<image>:<tag>`, linux/amd64 and
linux/arm64), by digest: Darkshift builds none of them. Each component's
kustomization patches them: the namespaces are Argo CD's (`CreateNamespace`,
with their Pod Security label), the snapshots' S3 settings are on the two
`objectstore-plugin` sidecars, the callers below are named, atelet's image
settings are below, and with an `.ImagePullSecret` every pod pulls with it.
Left out: upstream's `atenet-router-monitoring.yaml`, a GKE Managed Prometheus
PodMonitoring; its OTLP settings, which name GKE's collector (here the
endpoint is empty, which Substrate reads as no collector); its
`ate-system-networkpolicies.yaml`, whose place ours take; its bundled Postgres;
and its Kubernetes Secrets credential provider, so the egress gateway injects
no credential: the vendoring drops the marker `#ATE_EGRESS_INJECT_FLAGS` as
`ate-setup` does for `--credential-provider '{"enabled":false}'`, and a rule
that would inject one is refused.

| What | Where |
|---|---|
| Records | The database `substrate_v1` on the platform's Postgres (`components/postgres/substrate-v1.yaml`), schema `substrate`, made as upstream's Postgres guide asks of a database an install provides: the NOLOGIN role `substrate_v1_owner` owns the database and the schema and runs the migrations, the NOLOGIN role `substrate_v1_readwrite` runs every other query, and a login in each, `substrate_v1_owner_user` and `substrate_v1_readwrite_user` (NOINHERIT: the API takes the role with `SET ROLE`), whose passwords are `stores/postgres-substrate-v1-owner-user` and `-readwrite-user`. The two DSNs (`sslmode=require`) and the schema are the Secret `ate-system/ate-api-server-secret-envvars`, made by an ExternalSecret through `infrared-stores`; the roles, the issuer and the snapshot location the ConfigMap `ate-api-server-envvars`. The hook `substrate-grants` makes the grants. The database `substrate` and the role `substrate`, which Substrate before 1.0 used, stay, untouched and unused. The operator's backup still dumps `substrate`, not yet `substrate_v1`. |
| Snapshots | One cluster-wide location, `s3://ate-snapshots/v1` (`--snapshot-location`): an atespace's snapshots go under `v1/atespaces/<atespace>/`. No template names a location of its own, which at 1.0 is a preview feature (`PerTemplateSnapshotLocation`), not turned on. The `objectstore-plugin` sidecars of the API and atelet read and write it as the S3 identity `ate-snapshots-v1` (Read, Write, List and Tagging on the bucket `ate-snapshots`; `stores/seaweedfs-s3-ate-snapshots-v1`, copied to `ate-system/ate-s3-credentials-v1` through `infrared-stores`), path-style at `http://seaweedfs-s3.stores.svc:8333`; the API itself and atelet refuse to start with any storage setting. The identity `ate-snapshots` and every object from before 1.0 stay, unused. |
| Substrate's images | upstream's, `ghcr.io/agent-substrate/substrate`, by tag and digest; with `.SubstrateRegistry`, that registry path instead, by the same tags and digests: the kustomizations of `substrate` and `substrate-podcert` rename them (kustomize `images`), so that path must hold each of them before an install moves to new pins. On GKE the nodes pull from Artifact Registry as their own service account. With an `.ImagePullSecret`, the store `infrared-platform` copies that Secret into `podcertificate-controller-system`, `ate-system` and `ate-workers`, and every Substrate pod pulls with it. atelet fetches gVisor from Google's public bucket, by the version and checksum upstream's `gvisor-default` names; every version before 20261207.3 is `Disabled`, for that release's security fixes. A change of version restarts no worker: a running actor keeps the version it started on, and the next starts on the new one. |
| Actor images | atelet pulls them itself. On `.Cloud` `gcp` (GKE's nodes) it uses the node's own image credential provider, upstream's GKE host paths and flags, so it pulls as the node's service account, from Artifact Registry say; elsewhere those flags and host paths go and it pulls anonymously. With `--localhost-registry-replacement=<Registry>` an image named on `localhost` (or a loopback address) is pulled from the registry inside the cluster instead, over plain HTTP. Its image cache is `/var/lib/ate/image-cache-v1` (`--image-cache-dir`): atelet 1.0 refuses the cache an install before it left at `/var/lib/ate/image-cache` (layout version 1, where 1.0 reads 3) and does not start, so that one is left as it is. |
| Callers | The API's one bootstrap owner, always a global owner (`--authz-bootstrap-owners`), is Infrared's operator: `system:serviceaccount:<.InfraredNamespace>:infrared-operator`, the chart's operator ServiceAccount, as its token names it. No access policy is written here. The router serves TLS alone, the Service's port 443 (to 8443, HTTPS) and 8444 (CONNECT over TLS), and admits only a client whose pod certificate from the pod-identity signer carries a SPIFFE ID on its allowlist (`--ingress-allowed-spiffe-ids`): `spiffe://cluster.local/ns/<.InfraredNamespace>/sa/infrared-operator`, the operator's, once the chart projects it one. A request names its actor in the header `ate-target-actor: <atespace>/<actor>` and reaches the actor's port 80; another port is a `CONNECT` to `<host>:<port>` on 8444. |
| Actors' identity | `ate-idp-server`, the Service `idp` (`https://idp.ate-system.svc`), serves the keys of `actor-id-jwt-pool-v1`, which the API signs actors' JWTs with as that issuer. |
| Egress | One gateway; an actor reaches only what its EgressPolicy names. For an `https` rule it terminates TLS with a certificate it mints per server name from `egress-mitm-ca-pool`; the controller publishes that CA's root as the ClusterTrustBundle `egress-mitm.ate.dev:mitm:primary-bundle`, which an actor trusts through a `systemInfo` volume's `trustBundle` naming `egress-mitm.ate.dev` (with `system-roots.ate.dev` for everything else). It never dials loopback, link-local or the clouds' metadata servers, by name or by address, whatever a policy names, `*` included: 403 `egress gateway does not connect to loopback, link-local or metadata addresses`. It does not refuse a private address: a rule for `*` still opens its port on Services and pods. |

A fix upstream ships in a later patch release as settings alone can be taken
before the release: `.fixes` in `scripts/substrate-images.json` names the
upstream file, that release's tag and its commit, and the vendoring takes that
one file from there, refusing one that differs from the pinned release's in
anything but its ConfigMaps. None is taken now. The gateway's pod carries its
settings' checksum (`infrared.darkshift.io/egress-settings`), so a change to
them starts a new gateway beside the old one, which closes the connections it
still holds as it stops. Since 1.1 its Envoy no longer shows its settings
(`/config_dump` answers 403), so the checksum on the running pod says which it
started with.

The hooks do what Substrate's installer (`ate-setup`) does by hand, and each is
safe to run again:

| Hook | What it does |
|---|---|
| `substrate-crds-retire` (PreSync, in `substrate-crds`) | Deletes each of the three CRDs of Substrate before 1.0 that exists and does not serve `ate.dev/v1`, with every object of its kind, and waits until it is gone; the sync then applies the v1 CRDs. A CRD that serves v1 it leaves alone, so it acts once, on an install before Substrate 1.0, whose WorkerPool, SandboxConfig and workers it deletes: forward only. |
| `substrate-podcert-prepare` (PreSync) | The CA pools `service-dns-ca-pool`, `pod-identity-ca-pool` and `postgres-ca-pool` in `podcertificate-controller-system`, made once. The third signs only the bundled Postgres's logins, which this install never asks for, but the controller does not start without it. |
| `substrate-prepare` (PreSync) | The pools `actor-id-jwt-pool-v1` (ES256), `actor-id-ca-pool-v1` (an ECDSA P-256 CA), `actor-id-ca-certs-v1` (its root alone) and `egress-mitm-ca-pool` (an ECDSA P-256 CA), made once; the ConfigMap `ate-api-authentication`, strictly parsed at 1.0: one JWT provider, the cluster's ServiceAccount tokens for the audience `api.ate-system.svc`, the issuer read from the cluster's discovery document; then waits for Substrate's CRDs at `ate.dev/v1`, the three trust bundles, the Postgres, SeaweedFS's S3 gateway and the stores. |
| `substrate-grants` (Sync, wave -1) | After the DSNs (wave -2) and before the API (wave 0): signs in as `substrate_v1_owner_user`, takes `substrate_v1_owner`, and closes the schema `substrate` to PUBLIC, opens it to `substrate_v1_readwrite`, and gives that role the owner's default privileges on tables, sequences, routines and types, and the same on what exists. It waits first for CloudNativePG to make the login, the database and the schema. |
| `substrate-actors-wait` (PreSync) | Waits for the WorkerPool CRD at `ate.dev/v1`, the API, the router and Zot to answer. |

The CAs are made with OpenSSL, in memory in the hook's own pod, in the formats
Substrate's `localca` and `localjwtauthority` read, each root valid 365 days
and never replaced: the pod-certificate controller's three are Ed25519, the
actor-identity and egress CAs ECDSA P-256, as upstream makes them since 1.0.
Each CA Secret is labelled `infrared.darkshift.io/substrate-ca=true` and
carries its root's expiry in the annotation `infrared.darkshift.io/not-after`,
which the hooks print at each sync. Nothing rotates them yet; read the dates
with:

```bash
kubectl --context <cluster> get secrets -A -l infrared.darkshift.io/substrate-ca=true \
  -o custom-columns='NAMESPACE:.metadata.namespace,NAME:.metadata.name,NOT_AFTER:.metadata.annotations.infrared\.darkshift\.io/not-after'
```

**Only Infrared's operator reaches Substrate.** Substrate 1.0 checks every
caller: its API authenticates a ServiceAccount token for its audience or a pod
certificate, and allows a call only to its bootstrap owner, a principal an
access policy names, or a component with its system role; its router admits
only the client its allowlist names. Both name the operator alone. Beside
those checks, two NetworkPolicies admit, to the API's port 443, Infrared's
operator (namespace `.InfraredNamespace`, pods `app.kubernetes.io/name=infrared`
and `app.kubernetes.io/component=operator`), Substrate's atelet, router,
egress gateway and controller, and pods in `ate-system` labelled
`infrared.darkshift.io/substrate-client=true` (the checks below); to the
router's ports 8443 and 8444, the operator and those pods; and to port 9090 of
both, the namespace `monitoring`. Nothing else: no organization's namespace, no
zone, no worker pod. An actor's own traffic leaves its sandbox only through
the egress gateway, which refuses every destination its EgressPolicy does not
name.

**Substrate's test actors are gone.** Substrate 1.0 publishes no demo images,
and the counter and sandbox actors served only the checks of the Substrate
before it. `substrate-test-actors` in `.Disabled` changes nothing any more; the
`infrared` Application still carries the chart's `substrate.testActors: true`
when the name is absent, so adoption keeps the setting (see "The install's
settings").

**An install before Substrate 1.0 moves by a new install.** Upstream supports
no move from 0.x, and 1.0 cannot read the database 0.x wrote, so moving an
install's pin to this template is a new install of Substrate beside the old
one's stored things, which stay, unused, and are never deleted here: the
database and role `substrate`, the S3 identity `ate-snapshots` and every object
in `ate-snapshots` (the test actors' snapshots among them), the pools
`actor-id-jwt-pool`, `actor-id-ca-pool` and `actor-id-ca-certs`, the images
under `platform/substrate/` in the registry, each node's label
`ate.dev/substrate-version`, and atelet's image cache on each node,
`/var/lib/ate/image-cache` (1.0 caches in `image-cache-v1`, and cannot read
the old one). What the move deletes is configuration rendered
from git, nothing stored: the hook `substrate-crds-retire` deletes the three
`ate.dev/v1alpha1` CRDs with the WorkerPool `platform`, its workers and the
SandboxConfig; and Argo CD prunes what left git, the version-suffixed atelet
DaemonSet, the CronJob `substrate-node-labels` and its RBAC, the copies of the
old S3 keys (`ate-system/ate-s3-credentials`) and of the pull secret in
`registry`, and the test actors' ConfigMap and hooks. Atespaces, templates,
actors and access policies at 1.0 are records in `substrate_v1` and start
empty. Before an install with `.SubstrateRegistry` moves, copy each image of
the new pins there by digest.

**An install at Substrate 1.0 moves to 1.1 with its pin, while no step runs.**
Upstream's order is the pod-certificate controller, atelet, the workers, the
API (whose first new pod moves `substrate_v1`'s schema, forward only), the CRDs
with the controller, then the gateways. Argo CD moves the four Applications at
once, so for some minutes parts meet that upstream does not support together: a
worker newer than its atelet, an API newer than a worker. A step started then
can fail and run again. So before the pin moves: copy each image of the new
pins where `.SubstrateRegistry` is set, copy the database `substrate_v1` (the
operator's backup leaves it out), and wait until no step runs. The agents'
workers restart up to twice, since 1.1 changes their pod too, and Argo CD prunes the
CRD CSIDriverConfig, which 1.1 no longer has. The way back is the earlier pin:
1.0 reads the moved schema, and nothing older does.

Three checks run against a cluster, never from CI, from the place the policy
admits:

```bash
scripts/substrate-serve-check.sh <context>   # the control plane serves: every workload ready, the trust bundles published, the identity provider's keys, and the API answering, and authorizing, a caller
scripts/substrate-fence-check.sh <context>   # the API refuses a caller with no token and one that is no owner, the router a client not on its allowlist, and neither answers an organization's namespace or ate-workers
scripts/substrate-actor-check.sh <context>   # with the WorkerPool agents: an actor keeps the runner's secrets from the container beside it
```

The actor check is the gate before any real credential enters an actor
(infrared-docs-internal ADR 0089 D4). From a Job in Infrared's namespace that
runs as the operator's ServiceAccount with the operator's pod certificate, it
makes an atespace of its own and an actor of two containers on the WorkerPool
`agents`: the runner in its one-shot serve mode with `--dry-run` (its own files
as the step's repo) and a canary in its environment, and a self-test container
beside it from the same image, as the same user
(`scripts/substrate-actor-check-selftest.js`). Both start as the operator
starts an actor's containers, through `scripts/substrate-actor-launch.sh`: the
CNB launcher without its exec.d, since gVisor's sandbox mounts no cgroup
filesystem and the Paketo node-engine buildpack's exec.d `0-optimize-memory`
reads the memory limit from it. It starts one step through the
router with a dummy credential, polls it to its end, and passes when the step
was taken and answered DRY-RUN; the self-test saw none of the runner's
processes, no other process's environment or memory, and got 409 for a second
step and 401 for a poll without the step's token or with another; egress
reached the one host the actor's policy names and not another; and the dummy
credential is in neither the template nor Substrate's database. A self-test that
sees the runner's processes means the containers share a PID namespace: no org
goes on actors. Everything it made is deleted unless `KEEP=1`.

The atespaces, the templates and every actor are records in Substrate's
database: removing `substrate-actors` leaves them. Within 1.x, upstream moves
an install one minor release at a time (its version skew policy): vendor each
release in turn. The API's and the identity provider's two replicas aside, the
router, the egress gateway, the controller and the pod-certificate controller
are one pod each.

### The agents' WorkerPool

With `.AgentPool` (the chart's `runner.actors` on, infrared-docs-internal ADR 0089) and Agent Substrate,
`substrate-actors` renders the WorkerPool `agents` in `ate-workers` (`workers.yaml`): `.AgentPool.Workers` warm
gVisor workers of upstream's `ateworker-gvisor`, by the digest `scripts/substrate-images.json` pins, from
`.SubstrateRegistry` (so it is one of the images to copy there). Infrared's operator makes a template for each
AgentRole that runs a step as an actor, which selects this pool by its label `infrared.darkshift.io/worker-pool:
agents`, and an actor for each step's attempt. Each worker is sized for one step's actor and a little more, so it runs
one step at a time, and asks for a quarter of that, as a runner Job's pod asks for a part of its limit. The workers run
on the nodes of the runner placement (`.AgentPool.NodeSelector`, `.AgentPool.Tolerations`), and atelet's DaemonSet
gets the same tolerations beside upstream's, so it runs there too. With `.ImagePullSecret`, the workers run as the
ServiceAccount `agents-worker`, which lists the pull secret `pull-secrets.yaml` copies into `ate-workers`: a WorkerPool
cannot name one, and a worker's identity is its pod's, whatever its ServiceAccount. Without `.AgentPool`, nothing of
this renders and atelet keeps upstream's tolerations alone.

Warm workers cost what they keep up: on a node pool that scales to zero, at least one node stays up while the pool
names any worker.

With `.AgentPool.MaxWorkers` above 0 (the chart's `runner.actors.maxWorkers`), the pool is elastic: Infrared's operator
sets its replicas from the agent steps that hold or wait for an actor, from `.AgentPool.MinWorkers` to
`.AgentPool.MaxWorkers`, through the WorkerPool's `scale` subresource, so the node pool scales with the steps, down to
none. A WorkerPool's replicas are required, so the template still renders them, at `.AgentPool.Workers`, the pool's
size until the operator first sets it; the Application `substrate-actors` then ignores `/spec/replicas` of the
WorkerPool `agents` and respects that on a sync (`ignoreDifferences`, `RespectIgnoreDifferences=true`), and the
operator sizes the pool only while the live Application says so, so it never fights a template from before. The
operator removes only a worker that holds no actor, drained in Substrate first, and every worker pod carries
`cluster-autoscaler.kubernetes.io/safe-to-evict: "false"`, so the cluster autoscaler never stops a step to pack its
nodes; a node goes once the operator has removed its workers. Turning a pool elastic changes its pod template once,
which restarts its workers: do it while no step runs. With `MaxWorkers` at 0 the pool renders as before, its replicas
Argo CD's.

### The code index

With the code index's pin in `.Images` (key `code-index`) and `.ImageRegistry`
set, the template runs Infrared's code index: Zoekt and the code service in one
pod, in the namespace `code-index` (Pod Security restricted), behind
infrared-api's code endpoints. The Infrared chart hands that pin to the operator
only with its value `codeIndex.enabled`, so the code index is off unless the
install turns it on, and without the pin every file of it renders to comments
only. The `code-index` Application is wave 41, right after Infrared (40), in
the layer `infrared`.

| Object | What |
|---|---|
| Deployment `code-index` | One replica, replaced and never rolled (strategy `Recreate`), from `<ImageRegistry>/infrared-codeindex:<tag>@<digest>`. Two containers of that image, both not root on a read-only filesystem: the code service on 8080 and `zoekt-webserver` on the pod's loopback address. Ready once the first wave is indexed; `progressDeadlineSeconds` is an hour, so the first index never reads as stuck |
| Service `code-index` | `http://code-index.code-index.svc:8080`, the address infrared-api calls by default |
| NetworkPolicy `code-index` | Admits only infrared-api's pods (namespace `.InfraredNamespace`, `app.kubernetes.io/name: infrared`, `app.kubernetes.io/component: api`), on 8080. The code service has no authentication of its own |
| Its cache | An `emptyDir` of up to 40Gi: the mirrors and the shards, rebuilt from upstream whenever the pod starts, and never backed up |
| ExternalSecrets `code-index-settings` and `code-index-credentials` (wave -1) and the hook `code-index-wait` (PreSync) | Its record and its credential, copied from the install's Secret `infrared-platform-tokens` through the store `infrared-platform`, which then admits `code-index`, after a wait for that store (below) |
| ConfigMap `code-index-sources` (mounted, not rendered here) | The install's knowledge sources, which the operator renders from its KnowledgeSources, mounted at `/etc/code-index/sources` (`CODEINDEX_SOURCES`) and merged into the record. Absent until the first source, so the mount is optional |
| ExternalSecret `<ImagePullSecret>` (wave -1) | With an `.ImagePullSecret`: its image is private, so it pulls with a copy of the install's pull secret through the same store |

Its settings are the install's, never this repo's, because they name a stack.
The Infrared chart writes them into the install's Secret
`infrared-platform-tokens` (`codeIndex.knowledge`, and the GitHub App in
`platformTokens`), and the two ExternalSecrets copy them into `code-index`:

| Key in `infrared-platform-tokens` | Copied to | Mounted at |
|---|---|---|
| `code-index-knowledge-url`, `code-index-knowledge-ref` | Secret `code-index-settings`, keys `knowledge-url` and `knowledge-ref`: the knowledge repository the record is read from, and its ref | `/etc/code-index/settings` (`CODEINDEX_SETTINGS`) |
| `code-index-github-app-id`, `code-index-github-app-installation-id`, `code-index-github-app-private-key` | Secret `code-index-credentials`, keys `github-app-id`, `github-app-installation-id` and `github-app-private-key`: the GitHub App it mints read-only installation tokens from for private repositories | `/etc/code-index/credentials` (`CODEINDEX_CREDENTIALS`) |

With the code index on, the chart always writes all five keys; without an App
the App's three are empty, which the code index reads as no credential (public
repositories only).

Beside the App, an install may give the code index a token of its own, and the
mirrors to read repositories from with it: the Secret
`code-index-git-credentials` in `code-index`, which the template never makes or
copies, so an install makes it with its own gitops, from wherever it keeps
secrets. Its keys `git-host`, `git-username`, `git-password` and `git-mirrors`
are mounted with the App's at `/etc/code-index/credentials`, and nothing else
of it, so it can never stand in for the App: an install whose repositories have
pull mirrors in its own Gitea reads them there, and each keeps its own URL
everywhere the code index shows one (infrared-codeindex's README, Mirrors).
Without the Secret the mount holds the App alone, as before.

Every mount is optional, and so is the ConfigMap's: the
pod starts without them and says at `/readyz` what it lacks. A change to the
install's Secret arrives
within the hour (`refreshInterval`), and the code index reads its record again
every hour and its credential at every use, so neither needs a restart. The
`infrared` Application carries `codeIndex: {enabled: true, image: ...}` while
the pin is there, so adoption keeps the code index on, and
`platformTokens.existingSecret: infrared-platform-tokens`, so Argo CD's render
of the chart never makes that Secret again, even with the record in the org's
values file (see "The install's settings"). Removing the Application, or naming
`code-index` in `.Disabled`, removes the code index and nothing else.

### The API's cache

With `.Valkey` (the operator's `INFRARED_CACHE_VALKEY`, the Infrared chart's
`cache.valkey.enabled`; infrared-docs-internal ADR 0122) the template runs
Valkey, the Linux Foundation's BSD-licensed fork of Redis, as Infrared's API's
shared cache: one place every replica of the API reads and writes, so an entry
is worked out once and a change that busts it reaches every replica. It is a
cache and nothing more: the CRDs stay the store of record, so an entry lost is
worked out again, and removing the Application loses nothing. The `valkey`
Application is wave 41, beside the code index, in the layer `infrared`, in the
namespace `infrared-cache` (Pod Security restricted).

| Object | What |
|---|---|
| Deployment `valkey` | One replica, replaced and never rolled (strategy `Recreate`): two pods side by side would be two caches, and a bust written to one would miss the other. `docker.io/valkey/valkey:9.2.2-alpine` by digest, as the image's own user (999), on a read-only filesystem, every capability dropped. `--save ''` and `--appendonly no`: nothing on a disk, and its working directory is on the read-only root, so a `SAVE` fails rather than fill a disk; a restart starts empty. `--maxmemory 256mb` with `--maxmemory-policy allkeys-lru`: a full cache makes room for a write by evicting the least recently used key. Requests 50m and 320Mi, limit 384Mi, which leaves Valkey's own overhead room above `maxmemory`. No disruption budget: one replica cannot move while one protects it |
| Its password | The PreSync hook `valkey-prepare` (alpine/k8s) makes the Secret `valkey-auth` (key `password`, 48 letters and digits) once, if it is absent, and never replaces it. The container reads it from a read-only mount and writes `requirepass` into a file in memory that only its user reads, which it passes to `valkey-server`: the password is never on the command line, in the environment or on a disk. To change it, delete the Secret; the next sync makes a new one, which Valkey reads at its next start, and the API at its next connection, within five minutes, with no restart |
| Service `valkey` | `valkey.infrared-cache.svc:6379`, the address the API is given |
| NetworkPolicy `valkey` | Every pod in `infrared-cache` takes a connection from infrared-api's pods alone (namespace `.InfraredNamespace`, `app.kubernetes.io/component: api`, `app.kubernetes.io/part-of: infrared`: labels the chart gives the API's pods whatever its `nameOverride` names them), on 6379 alone. Rendered with Valkey whether or not the network fence is on |
| NetworkPolicy `valkey-egress` | Valkey's pod opens no connection: no replica, no cluster bus, no name to resolve, DNS included. The hook is not Valkey's pod, and still reaches the Kubernetes API |
| ClusterSecretStore `infrared-cache` and ExternalSecret `infrared-valkey` | The store reads `valkey-auth`, and only it, as `valkey-credentials-reader`, for `.InfraredNamespace` alone (`conditions`); the ExternalSecret copies its key `password` into `.InfraredNamespace` as `infrared-valkey`, the Secret the Infrared chart's `cache.valkey` values hand the API. Store in wave 1, copy in wave 2, after the hook has waited for External Secrets' webhook |

No metrics yet: Valkey serves none without an exporter beside it, so vmagent
scrapes nothing in `infrared-cache`. The `infrared` Application does not carry
`cache.valkey.enabled`: the install's values file turns it on and off, as it
does `summaryvideo.store`, and a carried value would win over it. Off, every
file of it renders to comments only, as before.

### Metrics with the stores

The `victoria-metrics-k8s-stack` Application runs VictoriaMetrics' single node
(VMSingle), with 30 days' retention, on a 10Gi claim of the default class. With
`.Stores` the cluster is several servers, each with its own disk, and is built
to lose one: SeaweedFS keeps every file on two of them. There, on k3s, the
default class, `local-path`, would keep VMSingle's claim on one server's disk,
and once that server is lost the pod stays Pending until a person deletes the
claim. So on k3s with the stores VMSingle keeps its data on the pod's own disk
instead, an `emptyDir` of up to 10Gi:

- `storage.resources.requests.storage: "0"`: the VictoriaMetrics operator
  (v0.75.2, over the chart's v0.75.0) makes no claim for a request of no space. A `null`
  would not do: an apply of the Application deletes a key set to null, and the
  chart's own 20Gi claim would come back.
- `volumes: [{name: data, emptyDir: {sizeLimit: 10Gi}}]`: the operator mounts
  the volume named `data` where VictoriaMetrics keeps its data.

The metrics start empty after a node loss or a pod restart, and a pod that
outgrows 10Gi is evicted and starts empty. Grafana, vmagent and Alertmanager
keep nothing on a claim either. Without the stores VMSingle keeps its claim, as
before: on one k3s server, whose disk is the cluster's own, the claim keeps 30
days of metrics across pod restarts, and on EKS the default class is a volume
that follows the pod within its zone. A cluster with the stores hydrated from an
older template keeps its old claim, which nothing uses once VMSingle has moved:
the operator never deletes it, so a person does
(`kubectl -n monitoring delete pvc vmsingle-victoria-metrics-k8s-stack`).

### The metrics store's size

`.MetricsStorage` (the Infrared chart's `operator.metricsStorage`,
infrared-docs-internal ADR 0075) is the size of the install's own metrics
store: VMSingle's claim on every branch that has one, and on k3s with the
stores the `emptyDir`'s `sizeLimit`. Empty is `10Gi`, so an install that sets
nothing renders the files it rendered before (on Google Cloud the comment
beside the claim says why the size is the install's). 10Gi proved too small for
the home: VictoriaMetrics keeps each month in a partition of its own and drops
it only after the next month, so with 30 days' retention up to two months sit
on disk.

A claim grows in place where its storage class allows expansion, and never
shrinks: the VictoriaMetrics operator refuses a
size below the claim's ("cannot decrease PVC size") and the VMSingle reads
`failed` until the size is the claim's again or larger. So a claim grown by
hand is described here by setting `.MetricsStorage` to at least its size, and
`.MetricsStorage` is never lowered. On k3s with the stores the `emptyDir` is
the node's own disk, and a pod that outgrows its limit is evicted and starts
empty, whatever the size.

### The metrics' nightly copy

On Google Cloud (`.Cloud` `gcp`) with the backup bucket on Google Cloud Storage
(`.Backup.Provider` `gcs` and a `.Backup.Bucket`), the metrics are also copied
outside the cluster every night, since the claim's disk is deleted with the
claim and with the cluster. The metrics stack's values carry three objects in
`monitoring`, all named `metrics-backup`:

- a CronJob, at 02:40 UTC (clear of the mirror at 17 past and Postgres's base
  backup at 03:00), that asks VMSingle for a snapshot
  (`/snapshot/create`), copies it with `vmbackup` (VictoriaMetrics' open-source
  backup tool, at VMSingle's own version, by digest) and deletes the snapshot.
  It mounts VMSingle's claim read-only, so it runs on VMSingle's node (pod
  affinity: the disk is ReadWriteOnce);
- its ServiceAccount, which writes as itself: the cluster grants it the
  bucket's role through Workload Identity, as it does the mirror's (nothing here
  names a Google identity);
- a VMRule: `MetricsBackupStale` when the last successful copy is over a day
  old for two hours, `MetricsBackupNeverRan` when none has succeeded for 26 hours.

| What | Where | Kept |
|---|---|---|
| the newest night, uploading only the parts that changed | `<Bucket>/<prefix>/metrics/latest/` | until the next night |
| that night again, copied inside Google Cloud Storage from `latest/` | `<Bucket>/<prefix>/metrics/<day>/`, `mon` to `sun` | a week: each day's copy is replaced on the same day next week |

A copy is complete when its `backup_complete.ignore` is there. A restore is
`vmrestore -src=gcs://<Bucket>/<prefix>/metrics/latest` (or a day) into an empty
data directory, with VMSingle stopped. Elsewhere nothing of this renders.

### The telemetry plane

Every install is a platform of one telemetry plane (infrared-docs-internal ADR
0044; every install writes, ADR 0069): its series carry the label `platform`,
and the Fleet and installs dashboards (the ConfigMaps
`infrared-fleet-dashboard` and `infrared-installs-dashboard`, beside the metrics
stack's chart; see "The dashboards") group by it. Three shapes of install feed
it.

- **With the metrics stack,** vmagent sets `cluster` and `platform` on every
  series it scrapes: `cluster` to `.ClusterName`, and `platform` to
  `.Telemetry.Platform` when the Installation's telemetry is set (the name the
  install registered under, `install-<id>`, ADR 0069 T2) and to `.ClusterName`
  otherwise (`infrared-cp-google` for hosted), as a Mac's stack writes them.
  The scrape of Infrared's own metrics ports (a VMServiceScrape for every
  Service port named `metrics` in `.InfraredNamespace`) sets `honorLabels`,
  because infrared-api labels `infrared_telemetry_writes_total` with the
  platform that wrote, and vmagent would otherwise rename that label
  `exported_platform` and set `platform` to this install's name. Any other
  scraped series that has a `platform` label is renamed so (the kubelet's
  `kubernetes_build_info`, `linux/amd64`).
- **With the metrics stack and `.Telemetry.URL`** (an install that registered
  with the plane, ADR 0069 T8), the stack's own vmagent gains a second remote
  write beside VMSingle's (`vmagent.additionalRemoteWrites`): to that URL,
  with the bearer token from the Secret `monitoring/telemetry-token`, key
  `token`, which `ir install`'s registration, `ir telemetry connect` or
  Settings writes and this repo never holds (the VictoriaMetrics operator
  waits for it), and a disk buffer of up to 800 MiB for that URL alone on the
  pod's own disk (`maxDiskUsage`; a pod restart loses what is buffered). Its
  own write series (`vmagent_remotewrite_*`) name each URL rather than
  `1:secret-url` (`remoteWriteSettings.showURL`), since a URL carries no
  secret (the token is a header): the API's `GET /v1/telemetry` reads the
  plane's last accepted write by it. It writes to the plane once every 15 s
  (`remoteWriteSettings.flushInterval`, from the URL's one queue), not once a
  second from each of the node's CPUs, vmagent's defaults: each write is a
  request through the plane's public edge. The interval is vmagent's one for
  every URL, so VMSingle has its samples up to 15 s later too, within the 30 s
  a query leaves out; it keeps four queues. Its
  write relabeling (`inlineUrlRelabelConfig`) keeps exactly the telemetry
  component's keep list and nothing of the rest this vmagent scrapes: it
  marks a series to keep, then keeps the marked alone. Marked are
  the named `infrared_*` series listed on `docs/operate/telemetry.md`
  (no `infrared_.*` wildcard); for the jobs `infrared`, `infrared-operator` and
  `infrared-api` alone, `controller_runtime_reconcile_total`,
  `controller_runtime_reconcile_errors_total`,
  `controller_runtime_reconcile_time_seconds.*`, `workqueue_depth`,
  `workqueue_adds_total`, `process_resident_memory_bytes`,
  `process_cpu_seconds_total`, `go_memstats_heap_inuse_bytes` and
  `go_goroutines` (every Go component of the stack exports the same
  families); `up`, `scrape_samples_scraped` and `scrape_duration_seconds` of
  every target; for the job `vmagent-.*` alone, `vmagent_remotewrite_*`,
  `vm_persistentqueue_*`, `vmagent_rows_inserted_total`,
  `vm_rows_inserted_total`, `vm_app_version` and
  `process_resident_memory_bytes`; and `container_memory_working_set_bytes`
  and `container_cpu_usage_seconds_total` for `ir-org-*` namespaces with a
  container name. Then the marker goes, the container series lose `id`, `name`
  and `image`, and `user.email`, `user.id` and `organization.id` (both
  spellings) never leave, as from a Mac's stack. No hourly series cap on this
  vmagent: vmagent's is global and would cap VMSingle's own path; the plane's
  VMSingle caps what it takes (see "VMSingle's limits"). Without a URL
  nothing of this renders, and the stack is the one of the first shape, byte
  for byte but for the platform label (`make verify` proves it).
- **Without it, and with `.Telemetry.URL` and `.Telemetry.Platform`,** the
  `telemetry` Application (wave 30, layer `observability`) runs one vmagent in
  `monitoring` that remote-writes everything to that URL as that platform,
  with the bearer token from the Secret `telemetry-token`, which this repo
  never holds, and a disk buffer; its own write series name the URL
  (`-remoteWrite.showURL`). It writes once every 15 s, from one queue
  (`-remoteWrite.flushInterval`, `-remoteWrite.queues`). It scrapes Infrared's
  metrics ports every 30 s and keeps the series the Fleet dashboard names and a
  few beside them (the operator's reconcile and workqueue totals, process
  memory and CPU, Infrared's own `infrared_` series), not the rest of
  controller-runtime's, the Go runtime's or the process registry, which were
  most of a Mac's 4,100 series; the kubelet's cAdvisor series for `ir-org-*`
  pods every 10 s, so that a runner Job of a few seconds shows; and itself
  every 30 s, keeping its write path's health. `make verify` checks that every
  series the dashboard names for those jobs is kept. It also takes
  OpenTelemetry metrics from a person's Claude Code sessions and the localred
  app, and drops `user.email`, `user.id` and `organization.id` from them.

### Grafana's sign-in through Infrared

With `.OIDC`, `.GrafanaURL` and `.InfraredHost` all set, Grafana signs people
in through Infrared, the OpenID Connect provider of the install's own tools
(infrared-docs-internal ADR 0053), which signs them in as it does itself,
Google first. With any of them unset, Grafana keeps its local `admin` alone, as
before. The `victoria-metrics-k8s-stack` Application's `grafana` values gain:

| Setting | Value |
|---|---|
| `grafana.ini` `server.root_url` | `<GrafanaURL>/` |
| `auth.disable_login_form` | `true`: no one signs in with a password, only through Infrared (workspace TODO 794). The local `admin` stays for the sidecars `grafana-sc-dashboard` and `grafana-sc-datasources`, which call Grafana's reload API on localhost as it (`REQ_USERNAME` and `REQ_PASSWORD` from the Secret `grafana-admin`), so `[auth.basic]` stays on. Break glass is that admin's basic auth on the API, or a values change that shows the form again; taking its password away needs those sidecars on a ServiceAccount token first |
| `auth.login_maximum_lifetime_duration` | `12h`, as long as Infrared's own session |
| `auth.generic_oauth` | `enabled`, `name: Infrared`, `client_id: grafana`, `auto_login`, `allow_sign_up`, `use_pkce`, `use_refresh_token`, scopes `openid email profile offline_access` |
| `auth_url` | `https://<InfraredHost>/api/v1/oidc/authorize`, where the browser goes |
| `token_url`, `api_url`, `jwk_set_url` | `http://infrared-api.<InfraredNamespace>.svc.cluster.local:8080/v1/oidc/token`, `.../userinfo` and `.../jwks`: Grafana's own calls stay in the cluster |
| `validate_id_token` | `true`, against those keys |
| `login_attribute_path`, `email_attribute_path`, `name_attribute_path` | `preferred_username`, `email`, `name` |
| `role_attribute_path` | `infrared_platform_role`, the person's role in the platform org: `platform-admin` is `GrafanaAdmin` (Admin and server admin, with `allow_assign_grafana_admin`), `org-admin` `Admin`, `member` `Editor`, `viewer` `Viewer`; with `role_attribute_strict` anyone else is refused, and `skip_org_role_sync: false` sets the role at each sign-in |
| `envValueFrom` | `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET` from the Secret `infrared-oidc-grafana`, key `client-secret`, in `monitoring` |

infrared-api writes that Secret and never returns its value; this repo never
holds it, and it stays out of `grafana.ini`, which the grafana chart renders into
a ConfigMap and refuses secrets in (`assertNoLeakedSecrets`). The reference is
not optional: Grafana waits for the API to write the Secret. Nothing in these
values holds `{{`, since the grafana chart passes `grafana.ini`'s strings through
`tpl`.

### Argo CD's sign-in through Infrared

With `.OIDC`, `.ArgoCDURL` and `.InfraredHost` all set, Argo CD signs people in
through Infrared, the OpenID Connect provider of the install's own tools
(infrared-docs-internal ADR 0053, workspace TODO 364), which signs them in as it
does itself, Google first. With any of them unset, Argo CD keeps its local
`admin` alone, and every file renders as before. The `argocd` Application's
`spec.source.kustomize.patches` gain two strategic-merge patches, after the
network fence's when it is on, in one list:

| ConfigMap | Key | Value |
|---|---|---|
| `argocd-cm` | `url` | `<ArgoCDURL>`; Argo CD's redirect URI is `<ArgoCDURL>/auth/callback` |
| `argocd-cm` | `oidc.config` | `name: Infrared`, `issuer: https://<InfraredHost>/api/v1/oidc`, `clientID: argocd`, `clientSecret: $infrared-oidc-argocd:client-secret`, `requestedScopes: ["openid", "profile", "email", "offline_access"]`, `enablePKCEAuthentication: true`, `refreshTokenThreshold: 5m` |
| `argocd-rbac-cm` | `policy.csv` | `g, platform-admin, role:admin`: the group `platform-admin` is Argo CD's admin |
| `argocd-rbac-cm` | `policy.default` | `""`: no one else holds a role |
| `argocd-rbac-cm` | `scopes` | `"[groups]"`: the claim Argo CD matches the policy's groups against |

- **The client's secret.** infrared-api writes the Secret
  `argocd/infrared-oidc-argocd`, key `client-secret`, labelled
  `app.kubernetes.io/part-of: argocd` so that Argo CD reads it, and never
  returns its value; this repo holds only the reference. Until the Secret is
  there, Argo CD keeps the reference as written and only the sign-in fails.
- **Infrared's state.** Argo CD fetches the issuer's discovery at the first
  sign-in, never at start, and the operator's bootstrap applies
  `components/argocd` without these patches: Argo CD starts and syncs whatever
  Infrared's state is.
- **Sessions.** Argo CD sends PKCE, and refreshes a session in the last five
  minutes of Infrared's 15-minute ID token.
- **Break glass.** The local `admin` stays: the patches never set
  `admin.enabled`, and never `dex.config`; Argo CD talks to Infrared directly.
- **An Argo CD bump.** Each patch names its ConfigMap and no `target`, so if a
  vendored Argo CD no longer ships `argocd-cm` or `argocd-rbac-cm`, the sync
  fails rather than patching nothing (`make verify` checks it). Argo CD's repo
  server appends an Application's patches to the kustomization's own, after
  `components/argocd`'s, and does not substitute variables in them, so the `$`
  of the secret's reference reaches `argocd-cm` as written.

### Grafana's own metrics

Grafana serves its own operational figures (`grafana_*`, and Go's and the
process's) at `/metrics` on its Service's port. Wherever the
`victoria-metrics-k8s-stack` Application runs, at every stage of the metrics'
door, that path answers only with basic auth, and vmagent scrapes it with the
credential (workspace TODO 794). Before, it answered anyone who reached Grafana,
the Kubernetes API's proxy included: at the home, `kubectl get --raw
/api/v1/namespaces/monitoring/services/victoria-metrics-k8s-stack-grafana:80/proxy/metrics`
returned about 3,500 `grafana_` lines.

The same PreSync hook, `grafana-metrics-prepare`, also makes Grafana's local
admin Secret `monitoring/grafana-admin` once in the cluster, and
`grafana.admin.existingSecret: grafana-admin` points the chart at it (workspace
TODO 1553). Without an existing Secret, `helm template` under Argo CD rendered a
fresh random password into `Secret/victoria-metrics-k8s-stack-grafana` and a new
`checksum/secret` pod annotation on every render, rotating the break-glass
password and restarting Grafana whenever Argo CD drew the chart afresh.

| Part | What it does |
|---|---|
| The Secret `monitoring/grafana-admin` | `Opaque`: `admin-user` `admin`, `admin-password` 48 random letters and digits. `grafana-metrics-prepare` makes it before every sync if it is absent, and never replaces or prints it. `grafana.admin.existingSecret: grafana-admin` omits the chart's own `Secret` and `checksum/secret` pod annotation, and gives `grafana` (`GF_SECURITY_ADMIN_USER`, `GF_SECURITY_ADMIN_PASSWORD`) and its two sidecars `grafana-sc-dashboard` and `grafana-sc-datasources` (`REQ_USERNAME`, `REQ_PASSWORD`) the same Secret |
| The Secret `monitoring/grafana-metrics` | `kubernetes.io/basic-auth`: `username` `vmagent`, `password` 48 random letters and digits. The Application's PreSync hook `grafana-metrics-prepare` (alpine/k8s by digest, with a Role that may get `grafana-admin` and `grafana-metrics` and create Secrets in `monitoring`) makes it before every sync if it is absent, and never replaces or prints it |
| Grafana | `envValueFrom`: `GF_METRICS_BASIC_AUTH_USERNAME` and `GF_METRICS_BASIC_AUTH_PASSWORD` from `grafana-metrics`'s `username` and `password`, Grafana's `[metrics]` `basic_auth_username` and `basic_auth_password`. Not optional: Grafana waits for the Secret. A request for `/metrics` without them is answered 401 |
| vmagent | the chart's VMServiceScrape `victoria-metrics-k8s-stack-grafana` (`grafana.vmScrape`): the chart's one endpoint, the Service's port, with `basicAuth` from `grafana-metrics`, which the VictoriaMetrics operator reads in `monitoring` and writes into vmagent's configuration. The target's job stays `victoria-metrics-k8s-stack-grafana` |

Both passwords are made in the cluster, as the stores' hooks make theirs. A
value made by the render (Helm's `randAlphaNum` or `lookup`) would change at
every render under Argo CD. The VictoriaMetrics operator generates a password
only for a VMUser a VMAuth selects, and the VMAuth comes only with
`.MetricsAuth`. External Secrets' generators would need External Secrets, which
`.Disabled` may leave out where this stack runs.

A sync runs the hook first, so both Secrets are there before Grafana's pod or
vmagent's scrape names them. The template version that brings `grafana-admin`
restarts Grafana once, whose admin Secret reference and pod annotations change;
after that, re-rendering the chart under Argo CD leaves Grafana's pod as it was.
Until both Grafana and vmagent have moved on a credential change, a scrape or
two of Grafana can be refused; the chart's `TargetDown` waits 10 minutes.
Grafana's figures stay in the metrics store, under that job, for anyone who
reads the store.

To rotate either password, delete its Secret, sync the Application (its hook
makes a new one), and restart Grafana
(`kubectl -n monitoring rollout restart deployment victoria-metrics-k8s-stack-grafana`).
For `grafana-metrics`, the VictoriaMetrics operator writes the new password into
vmagent's configuration when it next reconciles the VMAgent, within about a
minute. `scripts/metrics-auth-check.sh` (see "The metrics' door") checks
`/metrics` on a running install: Grafana's `/metrics` answers 401 without the
credential, from its probe pod and through the Kubernetes API's proxy, and its
target is up.

### An install's own alerts

Every alert without an org's route is the install's own (infrared-docs-internal
ADR 0069 T9; workspace TODO 429): the chart's Kubernetes rules, the metrics'
nightly copy's, and Infrared's API, operator and store. The metrics stack's
Alertmanager gets a root configuration (`alertmanager.config`, which the chart
writes into the Secret `vmalertmanager-victoria-metrics-k8s-stack`, its
`configSecret`) whose default receiver is `infrared-platform`: a webhook to
`http://infrared-api.<InfraredNamespace>.svc:8080/v1/webhooks/alertmanager/_platform`,
`send_resolved`, with the bearer token read from the file
`/etc/vm/secrets/infrared-alert-webhook/token`, the Secret
`monitoring/infrared-alert-webhook` (key `token`) that infrared-operator writes
as it writes each org's, mounted through `alertmanager.spec.secrets` the way
VMAlertmanager mounts every Secret it is given (the pod waits for it); grouped
by `alertname` and `severity`, `group_wait` 30s, `group_interval` 5m,
`repeat_interval` 4h. The API opens an Incident on the platform org's own
Product (the chart's `observability.platformProduct`), or an install-wide one
where the install holds none. Each org's alerts, its Products', keep their own
route: the VMAlertmanagerConfig `infrared-incidents` the operator writes in the
org's namespace, which the VictoriaMetrics operator merges in after the routes
here with a matcher on that namespace, so an alert that matches it never reaches
the root's receiver. The API opens an Incident there for an alert with
`infrared_product` alone, so an alert about an org's own namespace
(`ir-org-<org>`) and no Product, such as one of Infrared's own Jobs for the org,
has a route to `infrared-platform` before it; until workspace TODO 1494 it was
dropped unseen. Before this the chart's default sent everything unrouted to a
blackhole.

Every rule reads this install's own series alone, the chart's and the
template's, whatever other installs' series its store holds. vmalert sends a
rule group's `params` with each of its queries, and VMSingle holds every series a
query reads to `extra_filters`: this install's platform, none (most recorded
series), or one with a slash (the kubelet's `kubernetes_build_info` names an
operating system and architecture there). The chart's groups get it from
`defaultRules.group.spec.params`; a VMRule of the template's sets it on each of its
groups, and `scripts/verify.sh` fails without it. A rule that has to read another
install's series, such as one of the telemetry plane's own, belongs in a VMRule of
that install's, without the filter.

The rules are the VMRule `monitoring/infrared-platform`, each on this install's
own platform label (on the plane VMSingle holds every install's series), with
`severity` and `infrared_platform: "true"` and never `infrared_product`; the
metrics' copy's `MetricsBackupStale` and `MetricsBackupNeverRan` carry
`infrared_platform` too:

| Alert | When | Severity |
|---|---|---|
| `InfraredAPIDown` | `up` of the job `infrared-api` (the scrape `infrared-metrics`) is 0 or absent for 10 minutes, past a release's rolling restart | critical |
| `InfraredAPIMemoryHigh` | the API's memory (the kubelet's `container_memory_working_set_bytes` of the container `api`) came over 80% of its limit at any moment of the last five minutes, and for an hour after the last such moment | warning |
| `InfraredAPIForgeErrors` | the API has answered 502 to an operation that reads or writes the forge (the org's issues and their comments, its repositories, and the gitops files of its teams and offices) in every five minutes of 15: the API's `infrared_api_requests_total{status="502"}`, by `op` | warning |
| `InfraredOperatorDown` | the same as `InfraredAPIDown`, for the job `infrared-operator` | critical |
| `InfraredOperatorReconcileErrors` | the operator's `controller_runtime_reconcile_total{result="error"}` has grown in every 20 minutes of an hour, by controller: one object that keeps failing, which is tried again every 16 minutes and 40 seconds at the longest, is enough (workspace TODO 1348) | warning |
| `InfraredMetricsStoreDown` | `up` of this install's VMSingle's own scrape (the job `vmsingle-victoria-metrics-k8s-stack`, alone: another VMSingle beside it, such as the home's telemetry store, alerts on its own) is 0 or absent for 3 minutes | critical |
| `InfraredConformanceRunStuck` | a conformance run still going (Pending, Running or Deleting) is more than 30 minutes past its suite's time limit, counted from its start: the operator's `infrared_conformance_run_overdue_seconds` over 1800, by `suite` and `template`, at once | warning |
| `InfraredTemplateConformanceStale` | no conformance run of a template its suite names has passed in 36 hours: `time()` less the operator's `infrared_conformance_last_passed_timestamp_seconds` over 36 hours, by `suite` and `template`, at once, for every suite but `installs` and `install-*`, and for none that is suspended (the operator's `infrared_conformance_suspended`) | warning |
| `InfraredInstallConformanceFailed` | the last run of the suite `installs` (install conformance, infrared-docs-internal ADR 0100: an install backed up, its cluster lost, restored onto another), or of a smaller one of it (`install-*`), failed: the operator's `infrared_conformance_last_result` is 0, by `suite` and `template`, at once, until a run passes | warning |
| `InfraredInstallConformanceStale` | no run of the suite `installs` has passed in 60 hours, since it runs every other day, or none of a smaller one (`install-*`) in eight days, since one with a schedule runs weekly: as `InfraredTemplateConformanceStale`, over those times, and not while the last run failed, which `InfraredInstallConformanceFailed` says | warning |
| `InfraredGrypeCopyStale` | the newest copy of Grype's vulnerability database in the install's registry is more than 36 hours old: `time()` less the operator's `infrared_security_evidence_grype_db_built_timestamp_seconds`, in hours, over 36, by `repository`, at once | warning |
| `InfraredGrypeCopyMissing` | the copy is on (the operator's `infrared_security_evidence_grype_copy_enabled` is 1) but the operator has read no copy since it started (no `infrared_security_evidence_grype_db_built_timestamp_seconds`), for 30 minutes | warning |
| `InfraredStoresDiskLow` | a SeaweedFS volume server's disk has less than 15% free for 10 minutes (the kubelet's `kubelet_volume_stats_available_bytes` over `kubelet_volume_stats_capacity_bytes`, by `persistentvolumeclaim`): at 10% it takes no new file. On Google Cloud alone, where the data is a claim | warning |
| `InfraredStoresDisksUneven` | the emptiest of them has had over 25 points more of its disk free than the fullest for 12 hours: the masters' `volume.balance` does not get through | warning |
| `InfraredCertificateNotRenewed` | a certificate is more than a day past the day cert-manager should have renewed it (`certmanager_certificate_renewal_timestamp_seconds`, the scrape `cert-manager`), by `issuer_name`, at once. Not where cert-manager is among the disabled components | warning |
| `InfraredModelKeyRefused` | Anthropic refused a model call of one of the install's own orgs (`secret!=""`), or of one that reaches Claude through the install's federation (`provider="anthropic-federated"`), and no agent step of that org on that same `secret` has succeeded since, by `org` and `secret`, at once: the operator's `infrared_model_calls_total` with the error `invalid_request_error` (a key out of credit, or over a spend limit), `authentication_error`, `permission_error` or `billing_error`, against `infrared_step_attempts_total{outcome="succeeded"}` | critical |
| `InfraredDailyAuditFailed` | a step of the AgentWorkflow `daily-audit` failed in the last 25 hours, by `org`, at once: the operator's `infrared_step_attempts_total` with the outcome `failed` or `dead_lettered`. Not of an org that signed itself up, and not where Anthropic refused an audit's model call, which is the alert above | warning |
| `InfraredWorkflowStopped` | one or more AgentWorkflows of an org stopped themselves on a Product (or as a whole), by `org`, at once: the operator's `infrared_workflow_tripped`, which is 1 for each `product` (empty when unscoped) whose circuit breaker holds the workflow, for too many runs in a day or too many failures in a row. Not of an org that signed itself up; its value is how many workflows | warning |
| `InfraredApplicationsNotAtRest` | one or more of the install's own Argo CD Applications have not come to rest for 55 of the last 60 minutes, all of them in one alert: `argocd_app_info` (the scrape `argocd`) with a `sync_status` other than `Synced`, a `health_status` other than `Healthy` or `Suspended`, or an `operation` (a sync or a deletion) that has not ended. Not an org's Products (the projects `products` and `org-<org>`), and not the sync of one a person took off automatic sync | warning |
| `InfraredActorLeftBehind` | for an hour, more agent steps have held an actor of Agent Substrate's than runs are at work: the operator's `infrared_actor_pool_steps` above its `infrared_runs{phase="Running"}`; its value is how many steps | warning |
| `InfraredGiteaCorrectionsRepeating` | the operator has set the same kind of setting of an org's Gitea steps user or team back more than 3 times in 3 hours, for 15 minutes: its `infrared_gitea_corrections_total`, by `object` (`steps_user`, `steps_team`, `team_member`, `team_repository`), one alert for each however many orgs; its value is how many orgs | warning |
| `InfraredRunsHeld` | for an hour, runs of one of the install's own orgs have waited for something a person settles before their next agent step: the operator's `infrared_runs_held`, by `org` and `reason` (`BudgetExhausted`, `BudgetUnset`, `BillingHeld`), or, for every org at once and by `reason` alone, `LicenseRequired`; its value is how many runs. Not of an org that signed itself up | warning |
| `InfraredWorkstationDegraded` | for 15 minutes, managed workstations of an org have waited for a person: the operator's `infrared_managed_workstations` with the state `Degraded`, by `org` and `reason`; its value is how many. Not for a reason that a place of theirs has as well | warning |
| `InfraredWorkstationPlaceDegraded` | for half an hour, a place for managed workstations has not answered, has lacked something, or has had something of a workstation that no record names or that does not go: the operator's `infrared_workstation_places` with the state `Degraded`, by `reason` (`PlaceInTrouble`, `PlaceNotReady`, `LeftBehind`); its value is how many | warning |
| `InfraredWorkstationSaveOverdue` | for half an hour, a home on a managed workstation that somebody can work at has been due to be saved for more than an hour: the operator's `infrared_workstation_save_overdue_seconds`, by `org`; its value is by how long | warning |
| `InfraredImageNotPulled` | with `.Stores` and `.Registry` only, where the template runs the registry: one or more containers have waited ten of the last twelve minutes for an image from the install's own registry, on its cluster or on a workload cluster, all of them in one alert: `kube_pod_container_status_waiting_reason` with `ImagePullBackOff` or `ErrImagePull`, of a container whose `image_spec` (`kube_pod_container_info`) begins with the registry's address; its value is how many containers | warning |
| `InfraredTelemetryWritesFailing` | with `.Telemetry.URL` only: a remote write of this vmagent (the plane's, or VMSingle's own) answers other than 2xx (`vmagent_remotewrite_requests_total`, by `url`) for 15 minutes | warning |

The conformance alerts (workspace TODO 832: a run stood in its deletion for a
day before anyone saw) read series the operator writes only once a run has: a
template with no run has no overdue, and one no run has passed has no last pass.
So none fires on an install with no `ConformanceSuite`, and a template that has
never passed is never stale; a run of it that stands past its limit is still
stuck. Each Incident's title is the alert's `summary`, and its `description`
names the suite. Each carries `infrared_investigate: "false"`: its Incident goes
to a person, and Infrared starts no investigation of it (the owner's answer to
ADR 0100's question 8, as for failed template runs).

`InfraredCertificateNotRenewed` (workspace TODO 1487) is the one warning before a
certificate runs out: a renewal that fails breaks nothing until then, with a
third of the certificate's life to go. A certificate that was never issued, such
as a custom hostname's whose DNS does not point here yet, has no renewal date
and alerts nothing.

The two on the object store's disks (workspace TODO 1055) carry it too: what to
do is known, and the `description` says it. They read the kubelet's series of
the claims `stores/data-seaweedfs-volume-*`, so an install whose stores keep
their data in a folder of each node's disk, or that has no stores, has neither.

The copy of Grype's database's alerts (workspace TODO 1117) watch what
evidence Jobs and rescans import: a copy at most 36 hours old (the operator's
`GrypeCopyMaxAge`), past which each downloads Anchore's whole database, about
250 MB, itself. Only where the copy is on (the Infrared chart's
`security.evidence.grypeCopy.enabled`) does the operator write the copy's age,
and say the copy is on, so neither fires elsewhere;
`InfraredGrypeCopyMissing` waits 30 minutes, which a start's first look, or a
turn-on's first copy, takes well inside. Each carries
`infrared_investigate: "false"` and `infrared_slack: "true"`, and annotations
beside `summary` and `description`: `since`, `cost` and `action`, which
vmalert fills from the store's own series when it evaluates the rule (the
copy's build time, or the operator's start; the evidence Jobs that downloaded
Anchore's database in the last 24 hours,
`infrared_security_evidence_grype_db_fallbacks_total`, and with `.Cloud`
`gcp` their cost at Cloud NAT's $0.045 a GB), and `resolved`. The Incident
reads `summary` and `description` alone; Slack reads the rest (see "Slack").

`InfraredModelKeyRefused` (workspace TODO 1487, TODO 1576) is for an account
that runs out of credit, or a key someone revokes: every agent on that key stops
at its first call, and before this only the stopped steps said so. It fires at
once, on one refusal, by `org` and `secret`, so a role's own model provider key
(`model-provider-anthropic-<ref>`) alerts even while steps on the org's main key
(`model-provider-anthropic`) keep succeeding; key-backed calls require
`secret!=""`, leaving out samples from an operator before the label existed,
while `provider="anthropic-federated"` covers federated orgs, whose `secret` is
empty. The operator counts a step's calls when its attempt ends, so the calls
answered before the credit ran out and the refused one arrive together: only a
step that succeeded on that same `(org, secret)` since ends the alert, never an
answered call or a step on another key of the org. It looks three days back, so
a weekend with no agent running does not end it, and an install whose agents
stay idle longer ends it with the key still refused. It leaves out an org that
signed itself up (`kind="tenant"`, unless federated): its admins read that in
Settings, Model provider. Three things it does not see: a key that only reached
its rate limit or its usage tier's monthly cap (429), a federated token
Anthropic would not give (the step fails before any call), and a self-service
org on the install's included runs (`kind="tenant"`). It carries
`infrared_investigate: "false"`, since no agent can investigate without a key,
and `infrared_slack: "true"`.

`InfraredDailyAuditFailed` (workspace TODO 1487) is for a look that did not
happen. The three steps of a `daily-audit` run stand on their own, so the run
goes on past one that fails and reads `Succeeded`, and nobody was told. One of
the three, `sre-daily-audit`, is what follows every other alert until its cause
is gone. It is one alert for an org, however many Products' audits failed. The 25
hours reach the next night's audits, so the same failure two nights running is
still one alert, and one that ends means a night without a failure.

`InfraredWorkflowStopped` (workspace TODO 1559) is for a workflow whose circuit
breaker stopped it on a Product (or as a whole). An AgentWorkflow stops starting
runs for a Product when it has started as many runs for it in a day as
`spec.limits.maxRunsPerDay` allows, or when `spec.limits.maxConsecutiveFailures`
of its runs for that Product failed in a row, while other Products' runs go on,
and stays stopped there until its spec changes (or the Product is deleted or opts
out). Its condition `Tripped.<product>` (or `Tripped`), an Event and the runs that
did not start said so, and nobody was told. It is one alert for an org, however
many of its workflows and Products are stopped; the `description` names each
workflow, its Product when the series carries `product`, and why. It ends within
ten minutes of the change that sets the last of them going. The series comes with
the operator that has the gauge, so with an older one the alert never fires.

`InfraredApplicationsNotAtRest` (workspace TODO 1525) is for what Argo CD cannot
bring to rest: a manifest it cannot render, a field another writer keeps, a pod
that never becomes ready. What was there goes on running, so nothing looks
wrong, but no change arrives and nothing undoes a hand change. Before this, one
that could not be rendered stood so for four weeks. A sync that never ends is one
of them: Argo CD starts no other beside it, and the Application reads Synced and
Healthy all the while, so the alert reads the operation that is under way too. A
release's longest sync takes about 13 minutes. The hour is counted for each
Application by itself, so a release that keeps one after the other busy fires
nothing, and one that goes from one bad state into another does not begin anew.
All of them are one alert, since a cause such as a repository that does not
answer stops many: the `summary` counts them and the `description` names ten.
Argo CD's own target is watched by the chart's `TargetDown`. The scrape keeps
`argocd_app_info` alone, without the repository's address or how the last sync
ended.

`InfraredActorLeftBehind` (workspace TODO 1527) is for an actor of Agent
Substrate's that its run no longer knows. The operator ends a step's attempt with
the step, and its sweep, every ten minutes, one whose run has ended, so an hour
says that both failed. Before this, one held a worker for 2.7 days. A run's steps
go one after the other, so there are never more steps on actors than runs at
work. A run at work hides a lost one while it lasts: on a busy install the alert
may come only when the install rests. Without an elastic pool of workers
(the chart's `runner.actors.maxWorkers`) the operator counts no steps, and it
never fires.

`InfraredGiteaCorrectionsRepeating` (workspace TODO 1513) is for a setting of
Gitea that the operator and something else keep changing between them. The
operator checks each org's steps user and steps team every 30 minutes, and sets
back what it finds changed: a person's change is set back once. Gitea answers
`none` for a team given by units, whatever permission it was made with, and the
operator took that for a change: it set every org's steps team back on every
pass, recording an Event each time, and nothing said so. At two passes an hour
the fourth correction comes an hour and a half after the first, more than 3 in 3
hours; a restart of the operator adds a pass, and a slower loop, once an hour,
stays below it. Each kind of setting is one alert however many orgs it is set back in,
since one cause sets it back in all of them, and the `description` names ten. The
Events `GiteaStepsTeamChanged` and `GiteaStepsUserChanged` on the GitProvider
`gitea` in the org's namespace say what each pass set back. It ends once 3 hours
hold 3 or fewer, an hour and a half after the loop stops.

`InfraredAPIMemoryHigh` (workspace TODO 1545) is for the API on its way to its
memory limit, where Kubernetes kills it and every open page, agent step and
webhook waits about half a minute for the next one. One browser with Overview
open took one install's to 85% on 2026-12-31 for seconds at a time, which an
average hides, so the highest point of five minutes counts. Over the two weeks
before the fix it would have opened eight Incidents, one for each such day or
evening. An agent investigates it: what the API allocates and which operations
ask for it are in the metrics the description names.

`InfraredAPIForgeErrors` (workspace TODO 1578) is for a forge that answers in a
way the API does not understand, which the API passes on as a 502 with the
forge's status and message in the problem's detail. Gitea 28.5.0 refuses the
issues of a repository whose issues are off with a 403, where 1.27.3 answered a
404, and from the upgrade on one install's list of a Product's issues failed
every half minute, with nothing to say so. It counts the 32 operations that read
or write the forge, named in the rule: the org's issues and their comments, its
repositories, and the gitops files of its teams' context and of its people's
offices and libraries. A 502 elsewhere answers something else, such as the
metrics store, the object store or a query that does not parse, so an operation
infrared-api adds on the forge joins the list here. One 502 is a blip; a 502 in
every five minutes of 15 is a page that keeps asking, and each operation is an
alert of its own. Over the 30 days before it, it would have opened one Incident
on the two planes, for that list, and no other. It ends five minutes after the
last 502. An agent investigates it: infrared-ui's access log names the paths
that answered 502, and the same request's problem detail names the repository
and what the forge said.

`InfraredRunsHeld` (workspace TODO 1561) is for agents that stand still while
nothing is broken. Before each agent step the operator asks whether the org's
monthly budget, its plan and the install's license let it start; while one does
not, the run waits and its phase stays `Running`. Before this, an install's own
org had spent its month and stood so for nine hours, its nightly audits and
security reports with it, and nobody was told. An hour lets a person who watches settle
it first. It is one alert for an org, whatever number of runs wait, and one for
the license, which holds every org. A tenant's org is left out: its budget and
its plan are its own admins' to settle, and its Slack hears of the budget from
Infrared. A run that waits for a machine, a forge or another run is not counted,
since that ends by itself. It ends within ten minutes of the last run going on.
It carries `infrared_investigate: "false"`, since no agent can look into what
holds every agent, and `infrared_slack: "true"`.

`InfraredWorkstationDegraded`, `InfraredWorkstationPlaceDegraded` and
`InfraredWorkstationSaveOverdue` (workspace TODO 1571) send a person to the
records of managed workstations, which say what is wrong and what to do about it.
An install that manages none has none of these series. One cause is one alert:
where a place does not answer, each workstation there says so too, and only the
place's alert fires. What is left at a place, a machine or the disk of a home, is
the place's alert too, since no record is there to say it. The operator names no
workstation and no place in a series, since a workstation may be a person's own,
so the text says which command does. The save's alert takes two that failed in a
row, since the operator tries again after an hour: until one works, what somebody
did since the last is on one disk alone. Each ends within ten minutes of its
cause. They carry `infrared_investigate: "false"`, since no agent is to look into
a desktop that somebody works at, and `infrared_slack: "true"`.

`InfraredImageNotPulled` is for an image the install holds and a pod does not
get. The registry inside the cluster is the install's, and so is the credential
that reads it, so a container that waits for an image from there mostly waits for
the install, whoever's app it is. An app that names an image nobody pushed waits
too, and its `description` says how to tell them apart: so it carries
`infrared_investigate: "false"` and `infrared_slack: "true"`, a person reads it, and
no investigation starts. A few minutes are normal, while the registry
starts or a credential arrives; ten are not. The ten are counted for each
container by itself, out of the last twelve since a read may fail, so several
that wait a little one after the other fire nothing. The kubelet gives its two
reasons in turns, which is one wait. All that waited ten minutes are one alert:
the `summary` counts them and the `description` names ten, each with its cluster,
since a workload cluster's pods are seen wherever Infrared reads that cluster's
metrics. An image from another registry is left out, a matter for whoever chose
it, and so is an init container, whose waiting has a series of its own.

The chart's own `ServiceDown` and `TargetDown` fire beside these for the
stack's components, and take the same route.

Of the chart's own rules, `TooHighChurnRate24h` is off, and four wait longer
than upstream before firing (`defaultRules.rules.<alert>.spec.for`, which the
chart's sync job puts over upstream's): `NodeSystemSaturation` and
`TooManyRemoteWriteErrors` 30 minutes, `TooManyLogs` 45 and `ServiceDown` 15.
The chart's `KubeContainerWaiting` is off too, and the VMRule
`infrared-kubernetes` fires it by the same name for a pod that has not ended: a
pod whose init container failed keeps its other containers in
`PodInitializing` for as long as it is kept, as a CronJob keeps its failed Jobs.
`KubeContainerWaiting` and `KubePodNotReady` on a pod in an org's builds
namespace (`builds-<org>`) go to the receiver `none`: a failed build's pod
stays in `Init:Error`, and the Build reports the failure to the org.

So is the chart's `TooManyScrapeErrors`, which fires when any read fails for 15
minutes, whichever target it was: a cluster that takes away machines always has
one that just left. `infrared-kubernetes` fires it by the same name for a
target that is still there, and that failed more than half of its reads in the
last half hour, with one alert for each job of a namespace. `TargetDown` wants
every tenth target of a job down for ten minutes on end, so it sees neither one
target of many nor one that keeps coming back for a moment; while it fires for
a job, it mutes the other.

And so are the chart's `AlertmanagerFailedToSendAlerts` and
`AlertmanagerClusterFailedToSendAlerts`: an install has one Alertmanager, so one
failure fired both, and both count a message that a reload of Alertmanager's
settings cut off, which it sends again. `infrared-kubernetes` fires the first by
the same name, once for each kind of receiver, when more than one message in a
hundred failed for another reason. Its description names the reason.

The chart's `KubeJobFailed` is off as well, and `infrared-kubernetes` fires it:
a Job no CronJob and no Cluster owns alerts while it stands failed, and one of
theirs only while it is its owner's newest.
One failure is one alert (workspace TODO 1418): the label `jobs` is the Job's
name less the time a CronJob ends it with, and for the Jobs the operator makes
for each commit or image (`summary-video-*`, `go-cache-*`,
`security-evidence-*`, `security-rescan-*`) their kind alone. A run's step is
left out, since its run says that it failed. A failed Job is deleted in time,
which ends its alert though nothing is fixed, so an alert that comes back is
the same failure; within 6 hours it reopens the same Incident.

`infrared-kubernetes` adds one alert the chart has no like of:
`KubeContainerOOMKilled` (warning; workspace TODO 1487), for a container
restarted three times or more in a day whose last end was `OOMKilled`. The
chart's `KubePodCrashLooping` wants 15 minutes of a crash loop, and its back-off
is five at most, so a container that runs for a while between two kills never
alerted. It counts a pod's restarts now less the fewest of the last day, since
`increase()` takes a move of kube-state-metrics to another node for restarts.
There is one alert for each container name of a namespace, so a workload's pods
share an Incident and the next pod of a rollout opens no other. Its description
names the pods last killed this way, each with its memory limit. It ends by
itself when the pod is replaced, or when a day holds fewer than three.

### Slack

With `.AlertsSlack` (the operator's `INFRARED_ALERTS_SLACK`, the Infrared
chart's `observability.alerts.slack.enabled`; workspace TODO 1117),
Alertmanager sends each of the install's own alerts labelled
`infrared_slack: "true"` to Slack too, through an incoming webhook, and on to
the API's platform receiver as before. Two routes follow the receiver `none`'s:
the first to the receiver `slack`, with `continue` and a `repeat_interval` of
24h, the second to `infrared-platform` again, since a route that matches takes
the alert from the root's receiver even with `continue`. The alerts on the copy
of Grype's database, on a refused model key and on an image that is not pulled
carry the label.

The receiver `slack` reads the webhook's URL from
`/etc/vm/secrets/infrared-alerts-slack/url` at each message (`api_url_file`),
sends a message when the alert ends too, and builds the message from
`infrared-slack.tmpl` (`alertmanager.templateFiles`, which the chart puts in
the ConfigMap `vmalertmanager-victoria-metrics-k8s-stack-extra-tpl` beside its
own `monzo.tmpl`) so it reads at a glance:

- the color, by severity, and green once the alert ends;
- the title, the alert's `summary` after `:warning:` (`:rotating_light:` when
  critical), or once it ends its `resolved` after `:white_check_mark:`; with an
  `.InfraredHost`, a link to the platform org's Incidents
  (`https://<InfraredHost>/incidents?org=<OrgName>`), and a button **Open in
  Infrared** to the same page;
- the text: *Since*, *What it costs* and *What to do*, from `since`, `cost`
  and `action`, or `description` where an alert has none of them; and once it
  ends, *Ended* and the time;
- a footer naming the install's platform and the alert.

The webhook is the key `alerts-slack-webhook` of the Secret
`infrared-platform-tokens` in `.InfraredNamespace`, which a person adds (the
Infrared chart's `platformTokens.alertsSlackWebhook`, or by hand beside its
`existingSecret`). An ExternalSecret in the stack's `extraObjects` copies it
into `monitoring/infrared-alerts-slack`, key `url`, through the
ClusterSecretStore `infrared-platform`, which then admits `monitoring`, and
renders where nothing else asks for it. VMAlertmanager mounts that Secret as an
optional volume rather than through `spec.secrets`, whose every Secret the pod
waits for: a webhook not yet made stops no alert, and only the Slack message
fails (`alertmanager_notifications_failed_total{integration="slack"}`). The key
goes in before `.AlertsSlack` is turned on: until it exists, the ExternalSecret
reports `SecretSyncedError`, which Argo CD reads as Degraded, so the stack's
sync fails until the key is there and the stack is synced again.
Alertmanager reaches Slack through the cluster's own egress; no policy here
limits it.

### VMSingle's limits

Every install's VMSingle takes `extraArgs` against a runaway writer (ADR 0069
T3): the home takes every install's series through the API's write path, and
a Mac's stack or a broken exporter must not fill the store. VictoriaMetrics
v1.158.0's own flags, which the VictoriaMetrics operator passes as
`-<key>=<value>`: `maxLabelsPerTimeseries` 40 (its default, said so that a
change is a change here; a series with more is ignored and counted in
`vm_rows_ignored_total{reason="too_many_labels"}`), `storage.maxHourlySeries`
2,000,000 and `storage.maxDailySeries` 5,000,000 (new series past them are
logged and dropped). The home held about 89,000 active series on 2026-10-13
and a Mac's stack sends about 1,400: tens of installs fit under both.

### The dashboards

Grafana's sidecar loads every ConfigMap in `monitoring` labelled
`grafana_dashboard: "1"`; `make verify` checks that the keep lists (the
telemetry component's and the stack's write relabeling) keep every series every
dashboard names, so a panel for a family the lists drop fails there and not as
an empty panel. The stack's own are files,
`components/victoria-metrics-k8s-stack/<name>-dashboard.yaml`, which its
Application reads beside the chart (see "An Application's size"). Helm never
reads them, so a legend is written as Grafana takes it: `{{platform}}`.

- **`infrared-fleet`** (`infrared-fleet-dashboard`, "Infrared fleet: every
  platform as one unit", ADR 0044 P10): every platform's numbers side by side.
  Its seventh cut (2026-11-09) adds the row "Sessions": a person's own Claude Code
  as Infrared records it (ADR 0071), from the API's session series: sessions
  started by platform, org and AgentRole (`infrared_sessions_total`), running now
  (`infrared_sessions_active`), cost by who pays (`infrared_session_cost_usd_total`,
  `paid_by` plan or api), commits conventional or not, tokens by kind, tool calls
  by tool and the length of the sessions that ended; the keep lists name each of
  the session series. Its sixth cut (2026-11-05) splits the agent steps' attempts, cost and tokens
  by `provider` (`anthropic`, `bedrock`, `claude-code`) and adds the row "Model
  calls": calls per hour by provider and status, errors by provider and error
  name, and the average latency (`rate(infrared_model_call_seconds_total)` over
  `rate(infrared_model_calls_total)`).
- **`infrared-installs`** (`infrared-installs-dashboard`, "New installs:
  install to first Bedrock run", ADR 0069 T10): a `platform` variable (multi,
  all by default) and four rows. Installs: a table, one row per platform that
  wrote in the last 7 days, with its cluster, release, cloud, edge, Bedrock on,
  Ready, age since `infrared_installation_created_timestamp_seconds` and the
  age of its last write (`time() - timestamp(infrared_install_info[7d])`,
  MetricsQL). The funnel, stat panels per platform: Ready; sign-ins over the
  range (`infrared_api_requests_total` for the operations `login`,
  `complete-google-login`, `complete-github-login` and `redeem-sign-in-link`,
  status 2xx or 3xx, since the callbacks answer 302, so a refused one counts
  too); orgs, Products and people (`infrared_orgs_total`,
  `infrared_products_total`, `infrared_humans_total`); cloud accounts Verified
  (`infrared_cloud_accounts{state="Verified"}`); orgs on Bedrock
  (`infrared_org_model_provider{provider="bedrock"}`); step attempts and
  Bedrock calls over the range. Bedrock: calls per hour by status, errors by
  name, throttles (status 429) and refusals (403), average latency by model,
  tokens by model and kind, cost by model (`infrared_step_tokens_total` and
  `infrared_step_cost_usd_total` with `provider="bedrock"`), and step attempts
  by provider and outcome. Open platform incidents: `infrared_incidents_open`
  now by severity, and over time by org. On an install's own Grafana it shows
  that install alone; on the home every platform.

### The network fence

With `.NetworkPolicies` (the Infrared chart's `tenancy.networkPolicies.enabled`;
infrared-docs-internal ADR 0066 D1, workspace TODO 473) each org is fenced:
anything inside an org may share, and nothing crosses an org. The operator
stamps every org's own namespaces (`ir-org-<org>`, `builds-<org>` and each of
its zones) with the NetworkPolicy `infrared-fence`, which denies both ways
but the org's own namespaces, DNS, the internet outside the private ranges and
the platform's few callers of a zone. This repo gives the platform's
namespaces their side: an ingress policy in each namespace a component makes,
which admits **the platform**, every namespace that is neither an org's (label
`infrared.darkshift.io/org`) nor a zone's (`infrared.darkshift.io/zone`).
Platform components keep reaching each other, an install's own components
(a tailnet router, say) too, and no org's namespace or zone gets in. A zone
carries the zone label from the moment Argo CD makes it, so it is never taken
for the platform.

| Namespace | Policy (component) | Admits |
|---|---|---|
| `envoy-gateway-system`, but Envoy's pods | `infrared-fence` (`edge`) | the platform; the control plane on Envoy Gateway's topology injector webhook, 9443 |
| Envoy's pods of the Gateway `edge` | `infrared-edge` (`edge`) | Cloudflare on 10080 and 10443, through the nodes' hostPorts (an `ipBlock` of `0.0.0.0/0`, which on GKE Dataplane V2 never matches a pod or a node); Infrared's operator on 10443 (its HTTPS check of each zone's addresses, through the Service `edge`); cloudflared on 10443, from this namespace (the tunnel's one in-cluster hop, ADR 0064; no such pod runs without it); vmagent on the metrics port, 19001. Nothing else: no pod in the cluster reaches Envoy's listeners but the operator and cloudflared. Behind a Cloudflare Tunnel (`.TunnelID`, ADR 0064), and with the private edge (`.PrivateEdge`, ADR 0100), Envoy binds no node's port, so the rule for Cloudflare goes and no one outside the cluster gets in; beside the nodes' own ports (`.TunnelMode` `beside`, ADR 0090) the rule for Cloudflare stays, and cloudflared gets 10080 too |
| `origin-ca-issuer` | `infrared-fence` (`edge`) | the platform. None behind a Cloudflare Tunnel or with the private edge, which leave the issuer and its namespace out |
| `external-dns` | `infrared-fence` (`external-dns`) | the platform. None behind a Cloudflare Tunnel or with the private edge, which leave external-dns out |
| `cert-manager`, `external-secrets` | `infrared-fence` (their charts' `extraObjects`) | the platform; the control plane on each webhook's port, 10250 |
| `stores` | `infrared-fence` (`postgres`) | the stores themselves; Zot on SeaweedFS's S3 gateway, 8333; Agent Substrate (`ate-system`) on 8333 and Postgres, 5432; the operator's backup CronJob (`infrared-backup`) and the chart's restore Job on 5432; Infrared's API on the volume servers' 8080 and the filer's 8888, which the Storage tab on Usage reads (each volume server's `/status`, the filer's listings), and with `.MediaStore` on 8333 too (the bucket `media`); CloudNativePG's operator; vmagent. Nothing else: SeaweedFS's filer and master take any caller (ADR 0066 D3) |
| `cnpg-system` | `infrared-fence` (`postgres`) | the platform; the control plane on CloudNativePG's webhook, 9443 |
| `builds`, `build-credentials`, `kpack` | `infrared-fence` (`builds`) | the platform; the control plane on kpack's webhook, 8443 |
| `monitoring` | `infrared-fence` (the metrics stack's `extraObjects`, or `telemetry`) | the platform; with `.MetricsAuth` every pod but the metrics' door, and at `enforced` but the stack's own components too, which have policies of their own (see "The metrics' door") |
| `ate-system`, but the API's and the router's pods | `infrared-fence` (`substrate`) | the platform; the API and the router keep their own two policies alone |
| `ate-workers`, `podcertificate-controller-system` | `infrared-fence` (`substrate-actors`, `substrate-podcert`) | the platform |
| `argocd` | Argo CD's own six, five of them patched (the `argocd` Application; Dex's is not built since v0.1.56) | the platform, where each admitted every namespace: the server, and the metrics of the controller (whose `argocd_app_info` names every org's Applications), the repo server, the ApplicationSet controller and notifications. Redis's admits Argo CD's own pods alone already. Each patch tests the vendored value first, so an Argo CD bump that moves it fails the sync rather than patching the wrong rule |
| `infrared` | the Infrared chart's | the API admits its callers alone (the UI, MCP, the operator, the summary video Jobs, Envoy for zones' sign-in checks, Alertmanager, Grafana, vmagent); every other pod the platform; Gitea the org's runners and builds on 3000; the MCP server the steps that may use it on 8081 |

Two namespaces have none. `registry`: every node's containerd pulls from Zot
by its pinned address, and on Dataplane V2 a node other than Zot's own is
`remote-node`, which no NetworkPolicy can admit, so a policy on Zot would
stop those pulls; Zot's fence is its users (ADR 0066 D3). `code-index`: its
own policy already admits infrared-api alone. Infisical has none here; a
hosted install leaves it out. The kubelet's probes come from the node, which a
policy never blocks.

An install that wires a zone of its own to a platform store (the home's
front-office reads the platform's Postgres) adds its own allow on both sides;
policies add up, so nothing here changes for it.

`scripts/fence-check.sh <context> <org> [another org]` checks a running install
from one of the org's zones: DNS and the internet answer, every platform
service is refused, and two orgs' zones refuse each other both ways. Where the
Infrared chart names the TCP ports tenants' pods reach the internet on
(`tenancy.networkPolicies.egressPorts`, the operator's
`INFRARED_TENANT_EGRESS_PORTS`; infrared-docs-internal ADR 0068 D3), it also
finds ssh at github.com and DNS at a public resolver refused, each unless a
platform admin opened its port to the org, and HTTP answering on 80 when 80 is
one of them. It runs against a cluster, never from CI. Its probe pods, like `registry-pulls-check.sh`'s,
carry the tenants' placement the install's admission policy demands
(`tenancy.tenantPods.placement`, read from the operator), so they run on a
hosted plane as a zone's pod does; `tenancy-check.sh` and
`runner-egress-check.sh` read theirs the same way.

`scripts/runner-egress-check.sh <context> <org>` checks runners' egress by name
(the Infrared chart's `runner.networkPolicy.egressByName`; ADR 0066 D7), which
the operator writes, not this template: from a probe labelled and placed as one
of the org's agent steps, the model API and the namespace's other hosts answer
over HTTPS; a host no GKE FQDNNetworkPolicy names, port 80, the registry,
infrared-mcp, cloud metadata, and names that resolve to the cluster's own
addresses are refused. It runs against a GKE cluster after one of the org's
steps, never from CI.

### The metrics' door

With `.MetricsAuth` (the Infrared chart's `observability.metricsAuth.stage`;
infrared-docs-internal `docs/home-defense.md`, step 5) every caller of the
metrics store and Alertmanager from outside the stack's own pipeline signs in
at one door: vmauth, which the chart's own `vmauth` section makes and the
VictoriaMetrics operator runs, two replicas behind a disruption budget, at
`vmauth-victoria-metrics-k8s-stack.monitoring.svc:8427`. Its `/health`,
`/metrics` and `/-/reload` answer on 8426 alone. The chart's default
`unauthorizedUserAccessSpec`, which routes anyone's reads and writes through
the door, is off: a request with no credential is answered 401 at once, and one
no user takes 401 after vmauth's two or three seconds.

The users are VMUsers in `monitoring`, each labelled
`infrared.darkshift.io/metrics-user: "true"`, which is the VMAuth's
`userSelector`; only the platform makes objects there.

| User | Signs in with | May use |
|---|---|---|
| `grafana` | a password the VictoriaMetrics operator generates into the Secret `monitoring/vmuser-grafana` (keys `username`, `password`), which Grafana's environment takes (`VMAUTH_GRAFANA_PASSWORD`) | the store's reads (`/api/v1/query`, `query_range`, `query_exemplars`, `series`, `labels`, `label/<name>/values`, `metadata`, `status/...`, `rules`, `alerts`, `format_query`, `parse_query`, and `/vmalert/...` through VMSingle's proxy); Alertmanager's `/api/v2/...`. Nothing that writes, imports, deletes, snapshots or exports |
| `infrared-api` | its own ServiceAccount token, projected for `.MetricsAuthAudience` | `/api/v1/query`, `/api/v1/query_range`, `/api/v1/write` |
| `infrared-operator` | the same, the operator's (its upgrade guard runs as it) | `/api/v1/query` |

The two token users render only with `.MetricsAuthIssuer` and
`.MetricsAuthAudience`. vmauth reads the issuer's discovery document and keys
at start, retries every 10 seconds until it has them and refreshes them every
5 minutes, checks a token's signature, expiry and issuer, and matches its `sub`
(`system:serviceaccount:<InfraredNamespace>:<name>`) and `aud`. A Kubernetes
token carries no `vm_access` claim, so each user takes an empty
`defaultVMAccessClaim`. No password is stored for them: from the chart's stage
`clients` on, the chart mounts each its token and points it at the door, which
the template cannot tell from `door` and renders the same.

Grafana's datasources move to the door by the names and uids every dashboard
reads (`VictoriaMetrics`, `Alertmanager`), as `defaultDatasources.extra`. The
chart's own default stays as a stand-in marked `plugin: true`: its sync-job
takes the dashboards' uid from it and vmalert its alert source, and a plugin
that is not installed is never provisioned, so the chart never provisions its
URL, VMSingle itself.

The stack's own pipeline keeps talking directly: vmagent, vmalert, VMSingle's
proxy to vmalert, a telemetry copy, and the nightly copies, which carry
`infrared.darkshift.io/metrics-store-client: "true"` (`metrics-backup` here).
NetworkPolicies, rendered with or without the network fence, keep everyone
else to the door:

| Policy | Selects | Admits |
|---|---|---|
| `metrics-door` (`door` on) | vmauth | `monitoring` and `.InfraredNamespace` on 8427; vmagent on any port; on GKE the Kubernetes API's proxy on 8427 |
| `metrics-stores` (`enforced`) | both VMSingles | vmauth, vmagent, vmalert and the labelled copies, on 8428 and 8429; on GKE the API's proxy |
| `metrics-agents` (`enforced`) | the vmagents | vmagent |
| `metrics-rules` (`enforced`) | vmalert | vmagent; VMSingle on 8080; on GKE the API's proxy on 8080 |
| `metrics-alerts` (`enforced`) | Alertmanager | vmagent; vmalert and vmauth on 9093; on GKE the API's proxy on 9093 |
| `metrics-exporters` (`enforced`) | kube-state-metrics, the VictoriaMetrics operator | vmagent |
| `metrics-operator-webhook` (`enforced`) | the VictoriaMetrics operator | anyone on 9443, the control plane's webhook calls (off today) |

With the fence, the platform's `infrared-fence` in `monitoring` stops selecting
vmauth, and at `enforced` the stack's components (`NotIn`), so its rule is not
added to theirs. On GKE the Kubernetes API's proxy (`kubectl get --raw
/api/v1/namespaces/monitoring/services/<svc>:<port>/proxy/...`) reaches pods
through `kube-system`'s `konnectivity-agent` pods, which the policies admit; the
API server checks the person's own right to `services/proxy` and strips their
`Authorization`, so the door answers such a read 401 and the stores, vmalert
and Alertmanager answer it (`scripts/observability-check.sh` reads all three
so). Elsewhere, read the back doors through a port-forward, which
no NetworkPolicy sees. The alert `InfraredMetricsDoorDown` fires when no vmauth
target has answered for 3 minutes.

With `.NodeExporterAuth` node-exporter, which runs on each node's network
where no NetworkPolicy reaches, listens on the node's loopback, 8100, behind
the node-exporter chart's own kube-rbac-proxy (pinned by digest) on 9100 over
TLS with a certificate it makes: it passes on a request only when the
Kubernetes API says the request's token may `get` the subresource
`services/victoria-metrics-k8s-stack-prometheus-node-exporter`. vmagent scrapes
it over HTTPS with its own ServiceAccount token, as it scrapes the kubelets,
and the chart's `vmagent.rbac.rules` gives it that Role in `monitoring`.

Each stage is one values commit in the install's own gitops repo, and so is
its rollback, to the stage before; Argo CD prunes what the stage made, the
Secret `vmuser-grafana` with its VMUser. To rotate Grafana's password, delete
that Secret: the operator makes a new one, and Grafana's pod takes it when it
restarts.

One check runs against a cluster, never from CI, once a stage has settled. It
reads the stage from the operator (`INFRARED_METRICS_AUTH`, and node-exporter's
proxy from `INFRARED_NODE_EXPORTER_AUTH`) and holds the install to what that
stage makes:

```bash
scripts/metrics-auth-check.sh <context>    # step 5, ADR 0066 D11: from a probe pod in a namespace of its own, no answer from the door, none from the stores, vmagents, vmalert, Alertmanager or kube-state-metrics at enforced, node-exporter plain HTTP 400 and HTTPS 401, and Grafana's /metrics 401 at every stage; through the API server's proxy, the door 401, the store, vmalert and Alertmanager 200, and Grafana's /metrics 401
```

It also reads the stage's objects (the VMAuth and its users, `metrics-door`,
Grafana's datasources, the API's and the operator's URL and token file from
`clients` on, the six policies at `enforced`, kube-rbac-proxy on every node)
and the store's own figures: node-exporter up on every node, every vmauth
replica up, and Grafana's target up (see "Grafana's own metrics"). Before
`enforced` it expects the back doors to answer, since the
stage leaves them open. Its probe pod runs under Pod Security `restricted`
with no token, and goes with its namespace at the end unless `KEEP=1`.

### The stores' own security

With `.StoresSecurity` (the Infrared chart's `tenancy.storesSecurity.enabled`;
infrared-docs-internal ADR 0066 D3) SeaweedFS takes no caller it cannot
identify, behind the network fence or not (which admits CloudNativePG and
vmagent to the stores on every port):

| Port | With `.StoresSecurity` |
|---|---|
| Filer HTTP 8888 | A token signed with `filer-read` or `filer-write` from `stores/seaweedfs-jwt`, as the S3 gateways sign theirs; no directory listing. `/healthz` and `/readyz` answer, and the filers are probed there. |
| Filer, master, volume and S3 gRPC | Mutual TLS: the SeaweedFS chart's own CA and certificates (`global.seaweedfs.enableSecurity`), which cert-manager issues and renews in `stores`, and SeaweedFS reloads. |
| Master HTTP 9333 | Off (`-disableHttp`): no assign, lookup, collection delete, grow or vacuum. `/cluster/status`, which the probes ask, stays. |
| Volume HTTP 8080 | A write or a delete needs a token the master or a filer signed with `volume-write`. A read by file id stays open: SeaweedFS signs reads only without a filer. A file id holds a random 32-bit cookie, and no listing exists. |
| S3 8333 | The S3 identities, as before. |

The keys are generated in the cluster: the `seaweedfs` Application's PreSync
hook makes `stores/seaweedfs-jwt` (`volume-write`, `filer-write`, `filer-read`)
once, never replaces it and never prints it, and each server reads its own
from its environment (`WEED_JWT_SIGNING_KEY`, `WEED_JWT_FILER_SIGNING_KEY`,
`WEED_JWT_FILER_SIGNING_READ_KEY`). The chart's own key generation is off
(`global.seaweedfs.securityConfig.jwtSigning`): it makes keys with `lookup`
and `randAlphaNum`, new at every render under Argo CD, so its security config
holds only the certificates' paths (`make verify` renders the chart twice and
compares). The hook also waits for cert-manager's CRDs and webhook. Without
cert-manager (`.Disabled`) only the tokens hold, and gRPC stays plain.

The buckets are made by a Job of the template's own under mutual TLS. The
SeaweedFS chart's bucket hook (4.48.0) mounts its security config but not the
CA or the client certificate that config names, so its `weed shell` waits for
the master for ever and makes no bucket, and the registry, with no bucket
`registry`, never starts (fixed upstream after 4.48, seaweedfs#11589). With
cert-manager the chart's hook is left out (no `s3.createBuckets`), and the
`seaweedfs` Application's PostSync Job `seaweedfs-buckets`
(`components/seaweedfs/prepare.yaml`) makes `ate-snapshots` and `registry`
after each sync: `weed shell` in SeaweedFS's own image, with the security
config, the CA's certificate (never its key) and the client certificate.
Without cert-manager the chart's hook needs no certificate and makes them as
before. The Job can go once the chart is 4.49 or later.

Zot, Agent Substrate, the copies and the restore speak S3 with their
identities, and change nothing. To rotate the keys, delete
`stores/seaweedfs-jwt`, sync `seaweedfs`, and restart the master, volume, filer
and S3 pods together. Turning it on over stores that already run rolls every
server from plain to mutual TLS: expect the object store to refuse for a few
minutes, so the registry's pulls of uncached images and pushes, Substrate's
snapshots and a copy that falls then fail and are retried. An install that
starts with it on has no such window.

`scripts/stores-security-check.sh <context>` checks a running install from a
pod in `stores`: the filer, master and volume servers refuse a caller without a
token or a certificate, and the S3 gateway still serves the registry's bucket.
It runs against a cluster, never from CI.

### The clusters orgs own

With `.ArgoCDOrgClusterMemory` (the Infrared chart's
`tenancy.argoCD.orgClusterMemory`, such as `4Gi`; empty by default) Argo CD runs
two application controllers: `argocd-application-controller-0` for this cluster
and the platform's workload clusters, `argocd-application-controller-1` for the
clusters orgs own, each with that memory limit. The operator names a cluster's
controller in its cluster Secret (`shard`). The `argocd` Application makes the
second controller with one patch on the vendored StatefulSet: two replicas,
`ARGOCD_CONTROLLER_REPLICAS`, and the memory. It needs an operator that fills the
field, so an install takes this version of the template after that operator.

### The rest of the tenancy

The Infrared chart's `tenancy.tenantPods`, `tenancy.quotas`,
`tenancy.admissionPolicies`, `tenancy.denyLogging` and
`tenancy.argoCD.restrictDefaultProject` (infrared-docs-internal ADR 0066 D4,
D5, D6 and D10) are the operator's to do; this repo renders nothing for them
but the `infrared` Application, which carries each so Argo CD's adoption keeps
it (see "The install's settings"). The operator, while each is on:

- gives each zone of a tenant org on this cluster a `tenancy:` block in its
  values file (no Kubernetes token, the tenants' placement), which the chart it
  scaffolds applies, and takes the token off each zone's `default`
  ServiceAccount and each org's `builder`;
- writes each such zone a ResourceQuota `infrared-quota` and a LimitRange
  `infrared-limits` (the org's budget split evenly over its zones here), and
  its builds namespace a cap;
- applies ValidatingAdmissionPolicies `infrared-tenancy-*`, which refuse, in a
  tenant's namespaces, what anyone but Infrared makes that would cross the
  tenancy, Argo CD acting for any Application among them, and any namespace
  deleted by Argo CD;
- has GKE log the denies of tenants' namespaces (NetworkLogging `default`);
- restricts Argo CD's `default` project, which this repo's root Applications
  use, to the platform org's gitops repo and Argo CD's own objects in its
  namespace: nothing this repo renders into `default` needs more.

A Product's own chart reads the zone's `.Values.tenancy` and applies it to its
pods (`automountServiceAccountToken`, `runtimeClassName`, `nodeSelector`,
`tolerations`), or its pods are refused.

`scripts/tenancy-check.sh <context> <tenant org> [platform org]` checks a
running install: the policies and their bindings; in one of the tenant org's
zones, server-side dry runs as Argo CD's controller that each rule refuses, by
name, and that a Service and a pod as the tenants' chart makes them pass; the
platform org's zone exempt; every zone's quota, limits and token; GKE's deny
logging; Argo CD's default project and its initial admin Secret gone. Nothing
is made, and no Secret's data is read. It runs against a cluster, never from
CI.

### The caps

The Infrared chart's `tenancy.buildCaps` and `tenancy.tenantStorage`
(workspace TODO 473) are the operator's to keep; this repo renders nothing for
them but the `infrared` Application, which carries each. The operator, while
each is on, and for every org but the platform org:

- gives each running build pod a deadline (`activeDeadlineSeconds`), adds up
  the minutes the org's builds ran each UTC day in the ConfigMap
  `build-minutes-<org>`, and at the day's cap holds the org's new build pods
  with the ResourceQuota `infrared-build-pause` until midnight UTC;
- keeps the ValidatingAdmissionPolicy `infrared-tenancy-storage`, which refuses
  a tenant's new or larger volume past what remains of the cap on every tenant
  org's volumes together.

### Order on a fresh cluster

On a fresh cluster the root app-of-apps creates every Application within
seconds: waves order the Applications, but Argo CD has no health check for
an Application, so a wave never waits for the one before it to be Healthy.
Each Application then syncs at once, and one that needs another component's
webhook, CRD or store can reach the API server before that component answers.
On a first install, the `edge` Application's ExternalSecret
was refused by External Secrets' webhook, which had no endpoint yet. Argo CD
applied the rest of that wave and waited for its health, which never came: the
certificate needed the token, the Gateway the certificate. The failed apply was
never retried, and the sync had to be restarted by hand.

Two rules keep that from happening again, and `make verify` checks both on
every component the template builds:

1. **Wait before applying.** A component that needs another component's
   webhook or store carries a PreSync hook, `<component>-wait` (alpine/k8s,
   read-only RBAC on CRDs, EndpointSlices and ClusterSecretStores). It waits
   until the CRDs it names are established, the Services it names have a ready
   endpoint and the ClusterSecretStores it names are Ready, for up to half an
   hour; then the sync applies. A webhook Service with a ready endpoint is
   what admits the objects, and the store cannot be Ready before External
   Secrets has admitted it. The wait spends none of the sync's five retries,
   so a slow first start, an image pull say, no longer exhausts them. A
   component that copies a token waits for its store, one that asks
   cert-manager waits for cert-manager's webhook, and one that makes a store
   waits for External Secrets' webhook.
2. **An object a webhook admits has a wave of its own.** An ExternalSecret, a
   cert-manager object or a CloudNativePG object never shares a sync wave with
   an object of another kind in its component, and comes before what depends on
   it. If its apply is refused after all, nothing in its wave waits on its
   health, so the sync fails and Argo CD retries it.

An Application health check in `argocd-cm`, the other cure, would make every
wave wait for the one before it to be Healthy: one Degraded component would
then hold back everything after it, the `infrared` Application included, and
`components/argocd` is verbatim, so every cluster would get it.

### Products

A product's gitops lives in `products/<product>/` of the gitops repo
(`build/image.yaml`, the kpack Image, and `zones/<zone>/values.yaml` per zone). The org adds its
Applications in `registry/clusters/<cluster>/components/` with file names
starting `product-<product>-`. The template never renders into `products/`
or a `product-*` name, and hydration never deletes or overwrites a file it
does not render, so a re-hydration leaves both alone. Keep it that way: no
template file may be named `product-*` or live under `products/` or
`registry/clusters/__cluster__/values/`.

The operator's scaffold writes those files for a Product it delivers, and also
`registry/clusters/<cluster>/components/products-project.yaml`, the AppProject
`products`, when the gitops repo has none; it adds each later Product's
destination to it. The template never renders that file either.

Two checks run against a cluster with a Gateway edge, never from CI. They go
through Infrared's API with a bearer token, as the UI does, and remove what they
made unless `KEEP=1`. The publish check starts one agent run, which is billed
to the org's Anthropic key, so it starts nothing without `SPEND=1`:

```bash
scripts/product-check.sh <context> <org> <token file>           # G1, G3 to G5: a Product from a starter zip is built, released and promoted, and its zone answers over HTTPS behind sign-in
SPEND=1 scripts/publish-check.sh <context> <org> <token file>   # G6: a step publishes an image and a chart, a zone runs the image by digest, and the step's key is refused outside its org's path
```

### Disabled components

`.Disabled` names components the template leaves out, by their Application
name: any Application in the table above but `appprojects`, `infrared` and
`argocd`, which `hack/render` refuses. The component's Application renders to
comments only, the root app-of-apps prunes it, and its resources finalizer
deletes what it deployed; the stores carry none, so they are only no longer
managed (see "The stores"). Only the Application is left out: the files under
`components/<name>/` still render, and nothing points at them. The repo's
README lists what was left out. `make verify` disables each optional component
in turn and checks that nothing else changes.

One name is not an Application: `substrate-test-actors`, which left Substrate's
test actors out of `substrate-actors` and changes nothing since Substrate 1.0,
which has none (see "Agent Substrate"). The Infrared chart adds it, so it is
neither carried in the `infrared` Application's `components.disabled` nor
listed in the repo's README as left out.

The template does not follow dependencies, so leave out only what nothing
else needs: without `external-secrets` the edge gets no tokens and Valkey
never syncs (its hook waits for External Secrets' webhook), without
`cert-manager` no certificates, without `kpack` there are no builds, and without
`postgres` SeaweedFS has no filer store.

Data that the component's chart never tracked outlives it, Infisical's
PersistentVolumeClaims and the Secret `infisical-secrets` for one. Deleting
the namespace removes them. A cluster that leaves out `infisical` runs
neither Infisical nor its bundled Postgres and Redis.

### Infisical: known MVP limitations

- `infisical-secrets` (`ENCRYPTION_KEY`, `AUTH_SECRET`, `SITE_URL`) is created
  once by a PreSync hook Job in `components/infisical` (image
  `alpine/k8s:1.37.4`, pinned by digest) if absent, and never overwritten. To
  bring your own, create the Secret before the first sync.
- The bundled postgres and redis use the chart's **default passwords**
  (`root`, `mysecretpassword`). They are reachable only inside the cluster,
  but they are well known. Before anything real is stored, move to an
  external database (`postgresql.useExistingPostgresSecret`) or override
  `postgresql.auth.password` / `redis.auth.password` from a Secret.
- The chart stamps `updatedAt: now` on its Deployment; the Application
  ignores that annotation so it does not read as drift.

## Working on the template

```bash
make render CLUSTER=demo FLAVOR=k3s     # renders into out/
make render CLUSTER=demo FLAVOR=eks REGION=us-west-2
make render BUILD_REGISTRY=123456789012.dkr.ecr.us-east-1.amazonaws.com/acme
make render EDGE=gateway PLATFORM_DOMAIN=preprod.example.com INFRARED_HOST=infrared.preprod.example.com
make render EDGE=gateway PLATFORM_DOMAIN=darkshift.cloud INFRARED_HOST=saas2.darkshift.io \
  TUNNEL_ID=6ff42ae2-765d-4adf-8112-31c55c1551ef   # behind a Cloudflare Tunnel
make render EDGE=gateway PLATFORM_DOMAIN=conformance.example.com \
  INFRARED_HOST=conf-irgke-1127-1600.conformance.example.com PRIVATE_EDGE=true   # the private edge
make render STORES=true CLOUD=linode DISABLED='["infisical"]' \
  BACKUP='{"bucket": "acme-backups", "endpoint": "https://us-east-1.linodeobjects.com", "region": "us-east-1"}'
make render FORGE=gitea FORGE_URL=http://gitea-http.infrared.svc.cluster.local:3000
make render STORES=true REGISTRY=10.43.0.50:5000 BUILD_REGISTRY=10.43.0.50:5000
make render STORES=true STORES_SINGLE_NODE=true   # one node, as a local install on a Mac
make render CLOUD=gcp METRICS_STORAGE=40Gi         # the metrics store's own size
make render STORES=true REGISTRY=10.43.0.50:5000 SUBSTRATE_CAPABLE=true PULL_SECRET=ghcr-pull
make render STORES=true REGISTRY=10.43.0.50:5000 BUILD_REGISTRY=10.43.0.50:5000 EDGE=gateway \
  PLATFORM_DOMAIN=preprod.example.com NETWORK_POLICIES=true   # the network fence
make render OIDC=true ARGOCD_URL=https://argocd.example.com \
  INFRARED_HOST=infrared.example.com   # Argo CD's sign-in through Infrared
make verify                             # the CI gate
scripts/compare-render.sh origin/main   # this tree's zero-value render against another ref's
```

`scripts/compare-render.sh <ref>` renders `<ref>` and this tree with the same
flags and fails unless every file `<ref>` renders is the same byte for byte,
or held no objects and is no longer rendered, and every file only this tree
renders holds no objects. Extra flags after the ref are passed to both renders
(e.g. `-flavor eks`); after `--`, to this tree's only (a field `<ref>` does not
know); after `--ref`, to `<ref>`'s only (what a renamed field was called
there).

`hack/render` (Go, stdlib only) implements the contract exactly; run it with
`-h` for every Data flag, or `-data file.json` to render from the same JSON
the operator uses. `scripts/verify.sh` renders both flavors, each with and without a build
registry (plus a non-ECR one), and checks: no template syntax or
`__cluster__` left, flavor-specific components, YAML parses, Application
conventions, the `infrared` Application's sources (chart pin first, the org's
values file as `$values`, nothing rendered into `values/`, the `$values` repo
allowed by AppProject `infrared`), every non-empty `components/*`
kustomization builds, builds is fully present with a registry (ECR login only
for ECR) and renders no objects without one, the registry inside the cluster
with `.Registry` and `.Stores` (Zot's chart, Service, Secrets and waits, the
store over `stores`, and builds pushed as `platform`) and nothing of it
without, Agent Substrate with `.Stores`, `.Registry` and `.SubstrateCapable`
(its four Applications and their layer label, every image by digest from the
pins, no PodMonitoring, its records and snapshots through `infrared-stores`,
atelet's image settings, the pull secret wherever it pulls, the
NetworkPolicies, the hooks and the ActorTemplates) and none of it without, the
metrics stack's remote write to the plane with `.Telemetry.URL` (and nothing of
it without, the rest byte for byte), its platform route and rules, VMSingle's
caps, the keep lists against every dashboard, and
kubeconform (`-strict`, Argo CD kinds against the public CRDs-catalog).

Bump upstream with `scripts/vendor-argocd.sh` / `scripts/vendor-kpack.sh`
(edit the version at the top), or by editing a chart `targetRevision`. Agent
Substrate: set the release's tag and commit in `scripts/substrate-images.json`,
run `scripts/vendor-substrate.sh --pin`, which takes each image's digest from
upstream's registry and vendors the manifests, then `make verify` and read
every vendored file's diff (the script's header says how, and that upstream
moves an install one minor release at a time).

### Checks on a running install

Three scripts check an install's monitoring end to end, its first agent run
on Amazon Bedrock (infrared-docs-internal ADR 0069 T11) and its figures
against its own records (ADR 0075 D12), against a named cluster and never
from CI, the way the fence, stores, tenancy and Product checks above run.
Each prints its numbered checks as `ok`, `FAIL`, `WARN` or `SKIP` with the
reason, and exits with the number of FAILs. The first two read the store,
vmalert and Alertmanager through the API server's proxy, Grafana through a
port-forward as its admin, and Infrared's API with the bearer token in a file
of one line, mode 600; no password or token is printed.

```bash
scripts/observability-check.sh <context> [--api <url>] [--token-file <file>] [--plane <home context> --platform <name>] [--alert-path] [--opt-out-test] [--only <n,...>]
scripts/bedrock-proof.sh <context> <api url> <org> [--token-file <file>] [--cloud-account <name> --account-id <id> --role-arn <arn> --region <r>] [--tiers <frontier>,<balanced>,<fast>] [--product <name>] [--kubectl-fallback] [--cloudwatch] [--plane <home context> --platform <name>] [--config <ir config>]
scripts/telemetry-truth-check.sh <context> [--platform <name>] [--kubectl-arg <arg>]... [--mask-tenants] [--only <n,...>]
```

`observability-check.sh`'s thirteen checks:

1. **stack up**: VMSingle, vmagent, vmalert, Alertmanager and Grafana are
   Ready; VMSingle answers `/health`; retention is `30d`; the data is on a
   claim (an emptyDir is WARN on k3s, FAIL on a cloud).
2. **targets**: `up` is 1 for the API and the operator through the scrape
   `infrared-metrics`, by the job label the series carry.
3. **series present**: every metric name the panels of every
   `grafana_dashboard` ConfigMap read (a name followed by a selector or a
   range, as `verify.sh` reads the Fleet dashboard) has a sample in the last
   10 minutes. On the template's own dashboards (`infrared-*`): lane A's new
   series SKIP until the operator release that brings them; series only a
   connected Mac, a runner pool, an agent run or a writer to this plane
   produces WARN; any other absence FAILs. The chart's own dashboards'
   absences are one WARN, since the template does not own them.
4. **label hygiene**: over the series that leave the install (the telemetry
   keep-list's names: `infrared_*`, `controller_runtime_*`, `workqueue_*`,
   `process_*`, `go_*`, `up`, `scrape_*`, `vmagent_*`, the two container
   series, `claude_code_*`, `localred_*`, by a `match[]` selector), not the
   stack's own series, no label value matches a token (`sk-ant-`, `irt_`,
   `ghp_`, `gho_`, `AKIA`, `xox[abp]-`), an email, or a path (`/Users/`,
   `/home/` but GKE's own `/home/kubernetes/`, `/private/`): ADR 0044's sweep
   as code. A match names the label, never the value.
5. **alert path** (`--alert-path`, with `--api` and `--token-file`): a
   synthetic alert for the platform org's first Product opens an Incident
   through the API within 90 seconds, and the same alert with an `endsAt`
   resolves it within the route's `group_interval`.
6. **platform route**: Alertmanager's root receiver is `infrared-platform`,
   a webhook to the API's `/v1/webhooks/alertmanager/_platform` (the name and
   the webhook from Alertmanager's status, the path from the metrics stack
   Application's rendered values, since Alertmanager redacts a webhook's
   URL). FAILs on today's installs until the install telemetry template lands.
7. **rules loaded**: vmalert lists every group of every VMRule, the
   operator's per-Product `infrared-slo-<product>` among them, and the
   platform VMRule `monitoring/infrared-platform` (SKIP until it lands).
8. **dashboards**: Grafana lists every dashboard ConfigMap by its uid,
   `infrared-fleet` among them, and each loads.
9. **Grafana's sign-in**: with Grafana's OAuth on, `/login/generic_oauth`
   answers 302 to the install's `/api/v1/oidc/authorize` (SKIP when off).
10. **telemetry out**: the Installation names a plane
    (`spec.observability.telemetry`), the Secret `monitoring/telemetry-token`
    is there, and the vmagent's accepted writes grow over 60 seconds, read
    from its own `/metrics` so the stack's vmagent and the `telemetry`
    component's both count; with `--plane` and `--platform`, the plane's
    store holds a sample of this install's under 2 minutes old
    (`infrared_install_info`, or `up` until lane A lands). SKIP when the
    Installation names no plane.
11. **opt-out** (`--opt-out-test`, with `--api`, `--token-file`, `--plane`
    and `--platform`): `PUT /v1/telemetry` off, then over 10 minutes the
    Secret stays gone and the plane's count of this install's writes stays
    flat; then on again, and a first accepted write within 3 minutes.
    Telemetry pauses for those 10 minutes, which it says first. SKIP while
    `GET /v1/telemetry` answers 404 (an API from before it, or, before
    Infrared 0.2.1-rc.199, its rollout flag off).
12. **backup**: on Google Cloud, the CronJob `metrics-backup`'s last success
    is under 26 hours old; SKIP where the copy does not render.
13. **Bedrock**: with `INFRARED_BEDROCK` on the operator,
    `infrared_model_calls_total{provider="bedrock"}` and
    `infrared_step_cost_usd_total{provider="bedrock"}` are above zero; SKIP
    when Bedrock is off, or until the series exist.

`bedrock-proof.sh`, on an install with Bedrock on (the Infrared chart's
`runner.bedrock.enabled`), in order: (1) adds the org's AWS CloudAccount
through the API when `--account-id` and `--role-arn` are given, skipped when it
exists, and waits up to 2 minutes for it to be Verified; (2) sets the org's
model tiers to `us.anthropic.claude-opus-4-6-v1`,
`us.anthropic.claude-sonnet-4-6` and
`us.anthropic.claude-haiku-4-5-20251001-v1:0` unless `--tiers` names others;
(3) sets the org's model provider with `ir org model-provider set --bedrock
--cloud-account <name> --region <r>`, and when this `ir` does not know the
command, prints the `kubectl patch organization` line and runs it only with
`--kubectl-fallback`; (4) creates the Product `hello-bedrock` with `ir product
create -f` from `scripts/testdata/hello-bedrock.yaml` and its starter beside
it, `hello-bedrock.zip` (one page and a README), one private repo on the
install's own forge and no build (a build needs a registry on the nodes,
which an EKS install has not), skipped when it exists;
(5) opens an issue on it with `ir issue create`, which starts the change-quick
run; (6) waits up to 15 minutes for its hydrate step to end; (7) asserts the
step's model is `us.anthropic.*`, its usage has output tokens and a cost, and,
from an operator that records them, its attempt's provider is `bedrock` with
forwarded model calls (SKIP on an older one), and that the install's store,
and the plane with `--plane` and `--platform`, count
`infrared_model_calls_total{provider="bedrock"}` (SKIP until the series
exist); (8) with `--cloudwatch`, reads `AWS/Bedrock` `OutputTokenCount` for
the step's model over the run's window, read-only with `--profile
darkshift-preprod`, and prints it beside the step's output tokens; (9) prints
the figures. The run then waits at triage: approving it on an EKS install
without a registry on the nodes fails at the build step. Without
`--token-file`, steps 1 and 2 are skipped and the rest goes through `ir`'s own
login at `<api url>` (`--config` passes a config file through). It spends one
agent step on the org's Bedrock account.

Until the install telemetry work lands (ADR 0069, lanes A to D), on today's
installs check 3 SKIPs lane A's series, check 6 FAILs (the gap it names),
check 7 SKIPs the platform VMRule, check 10 SKIPs on a full-stack install
(its Installation names no plane), check 11 SKIPs on the 404, and check 13
SKIPs the series.

`telemetry-truth-check.sh` compares, org by org, what an install's records say
(`kubectl get`, read-only) with what its own metrics store says, for the
figures read from the records at each scrape (ADR 0075 D7 and D8), and prints
a table of each org's figures, the records' beside the store's, before its six
checks: (1) AgentWorkflowRuns by org, workflow and phase against
`infrared_runs`; (2) Releases by org, Product and phase against
`infrared_deployments`; (3) ReleaseCuts against `infrared_releases`; (4) the
`status.buildCounter` of each Product's kpack Images, in the namespace its org
builds in, against `infrared_builds`; (5) Users against `infrared_users`, each
org's Products and their environments against `infrared_org_products` and
`infrared_org_environments`, and each org's kind against `infrared_org_info`;
(6) 30 days of agent-step spend by org from the runs' records against the
`increase_pure` of `infrared_step_cost_usd_total`, within 5 percent, else a
WARN, never a FAIL (an attempt carries no time of its own, so it is dated at
its round's or its step's finish). It counts the records the operator's way
(an org is its namespace less `ir-org-`, a record with no phase is Queued or
Pending, a row that no record carries has no sample) and reads each series as
`max` by its own labels, so several operator replicas count once. Checks 1 to
5 must be equal: each read brackets a scrape of the operator between two reads
of the records, and a row that is not equal is read again after 60 seconds
(95 when builds differ) before it FAILs. The series are the install's own, by
`platform`: `--platform`, else the Installation's telemetry platform, else the
external label of the stack's VMAgent, else the context's cluster name.
`--kubectl-arg` (repeatable) adds an argument to every `kubectl` call, such as
`--server` and `--tls-server-name` for a cluster reached by its address;
`--mask-tenants` prints an org a self-service sign-up made, or whose kind is
tenant, as `tenant-<the first 6 hex of the SHA-256 of its name>`, and its
workflows and Products hashed the same way. It writes nothing, needs no token
and uses no port-forward. Until the operator release that brings these series
runs on an install (ADR 0075 lane A), checks 1 to 5 SKIP and check 6 runs.

## Cutting a version

1. Merge to `main` with `make verify` green.
2. Tag `vX.Y.Z` (semver) on that commit and push the tag. Tags are
   immutable: never move one.
3. Set infrared-chart's `gitops.templateVersion` to the tag in the chart's
   next release, in the same change as the operator image that can render it
   (a template that names a newer Data field needs an operator that has it).
   The chart's default always names a released tag, never a commit; the
   operator renders the version the API hands it from that value. Existing
   installations keep the version they were bootstrapped with; the rendered
   repo is theirs from then on.

Breaking the rendering contract or the Data fields is a major version.
