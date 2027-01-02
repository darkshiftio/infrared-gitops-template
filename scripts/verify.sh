#!/usr/bin/env bash
# =============================================================================
# The gate for infrared-gitops-template. Runs locally (`make verify`) and in CI.
# =============================================================================
# It renders the template for both cluster flavors, each with and without a
# build registry, with hack/render (the same contract the operator implements)
# and asserts, on the rendered trees:
#   - the render tool builds, is gofmt-clean, vets and passes its tests, and
#     calls no known vulnerability (govulncheck, pinned below), in a module or
#     in the standard library of the Go that go.mod's toolchain line names
#   - no template syntax or __cluster__ segment survives rendering
#   - aws-load-balancer-controller exists on eks and not on k3s
#   - every file parses as YAML
#   - every Application under registry/ is labelled
#     app.kubernetes.io/part-of=infrared-gitops, and every component carries a
#     sync wave, a retry block and SkipDryRunOnMissingResource
#   - every Application names its layer with infrared.darkshift.io/layer, one
#     infrared-api knows, but the root and the ten on main, which keep their
#     files byte for byte and take their layer from their names
#   - the infrared Application takes the chart first (the operator reads its
#     pin as the first numeric targetRevision) and the org's values file from
#     this repo as $values; nothing renders into the org's values/ directory
#   - every kustomization under components/ that holds objects builds
#   - the controllers' lane at the Kubernetes API (components/api-priority): the
#     lane comes before the rule that names it, is not one of Kubernetes' own,
#     and takes the Lease requests of the platform's namespaces alone, each one
#     some Application deploys into, never every service account's
#   - builds: with a build registry the Application, builder and credential
#     jobs are there (ECR login only for an ECR registry); without one no file
#     of it holds an object
#   - the edge: with Edge gateway (a variant rendered from a -data file, as the
#     operator passes it) Envoy Gateway, the origin issuer, external-dns, the
#     platform's tokens and the edge's Gateway, certificate and routes are
#     there and wired to each other; without it no file of them holds an object
#   - the platform domain on a Cloudflare token of its own (DomainTokenKey,
#     infrared-docs-internal ADR 0063): two copies of a token, two
#     OriginIssuers and two certificates in the edge, the zones' listener on
#     edge-domain-tls and Infrared's own on edge-tls, and a second
#     external-dns, external-dns-domain, on that token, beside external-dns in
#     its namespace; the key changes only those files, the store's and the
#     routes' comments, the README and the infrared Application, and it needs
#     a gateway edge with a platform domain; without it every gateway variant
#     keeps one token, one issuer and one certificate, and nothing of
#     external-dns-domain holds an object
#   - the edge behind a Cloudflare Tunnel (TunnelID, infrared-docs-internal
#     ADR 0064): Envoy on no host port behind the ClusterIP Service edge; the
#     edge's certificate from a certificate authority inside the cluster (a
#     self-signed Issuer, the CA Certificate edge-ca, the CA Issuer edge-ca),
#     no OriginIssuer and no Cloudflare token, the domain's own token unread;
#     cloudflared beside Envoy, its credentials copied through
#     infrared-platform, its image by digest, two replicas on two nodes, its
#     routes rendered for each case (Infrared's name, the tunnel's hostnames,
#     the platform domain's wildcard, then 404, custom hostnames or not), in
#     waves after the Gateway; no external-dns, external-dns-domain or origin
#     issuer, nor their components; the tunnel changes only the edge's files,
#     those it leaves out, the store, the README and the infrared Application,
#     which carries it; and hack/render refuses a tunnel without a gateway
#     edge, an id that is no lower-case UUID, and a key no Secret takes
#   - the private edge (PrivateEdge, infrared-docs-internal ADR 0100): the
#     tunnel's edge without cloudflared: Envoy on no host port behind the
#     ClusterIP Service edge, the certificate edge from the authority inside
#     the cluster, no OriginIssuer, no copy of any token and no cloudflared;
#     no external-dns, external-dns-domain or origin issuer, nor their
#     components; the store admits the edge's namespace and not external-dns;
#     with the fence, Envoy admits no one from outside the cluster; on the
#     gateway's Data it changes exactly the files the tunnel changes but the
#     edge's kustomization and tunnel.yaml, the edge's built objects are the
#     tunnel's but cloudflared's four, and the platform domain's own token
#     stays unread; PrivateEdge false renders every file as none does; the
#     infrared Application carries installation.privateEdge: true; and
#     hack/render refuses it without a gateway edge, with a tunnel and with
#     custom hostnames (and its tests prove that, were either there, every
#     file renders as the private edge alone)
#   - the edge's proof (EdgeProofSecret, workspace TODO 473, F4;
#     infrared-docs-internal ADR 0066 D2), on the nodes' ports and behind a
#     tunnel: the infrared route's first rule takes the API's paths alone
#     (/api and the two OpenID discovery paths, never /mcp or /ext/) through
#     the HTTPRouteFilter infrared-edge-proof, which stamps
#     X-Infrared-Edge-Proof from the Secret's key credential over any copy, in
#     wave -1 and pruned last; no filter on that rule removes the header; the
#     rest goes to the UI as before; the ClientTrafficPolicy edge strips a
#     client's copy before routing and holds the removals alone; the edge's
#     wait asks for the filter's CRD; the field changes only the edge's
#     routes, gateway and wait and the README; without it no gateway variant
#     has a filter or a second rule; and hack/render refuses it without a
#     gateway edge or an Infrared host, and with a name no Secret takes
#   - every gateway edge's ClientTrafficPolicy edge strips a client's
#     X-Infrared-Checked before routing, on every listener, and its wait asks
#     for the kind's CRD
#   - how often one visitor may ask (VisitorLimit), behind a tunnel with
#     Infrared's own name on the edge, and counted alone with that name kept
#     off: the BackendTrafficPolicy edge keeps no request timeout and holds
#     each value of the header to the zones' figure a minute, the addresses
#     in Spare left out; edge-infrared holds the listener infrared-https to
#     Infrared's figure, only where the edge serves that name; Envoy's own 429
#     is put in words and an app's is not; Envoy counts before the sign-in
#     check; the field changes only the edge's gateway and the README, and
#     with ZoneEdges the zone edge's gateway too; without it no gateway
#     variant has a limit, that second policy or an order of filters; and
#     hack/render refuses it without a gateway edge, on the private edge, and
#     with a header, a figure or an expression the edge could not take
#   - a workload cluster's own edge has no request timeout either, with the
#     limit and without
#   - a tunnel beside the nodes' own ports (TunnelMode beside,
#     infrared-docs-internal ADR 0090, workspace TODO 745): the edge renders
#     as without a tunnel (host ports, the Origin CA, external-dns, the origin
#     issuer), the store admits external-dns, and cloudflared runs beside it
#     with its routes, first match wins: the Let's Encrypt challenge path to
#     Envoy's plain HTTP, Infrared's name, the tunnel's hostnames, the
#     platform domain's wildcard, then cloudflared's 404, none with a caPool,
#     and no edge-ca volume; the fence admits cloudflared on 10080 too; beside changes only
#     cloudflared, the edge's comments and kustomization, the store's comment,
#     the README and the infrared Application, which carries mode beside;
#     with TunnelPublish the Gateway edge carries external-dns's target
#     annotation under both prefixes, <id>.cfargotunnel.com, and nothing else changes but
#     comments and the infrared Application; no other variant has the
#     annotation
#   - Infrared's name kept off the edge (SignInPrivate, ADR 0090): no
#     listener infrared-http or infrared-https, no infrared-http parent on
#     https-redirect, no route infrared, no name for it on the certificate
#     edge (none at all on the platform domain's own token), no cloudflared
#     route for it behind or beside a tunnel, and no edge's proof; Grafana's
#     sign-in still names it; the infrared Application carries it
#   - the tunnel's hostnames (TunnelHostnames, ADR 0090, workspace TODO
#     745): each name with a listener of its own gets a route of its own,
#     which reaches Envoy by that name (originServerName), after Infrared's
#     and before the platform domain's wildcard, so no connection cloudflared
#     reuses carries another name's TLS name, alone or beside; a name listed
#     nowhere gets cloudflared's 404; the infrared Application carries them;
#     they change only cloudflared and the infrared Application, an empty
#     list renders as none, and without hostnames, custom hostnames or a
#     tunnel beside cloudflared renders byte for byte as v0.1.27 did
#   - cloudflared's own check of every rendered config (cloudflared tunnel
#     ingress validate), and which rule each kind of name matches (ingress
#     rule): beside, with the tunnel's hostnames, and behind the tunnel alone
#     with a custom hostname listed, every listed name its own route and an
#     unknown name the 404; where cloudflared is installed; the gate says so
#     where it is not; and hack/render refuses a mode other than
#     beside, beside without a tunnel, publish without beside, the private
#     sign-in without a gateway edge, an Infrared host or a platform domain,
#     the private sign-in with the edge's proof, and hostnames without a
#     tunnel, not lower-case DNS names, wildcards, twice, Infrared's own name
#     or more than 100
#   - the stores: with Stores, CloudNativePG and one Postgres instance on one
#     20Gi volume (Linode's Retain class on Linode), with a role and a database
#     each for seaweedfs and substrate, and with Agent Substrate substrate_v1's
#     two NOLOGIN roles, a login in each, its database and schema; SeaweedFS
#     across the nodes with every file on two of them, its filer metadata in
#     that Postgres, the buckets ate-snapshots and registry with an identity
#     each (with Agent Substrate a second one, ate-snapshots-v1, for
#     ate-snapshots) and no key in the repo; without Stores, no object of them
#   - one node (StoresSingleNode, with Stores): SeaweedFS runs one master, one
#     volume server, one filer and one S3 gateway and writes every file once,
#     and only its Application, the repo's README and the infrared Application,
#     which carries stores.singleNode, change; without Stores nothing changes
#   - only the Postgres Cluster and, with Forge gitea, Gitea's volume name a
#     Linode volume class, and only on Linode: each makes one volume
#   - the infrared Application carries the operator's image registry and pins,
#     and exactly the install's settings that are set: the edge and its
#     previews in gateway mode, the stores, the backup bucket, the components
#     left out, and Gitea with its admin Secret for Forge gitea
#   - order: a component that needs another one's webhook or store waits for it
#     in a PreSync hook, and an object a webhook admits has a sync wave of its
#     own in its component (the edge race of a first install)
#   - every chart or repo a platform Application pulls from is a source of the
#     AppProject platform, and nothing renders a LoadBalancer Service
#   - the infrared chart's repository is InfraredChartRepo, carried as the
#     chart's gitops.chartRepository, and the template registers none of it
#     with Argo CD (the operator does, with the pull secret's credential)
#   - the registry token (RegistryToken): the infrared Application carries
#     registryToken and names no pull secret; Substrate's images all come from
#     SubstrateRegistry by the pins' tags and digests, none from ghcr; the pull
#     secret's copies refresh every 5 minutes, and every hour without it
#   - nothing renders where the org's own files live (products/, product-*,
#     products-project.yaml, values/)
#   - with Edge "" or traefik, a platform domain, Infrared's host, a cloud and
#     the preflight's result change nothing: the render equals the plain one;
#     a backup bucket without the stores, and Forge gitea, change only the
#     infrared Application's values
#   - the registry inside the cluster, with Registry and Stores: Zot's
#     Application (chart, image by digest, one replica replaced not rolled, its
#     Service pinned to Registry's address, the operator's Secrets mounted and
#     never rendered, S3 keys from the store infrared-stores), zot-base's
#     config, the waits before Zot, and the store over stores; builds push the
#     builder as platform, by address, with kpack/infrared-builder; without
#     both, no object of them; Registry alone changes only the infrared
#     Application
#   - Agent Substrate 1.0, with Stores, Registry and SubstrateCapable together
#     and only then: four Applications, waves 20 to 23, labelled
#     infrared.darkshift.io/layer: agent-runtime, each making its namespace;
#     the CRDs at ate.dev/v1 alone, and a PreSync hook that deletes only a
#     Substrate CRD that does not serve v1; every image by digest, Substrate's
#     own upstream's v1.1.0 from scripts/substrate-images.json (or the same
#     tags and digests from SubstrateRegistry), nothing left to ko, no
#     PodMonitoring; snapshots at s3://ate-snapshots/v1 as the S3 identity
#     ate-snapshots-v1 on the objectstore-plugin sidecars alone, and records in
#     the platform's Postgres database substrate_v1 as its two logins, copied
#     through infrared-stores, nothing copied of what Substrate before 1.0
#     used; the API's settings as ate-setup writes them; atelet's args
#     upstream's, pulling localhost images from the registry inside the
#     cluster, with GKE's image credential provider on GKE alone; no version
#     label; the API's one bootstrap owner and the router's one client
#     Infrared's operator, the identity provider the API's issuer; the -v1
#     pools, no userAnnotations, no credential provider; the egress gateway
#     dialing no loopback, link-local or metadata address, and restarting with
#     its settings; gVisor's fixed release for every new sandbox and no earlier
#     one; the pull secret
#     wherever Substrate pulls; the NetworkPolicies that admit only Infrared's
#     operator, Substrate and the platform's jobs, the router on its TLS ports;
#     the hooks that make the CAs and pools once, wait, and make the Postgres
#     grants before the API; no WorkerPool and no test actors; and the
#     preflight's yes alone, without the stores or the registry, changes no
#     file
#   - Substrate's test actors: Agent Substrate 1.0 has none, so
#     substrate-test-actors in Disabled changes nothing but the infrared
#     Application, which never carries the name and carries
#     substrate.testActors: true with the stores and a registry exactly when
#     the name is absent
#   - Infrared's code index, with the image registry and its pin among the
#     images (INFRARED_IMAGES, code-index), as the chart hands it over with
#     codeIndex.enabled: its Application (wave 41, layer infrared, namespace
#     code-index under Pod Security restricted); one replica replaced not
#     rolled, both containers not root on a read-only filesystem, the image the
#     pin names, the cache on an emptyDir, its settings and credential Secrets
#     and its sources ConfigMap optional, the install's own token and mirrors
#     (code-index-git-credentials) beside the App, optional, four keys of it
#     and no more; the Service code-index on 8080; a
#     NetworkPolicy that admits
#     infrared-api's pods alone; its record and its GitHub App copied from the
#     install's infrared-platform-tokens through infrared-platform, which then
#     admits code-index, after a wait for that store; with a pull secret, its
#     copy too; the infrared Application carrying codeIndex and
#     platformTokens.existingSecret; and without both, no object of it, and the
#     pin alone changes nothing
#   - Valkey, Infrared's API's shared cache (Valkey, as INFRARED_CACHE_VALKEY;
#     infrared-docs-internal ADR 0122), rendered off and on: its Application
#     (wave 41, layer infrared, namespace infrared-cache under Pod Security
#     restricted, the resources finalizer); one replica replaced not rolled,
#     Valkey 9.2.2 on Alpine by digest, not root on a read-only filesystem
#     with every capability dropped and no ServiceAccount token, no volume at
#     its working directory, --save '' and --appendonly no, --maxmemory 256mb
#     and allkeys-lru, requests and a memory limit above maxmemory; its
#     password read from the Secret valkey-auth's mount, never an argument or
#     the environment, and made once by a PreSync hook that waits for
#     External Secrets' webhook; the Service valkey on 6379; a fence that
#     admits infrared-api's pods alone on 6379 and lets Valkey out nowhere;
#     the store infrared-cache reading valkey-auth alone, for the Infrared
#     namespace alone, and the copy infrared-valkey there, after it; the
#     infrared Application never carrying it; alone, it changes Valkey's
#     files and the repo's README and nothing else; left out by Disabled,
#     its Application alone; and off, no object of it
#   - metrics: on k3s with the stores VMSingle's data on an emptyDir of 10Gi
#     and no claim (a request of no space), except on Google Cloud; otherwise
#     its 10Gi claim as before; and nothing else in the stack asks for a claim
#   - the metrics store's size (MetricsStorage, infrared-docs-internal ADR
#     0075, lane H): on each branch above, the claim or the emptyDir takes the
#     size, and only the victoria-metrics-k8s-stack Application changes,
#     nothing in it but VMSingle's storage and its comments; unset, every
#     variant keeps 10Gi; and hack/render refuses a size the operator never
#     hands over (no space, a fraction, a decimal unit, no unit)
#   - telemetry (ADR 0044): with a telemetry URL in the -data file and the
#     metrics stack left out, one vmagent that writes to that URL as that
#     platform; with the stack on, or without a URL, nothing of it. That
#     vmagent scrapes the kubelet's cAdvisor series every 10 s and its other
#     jobs every 30 s, and its jobs infrared and vmagent keep only the series
#     the Fleet dashboard names and a few beside them: every name the
#     dashboard reads for those jobs is kept, and a registry's other families
#     are not. The metrics stack, wherever it renders, gives vmagent the
#     external labels cluster and platform (the install's name), keeps the
#     platform the API sets on its own telemetry writes, and the Fleet
#     dashboard groups by platform; the chart passes all of it through its tpl
#   - install telemetry (infrared-docs-internal ADR 0069): with the stack on
#     and a telemetry URL, the stack's own vmagent gets a second remote write
#     to that URL with the token of the Secret telemetry-token, a disk buffer
#     and write relabeling that keeps exactly the telemetry component's keep
#     list by job (and nothing of the kubelet's, kube-state-metrics' or the
#     stack's own families), its own write series name the URLs, and its
#     platform label is the install's
#     registered name; without a URL nothing of it renders and the stack is
#     the same but for that, byte for byte. On every install: VMSingle's caps
#     on labels a series and new series an hour and a day; the Alertmanager's
#     root route to the API's platform receiver with the operator's token
#     mounted, which the org routes merge into, an alert about an org's own
#     namespace and no Product kept on it, and a builds namespace's
#     waiting or unready pods routed to none; every rule group, the chart's and
#     the template's, on this install's own series alone (params.extra_filters),
#     and no VMRule outside the stack; the VMRule infrared-platform
#     (the API, the operator, the store, the conformance runs, and with a URL
#     the writes), every rule with severity and infrared_platform and none
#     with infrared_product, the conformance runs' two (a run 30 minutes past
#     its time limit, no pass in 36 hours) on the operator's series alone, at
#     once and with no absent(), so a series no run has written alerts
#     nothing, the metrics' copy's alerts labelled the same; the
#     Fleet dashboard split by provider with its model-call row, and the
#     installs dashboard; the keep lists (the component's and the stack's
#     write relabeling) keep every series every dashboard names; the chart
#     passes all of it through its tpl
#   - backups, with a backup bucket: the buckets copied hourly, kept 7 days,
#     with the platform's backup keys, under the install's name or
#     .Backup.Prefix; with .PostgresArchive.Enabled as well, Postgres's WAL
#     and a daily base backup through the Barman Cloud plugin, and without it
#     (the default) nothing of the plugin, the ObjectStore, the ScheduledBackup
#     or Postgres's key copy; without a bucket, no backup object
#   - backups on Google Cloud Storage (.Backup.Provider gcs): the mirror and
#     the copy back use rclone's own backend as the ServiceAccounts
#     seaweedfs-backup (rendered beside the CronJob) and stores-restore, which
#     the cluster grants the bucket's role through Workload Identity; no key
#     Secret, ExternalSecret or endpoint in stores, the WAL archive refused;
#     the other providers render as before
#   - the backups' settings (.Copies, .PostgresArchive): the mirror's and
#     Postgres's schedules and retentions as set, today's when not; with
#     recipients, no bucket or identity of their own: the mirror's run mark
#     names the newest complete backup under <prefix>/backups/ (a run of the
#     mark's script against a fake bucket proves which), and the Postgres role
#     substrate's Secret is copied into the Infrared namespace for the backup's
#     dump through infrared-stores, which then renders even without a
#     registry; Zot's retention as set (.RegistryRetention); the archive's
#     server name (.PostgresServerName); and the backup key's Secret and keys
#     (.Backup.Credentials), whose defaults sent explicitly render the same
#     files as none
#   - a restore (.Restore): Postgres starts empty, with no index reset; the
#     stores-restore Application's one Job waits for the mark postgres, which
#     the Infrared chart's restore Job sets once the backup's dumps are back,
#     then copies every bucket back without overwriting and marks buckets in
#     stores/restore-stores; SeaweedFS waits for postgres, Zot and Substrate
#     for the buckets, and the mirror copies nothing until they are back; a
#     restore changes only those files, and the infrared Application never
#     carries it
#   - each of the new settings without the stores changes only the infrared
#     Application, or nothing
#   - a component named in Disabled renders its Application to comments only,
#     and nothing else changes but the repo's README.md and the infrared
#     Application's components.disabled
#   - Grafana's sign-in through Infrared (infrared-docs-internal ADR 0053):
#     with OIDC, GrafanaURL and InfraredHost, the metrics stack's Grafana takes
#     generic OAuth from Infrared (the browser at Infrared's address, Grafana's
#     own calls on the API's Service in InfraredNamespace, the role from
#     infrared_platform_role, the login form off, basic auth left on for the
#     admin the dashboards' and datasources' sidecars reload Grafana as)
#     and the client's secret from the Secret infrared-oidc-grafana, never in
#     grafana.ini; the grafana chart takes the values; with any of the three
#     unset nothing changes, and a GrafanaURL with a trailing slash, a query or
#     no scheme is refused
#   - Argo CD's sign-in through Infrared (ADR 0053, workspace TODO 364): with
#     OIDC, ArgoCDURL and InfraredHost, the argocd Application's patches give
#     argocd-cm Argo CD's address as its url and an oidc.config at Infrared's
#     issuer (the client argocd, its secret a reference to the Secret
#     infrared-oidc-argocd, PKCE, a refresh 5 minutes early), and
#     argocd-rbac-cm the group platform-admin as role:admin and no default
#     role, never admin.enabled or dex.config; beside the fence, in one list;
#     built as Argo CD's repo server builds it (the Application's patches
#     appended to the kustomization's own) they change those two ConfigMaps
#     alone, and an Argo CD that no longer ships argocd-rbac-cm fails the
#     build; with any of the three unset nothing changes, and an ArgoCDURL
#     with a trailing slash, a query, a fragment, a user or no scheme is
#     refused
#   - Grafana's own metrics and local admin (workspace TODO 794, TODO 1553):
#     wherever the metrics stack renders, at every stage of the metrics' door,
#     Grafana's /metrics takes basic auth from the Secret grafana-metrics
#     through its environment, never grafana.ini, and vmagent's scrape of
#     Grafana sends the same; grafana.admin.existingSecret names grafana-admin,
#     omitting the chart's own Secret and checksum/secret so two renders of the
#     chart are byte-for-byte identical, while grafana and its two sidecars read
#     grafana-admin; the PreSync hook grafana-metrics-prepare makes both Secrets
#     once in monitoring, never replacing them, its image by digest; and the
#     chart takes all of it through its tpl
#   - the network fence (infrared-docs-internal ADR 0066 D1): with
#     NetworkPolicies, every platform namespace a component makes has its
#     ingress policy, whose first rule admits the platform alone (no org's
#     namespace, no zone); the webhooks' ports admit the control plane;
#     Envoy admits Cloudflare, cloudflared, the operator and vmagent alone,
#     and behind a Cloudflare Tunnel (ADR 0064) no one from outside the
#     cluster, with no policy for the namespaces the tunnel leaves out; the
#     stores their own callers alone; Argo CD's six policies, patched, admit
#     no org's namespace; the infrared Application carries the setting; alone,
#     it changes only the Applications that carry it
#   - the bucket media (MediaStore, infrared-docs-internal ADR 0087 D4): with
#     the stores, SeaweedFS makes the bucket media; the identity media reaches
#     it alone and storage-reader only lists each bucket; their keys reach the
#     API's namespace alone, through infrared-stores; media joins the hourly
#     copy and the restore; and the stores' fence admits the API's pods on
#     8333. Against the store volume only those files change, the infrared
#     Application never carries it, without the stores nothing changes, and
#     hack/render refuses any other value
#   - the stores' org layout and the registry's pause (StoresOrgLayout and
#     RegistryPaused, infrared-docs-internal ADR 0087 D2, D3, D7): with the
#     stores and the registry, the layout renders zot-base with no
#     rootdirectory and nothing else of its config changed (with pulls by
#     identity, its rules too), Zot's pods annotated with their root, and the
#     builder under platform/images/, and nothing of Agent Substrate 1.0;
#     the pause renders Zot's replicaCount 0 and nothing else;
#     against both off only those files change, and without the stores and
#     the registry neither changes anything
#   - the stores' applier (StorePaths and StoresMigration, ADR 0087 D5 to D7,
#     D10): with the stores, the CronJob stores/seaweedfs-paths, daily and
#     suspended while a migration runs, Forbid and no retries; its Role on the
#     three ConfigMaps by name; the token in the sidecar journal alone, the S3
#     keys and, under mutual TLS, the client certificate in the container weed
#     alone; inside the stores' fence; only the applier's files change, and
#     without the stores nothing; the scripts never move or rename a file,
#     every curl in them has a connect timeout and a time limit, and
#     scripts/store-applier-test.sh runs them against a pretend SeaweedFS and
#     API: nothing deleted before its copy is verified at its new path, a
#     failed or mismatched copy leaves the source, a call that stalls times
#     out and fails its step, a stopped run resumes, a move leaves the
#     registry's stale upload sessions where they are and the sweep deletes
#     them and nothing else, and the path rules, purges and log prune as the
#     operator's contract says
#   - kpack (workspace TODO 1053): the build is the vendored release with its
#     webhook's memory limit at 512Mi, and nothing else changed
#   - kubeconform accepts all of it (-strict; CRD kinds are checked against the
#     public CRDs-catalog schemas, Agent Substrate's against its vendored CRDs,
#     and kinds neither has are skipped)
#
# Needs: go, kubectl, kubeconform, yq (mikefarah v4). Network for kubeconform's
# schemas, and for govulncheck and its vulnerability database.
# =============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd)"

for tool in go kubectl kubeconform yq; do
  command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 1; }
done

fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }
ok() { echo "ok:   $*"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- render tool ---------------------------------------------------------------
unformatted="$(gofmt -l hack)"
[ -z "$unformatted" ] && ok "gofmt" || bad "gofmt: $unformatted"
go vet ./... && ok "go vet" || bad "go vet"
go test ./... >/dev/null && ok "go test" || bad "go test"
# govulncheck exits 3 when the render tool calls a known vulnerable function;
# a finding in a package or module it does not call passes. To fix one, move
# go.mod's toolchain line to the Go release that fixes it (CI's setup-go
# installs that line), or go get the module at its fixed version.
govulncheck_version=v1.9.0
if go run "golang.org/x/vuln/cmd/govulncheck@$govulncheck_version" ./... >"$work/govulncheck.txt" 2>&1; then
  ok "govulncheck $govulncheck_version"
else
  cat "$work/govulncheck.txt" >&2
  bad "govulncheck $govulncheck_version: a known vulnerability the render tool calls, or the scan could not run (above)"
fi
go build -o "$work/render" ./hack/render

# --- render ----------------------------------------------------------------------
# The gateway variant's Data, as the operator passes it: camelCase for the older
# fields, Go names for the newer, images from a registry other than the chart's,
# and a commit SHA for the template version.
gw_domain=preprod.example.com
gw_host=infrared.preprod.example.com
cat >"$work/gateway.json" <<EOF
{
  "orgName": "demo-org",
  "gitopsRepoOwner": "demo-org",
  "gitopsRepoName": "gitops",
  "gitopsRepoURL": "https://github.com/demo-org/gitops",
  "defaultBranch": "main",
  "templateVersion": "0123456789012345678901234567890123456789",
  "infraredVersion": "v0.1.0",
  "infraredChartRepo": "ghcr.io/darkshiftio/charts",
  "infraredChartVersion": "0.1.0",
  "infraredNamespace": "infrared",
  "imagePullSecret": "infrared-pull",
  "Edge": "gateway",
  "PlatformDomain": "$gw_domain",
  "InfraredHost": "$gw_host",
  "ImageRegistry": "ghcr.io/demo-org",
  "Images": {
    "operator": {"tag": "v0.1.0", "digest": "sha256:0000000000000000000000000000000000000000000000000000000000000001"},
    "api": {"tag": "v0.1.0", "digest": "sha256:0000000000000000000000000000000000000000000000000000000000000002"},
    "ui": {"tag": "v0.1.0", "digest": "sha256:0000000000000000000000000000000000000000000000000000000000000003"},
    "mcp": {"tag": "v0.1.0", "digest": "sha256:0000000000000000000000000000000000000000000000000000000000000004"},
    "runner": {"tag": "v0.1.0", "digest": "sha256:0000000000000000000000000000000000000000000000000000000000000005"},
    "agent": {"tag": "v0.1.0", "digest": "sha256:0000000000000000000000000000000000000000000000000000000000000006"}
  },
  "Cloud": "linode",
  "SubstrateCapable": false
}
EOF

# The gateway variant off Linode (Cloud ""): the same edge on a cluster that
# does not bring the Gateway API CRDs itself, such as GKE, where Envoy's chart
# installs them (Google Cloud run 1, 2026-10-07).
# It also serves custom hostnames (Cloudflare for SaaS), as infrared-cp-google does.
yq -p json -o json '. + {"Cloud": "", "CustomHostnames": true, "ACMEEmail": "alerts@example.com"}' "$work/gateway.json" >"$work/gateway-nocloud.json"

# The platform domain in a Cloudflare zone of its own (ADR 0063), a hosted
# plane's shape: its tenants' domain apart from Infrared's own name, which the
# wildcard does not cover. Once on the one token, as before (gateway-zones),
# and once on a token of its own (gateway-split), with the DomainTokenKey the
# operator hands over. The two differ in that key alone.
split_domain=example.net
split_host=infrared.example.com
split_key=cloudflare-domain-api-token
yq -p json -o json '. + {"PlatformDomain": "'"$split_domain"'", "InfraredHost": "'"$split_host"'"}' "$work/gateway.json" >"$work/gateway-zones.json"
yq -p json -o json '. + {"DomainTokenKey": "'"$split_key"'"}' "$work/gateway-zones.json" >"$work/gateway-split.json"

# The edge behind a Cloudflare Tunnel (ADR 0064), with the tunnel's id and its
# credentials key as the operator hands them: the gateway's Data; the hosted
# plane's shape, its tenants' domain on a token of its own, which the tunnel
# leaves unread, with a credentials key of its own; and custom hostnames,
# which still end in cloudflared's 404: a custom hostname reaches Envoy only by
# a route of its own (the tunnel's hostnames, below). The cases with one name
# alone are below.
tn_id=6ff42ae2-765d-4adf-8112-31c55c1551ef
tn_key=cloudflare-tunnel-credentials
yq -p json -o json '. + {"TunnelID": "'"$tn_id"'", "TunnelCredentialsKey": "'"$tn_key"'"}' "$work/gateway.json" >"$work/tunnel.json"
yq -p json -o json '. + {"TunnelID": "'"$tn_id"'", "TunnelCredentialsKey": "tunnel-saas2"}' "$work/gateway-split.json" >"$work/tunnel-split.json"
yq -p json -o json '. + {"TunnelID": "'"$tn_id"'", "TunnelCredentialsKey": "'"$tn_key"'"}' "$work/gateway-nocloud.json" >"$work/tunnel-custom.json"

# The edge's proof (workspace TODO 473, F4; ADR 0066 D2), with the Secret's
# name as the Infrared chart names it: on the nodes' ports (the gateway's
# Data), and on the hosted plane's shape behind its tunnel.
proof_secret=infrared-edge-proof
yq -p json -o json '. + {"EdgeProofSecret": "'"$proof_secret"'"}' "$work/gateway.json" >"$work/gateway-proof.json"
yq -p json -o json '. + {"EdgeProofSecret": "'"$proof_secret"'"}' "$work/tunnel-split.json" >"$work/tunnel-proof.json"

# A tunnel beside the nodes' own ports (ADR 0090, workspace TODO 745), with its
# mode as the operator hands it: the home's shape, custom hostnames off Linode
# (gateway-nocloud's Data), alone and publishing the edge's names to the
# tunnel; and on the platform domain's own token, both external-dns beside it.
# Infrared's name kept off the edge (ADR 0090), a name outside the platform
# domain as the home's private one is: on the nodes' ports alone, on the
# platform domain's own token, behind the tunnel alone (the plane's shape) and
# beside it, publishing (the home's end state).
priv_host=infrared.demo.private.example.com
yq -p json -o json '. + {"TunnelID": "'"$tn_id"'", "TunnelCredentialsKey": "'"$tn_key"'", "TunnelMode": "beside"}' \
  "$work/gateway-nocloud.json" >"$work/beside.json"
yq -p json -o json '. + {"TunnelPublish": true}' "$work/beside.json" >"$work/beside-publish.json"
yq -p json -o json '. + {"TunnelID": "'"$tn_id"'", "TunnelCredentialsKey": "'"$tn_key"'", "TunnelMode": "beside"}' \
  "$work/gateway-split.json" >"$work/beside-split.json"
yq -p json -o json '. + {"InfraredHost": "'"$priv_host"'"}' "$work/gateway.json" >"$work/private-off.json"
yq -p json -o json '. + {"SignInPrivate": true}' "$work/private-off.json" >"$work/private.json"
yq -p json -o json '. + {"SignInPrivate": true}' "$work/gateway-split.json" >"$work/private-split.json"
yq -p json -o json '. + {"SignInPrivate": true}' "$work/tunnel-split.json" >"$work/tunnel-private.json"
yq -p json -o json '. + {"InfraredHost": "'"$priv_host"'", "SignInPrivate": true}' "$work/beside-publish.json" >"$work/beside-private.json"
# The tunnel's hostnames (ADR 0090, workspace TODO 745), as the operator hands
# them, sorted: beside the home's shape, with custom hostnames and the
# previews, a custom hostname moved onto the tunnel and two names a gitops repo
# outside the template serves; the same publishing, with Infrared's name kept
# off the edge; and behind the tunnel alone with custom hostnames, one of them
# listed.
tn_hosts='["hive.football","hooks.example.org","support.example.org"]'
yq -p json -o json '. + {"TunnelHostnames": '"$tn_hosts"'}' "$work/beside.json" >"$work/beside-hosts.json"
yq -p json -o json '. + {"TunnelHostnames": '"$tn_hosts"'}' "$work/beside-private.json" >"$work/beside-hosts-private.json"
yq -p json -o json '. + {"TunnelHostnames": ["shop.example.net"]}' "$work/tunnel-custom.json" >"$work/tunnel-hosts.json"
# The private edge (ADR 0100), as the operator hands it: on the gateway's
# Data; on the platform domain's own token, which it leaves unread; with
# Infrared's name kept off it; and with the edge's proof. Below, on an install
# conformance cluster's shape.
yq -p json -o json '. + {"PrivateEdge": true}' "$work/gateway.json" >"$work/edge-private.json"
yq -p json -o json '. + {"PrivateEdge": true}' "$work/gateway-split.json" >"$work/edge-private-split.json"
yq -p json -o json '. + {"PrivateEdge": true}' "$work/private.json" >"$work/edge-private-signin.json"
yq -p json -o json '. + {"PrivateEdge": true}' "$work/gateway-proof.json" >"$work/edge-private-proof.json"
# How often one visitor may ask, as the operator hands it: behind the tunnel,
# with addresses that are never counted; and counted alone, with Infrared's name
# kept off the edge.
visitor_limit='{"Header": "CF-Connecting-IP", "Infrared": 600, "Zones": 1200, "Spare": "192[.]0[.]2[.][0-9]+|203[.]0[.]113[.]7"}'
yq -p json -o json '. + {"VisitorLimit": '"$visitor_limit"'}' "$work/tunnel-proof.json" >"$work/tunnel-limit.json"
yq -p json -o json '. + {"VisitorLimit": {"Header": "X-Real-IP", "Infrared": 600, "Zones": 300, "Count": true}}' \
  "$work/beside-private.json" >"$work/private-count.json"

# The stores variant: the gateway's Data plus the platform's own stores, on
# Linode, with Infisical left out, the stores backed up outside, and Gitea as
# the forge: the shape of a Linode install that runs Gitea.
backup_bucket=acme-backups
backup_endpoint=https://objects.example.com
gitea_url=http://gitea-http.infrared.svc.cluster.local:3000
yq -p json -o json '. + {"Stores": true, "Disabled": ["infisical"],
    "Backup": {"Bucket": "'"$backup_bucket"'", "Endpoint": "'"$backup_endpoint"'", "Region": "region-1"},
    "Forge": "gitea", "ForgeURL": "'"$gitea_url"'"}' \
  "$work/gateway.json" >"$work/stores.json"

# The registry variant: the stores' Data plus the registry inside the cluster,
# which builds push to by address: the shape of the one install.
zot_registry=10.43.0.50:5000
yq -p json -o json '. + {"Registry": "'"$zot_registry"'"}' "$work/stores.json" >"$work/registry.json"

# The Substrate variant: the registry's Data with the preflight's yes, the shape
# of the one install. Agent Substrate renders with Stores, Registry and
# SubstrateCapable together, and only then. Its images are the pins in
# scripts/substrate-images.json.
yq -p json -o json '. + {"SubstrateCapable": true}' "$work/registry.json" >"$work/substrate.json"
substrate_pins=scripts/substrate-images.json

# The copies variant: Substrate's Data with backups on: an age recipient (age's
# own example key), the mirror's and Postgres's schedules and retentions, the
# archive on, a prefix of its own, the backup key's credentials as the operator
# sends them (today's defaults, spelled out), Zot's retention and the archive's
# server name: the one install with backups on. copies-noreg: the stores' Data
# with a recipient alone, no registry. The restore variants: a restore in
# progress, with and without backups.
age_recipient=age1ql3z7hjy54pw3hyww5ayyfg7zqgvc7w3j2elw8zmrj2kg5sfn9aqmcac8p
server_name=postgres-20261003T060000Z
restore_point=20261006T010500Z
restore_run=20261006T011700Z
backup_prefix=acme-mgmt
yq -p json -o json '. + {
    "Copies": {"Recipients": ["'"$age_recipient"'"], "Mirror": {"Schedule": "47 * * * *", "Retention": "10d"}},
    "PostgresArchive": {"Enabled": true, "Schedule": "0 30 2 * * *", "Retention": "14d"},
    "RegistryRetention": {"UntaggedAfter": "48h", "KeepTags": ["^v[0-9]", "^release-"], "KeepNewest": 20, "GCInterval": "2h", "GCDelay": "30m"},
    "PostgresServerName": "'"$server_name"'"}
  | .Backup.Prefix = "'"$backup_prefix"'"
  | .Backup.Credentials = {"Secret": "infrared-platform-tokens", "AccessKeyIDKey": "backup-access-key-id",
      "SecretKeyKey": "backup-secret-access-key", "Kind": "accessKey"}' "$work/substrate.json" >"$work/copies.json"
# The test actors off: Substrate's Data with substrate-test-actors among the
# components left out, as the Infrared chart hands it over by default.
yq -p json -o json '.Disabled += ["substrate-test-actors"]' "$work/substrate.json" >"$work/substrate-off.json"
# The agents' WorkerPool of runner.actors (infrared-docs-internal ADR 0089), on
# a tainted node pool; its variant pulls with the install's pull secret.
yq -p json -o json '. + {"AgentPool": {"Workers": 4, "CPU": "2500m", "Memory": "9Gi",
    "RequestCPU": "625m", "RequestMemory": "2304Mi", "NodeSelector": {"darkshift.io/pool": "ci"},
    "Tolerations": [{"Key": "darkshift.io/pool", "Operator": "Equal", "Value": "ci", "Effect": "NoSchedule"}]}}' \
  "$work/substrate.json" >"$work/agents.json"
# The same pool elastic (runner.actors.maxWorkers): the operator sizes it from
# 0 to 10, from 2 workers until it first does.
yq -p json -o json '.AgentPool.Workers = 2 | .AgentPool.MaxWorkers = 10' "$work/agents.json" >"$work/agents-elastic.json"
# The code index on: Substrate's Data with the code index's image among
# Infrared's own (INFRARED_IMAGES, code-index), as the Infrared chart hands it
# over with codeIndex.enabled, the one install's shape with the code index; the
# gateway's Data with it and no pull secret; and below, on Traefik with a pull
# secret and nothing else, and with nothing else at all, where the code index
# alone brings the store infrared-platform.
ci_tag=one-install-0123456
ci_digest=sha256:00000000000000000000000000000000000000000000000000000000000000c1
ci_images="{\"code-index\":{\"tag\":\"$ci_tag\",\"digest\":\"$ci_digest\"}}"
yq -p json -o json '.Images["code-index"] = {"tag": "'"$ci_tag"'", "digest": "'"$ci_digest"'"}' "$work/substrate.json" >"$work/code-index.json"
yq -p json -o json '.Images["code-index"] = {"tag": "'"$ci_tag"'", "digest": "'"$ci_digest"'"} | .imagePullSecret = ""' \
  "$work/gateway.json" >"$work/code-index-plain.json"
# Valkey, Infrared's API's shared cache (ADR 0122): the gateway's Data with
# Valkey, as the operator hands it by its Go name; and below, on a plain k3s
# cluster by the flag alone.
yq -p json -o json '. + {"Valkey": true}' "$work/gateway.json" >"$work/valkey.json"
# The telemetry variants (ADR 0044): the stores' Data with a telemetry URL and
# platform, once with the metrics stack left out (a Mac's stack, which pushes
# its numbers to hosted's store) and once with the stack on, where nothing of
# the telemetry component may render.
yq -p json -o json '.Telemetry = {"URL": "https://infrared.example.com/api/v1/telemetry/write", "Platform": "demo-mac"} | .Disabled = ["victoria-metrics-k8s-stack"]' \
  "$work/stores.json" >"$work/telemetry.json"
yq -p json -o json '.Telemetry = {"URL": "https://infrared.example.com/api/v1/telemetry/write", "Platform": "demo-mac"}' \
  "$work/stores.json" >"$work/telemetry-metrics.json"
# Grafana's sign-in through Infrared (ADR 0053): the gateway's Data with the
# provider on and Grafana's address in a browser, as the operator passes them.
yq -p json -o json '. + {"OIDC": true, "GrafanaURL": "https://grafana.'"$gw_domain"'"}' "$work/gateway.json" >"$work/oidc.json"
# Argo CD's sign-in through Infrared (ADR 0053, workspace TODO 364): the
# gateway's Data with the provider on and Argo CD's address in a browser.
yq -p json -o json '. + {"OIDC": true, "ArgoCDURL": "https://argocd.'"$gw_domain"'"}' "$work/gateway.json" >"$work/oidc-argocd.json"
yq -p json -o json '. + {"Copies": {"Recipients": ["'"$age_recipient"'"]}}' "$work/stores.json" >"$work/copies-noreg.json"
yq -p json -o json '. + {"Restore": {"Point": "'"$restore_point"'", "Artifact": "'"$restore_point"'.irbackup", "MirrorRun": "'"$restore_run"'"}}' \
  "$work/copies.json" >"$work/restore.json"
yq -p json -o json '. + {"Restore": {"Point": "'"$restore_point"'"}, "PostgresServerName": "'"$server_name"'"}' "$work/substrate.json" >"$work/restore-plain.json"
# The Google variant: the copies' Data with the bucket on Google Cloud Storage
# (Provider gcs, the credential's kind serviceAccount, no key) and Barman's
# archive off, which gcs refuses; and a restore from it.
gcs_bucket=acme-google-backup
gcs_endpoint=https://storage.googleapis.com
yq -p json -o json '.Backup = {"Bucket": "'"$gcs_bucket"'", "Provider": "gcs", "Endpoint": "'"$gcs_endpoint"'", "Region": "us-central1",
    "Prefix": "'"$backup_prefix"'", "Credentials": {"Kind": "serviceAccount"}} | .PostgresArchive.Enabled = false' "$work/copies.json" >"$work/gcs.json"
yq -p json -o json '. + {"Restore": {"Point": "'"$restore_point"'", "Artifact": "'"$restore_point"'.irbackup", "MirrorRun": "'"$restore_run"'"}}' \
  "$work/gcs.json" >"$work/gcs-restore.json"
# The same on GKE's own nodes (Cloud gcp, from their gce:// providerIDs): SeaweedFS's
# data on persistent disks of the default class instead of the nodes' disks.
yq -p json -o json '.Cloud = "gcp"' "$work/gcs.json" >"$work/gcs-gke.json"
# The private edge on an install conformance cluster's shape (ADR 0100): GKE's
# nodes, the stores, the registry, Agent Substrate and a gcs bucket.
yq -p json -o json '. + {"PrivateEdge": true}' "$work/gcs-gke.json" >"$work/edge-private-gke.json"
# The registry token: Substrate's Data on GKE (Cloud ""), the chart and
# Substrate's images on a private Artifact Registry, and the pull secret an
# access token of a Google service account the chart rewrites every 30 minutes
# (the chart's registryToken), the shape of a Google install.
ar_host=us-central1-docker.pkg.dev
ar_repo=$ar_host/acme-preprod/infrared
token_gsa="registry-reader@acme-preprod.iam.gserviceaccount.com"
yq -p json -o json '. + {"Cloud": "", "imagePullSecret": "registry-token", "infraredChartRepo": "'"$ar_repo"'/charts",
    "SubstrateRegistry": "'"$ar_repo"'/substrate",
    "RegistryToken": {"GCPServiceAccount": "'"$token_gsa"'", "Registry": "'"$ar_host"'"}}' "$work/substrate.json" >"$work/registry-token.json"
# The registry token on AWS: the chart and Substrate's images in ECR, and the
# pull secret an ECR token of the cluster's role (an IRSA role here) the chart
# rewrites every 30 minutes, the shape of an install on EKS or EC2.
ecr_host=123456789012.dkr.ecr.us-east-1.amazonaws.com
yq -p json -o json '. + {"Cloud": "", "imagePullSecret": "registry-token", "infraredChartRepo": "'"$ecr_host"'/charts",
    "SubstrateRegistry": "'"$ecr_host"'/substrate",
    "RegistryToken": {"AWSRegion": "us-east-1", "AWSRoleARN": "arn:aws:iam::123456789012:role/infrared-registry-token", "Registry": "'"$ecr_host"'"}}' \
  "$work/substrate.json" >"$work/registry-token-aws.json"
# The same on EC2 nodes: the node's own role, no IRSA, read on the node's network.
yq -p json -o json '.RegistryToken = {"AWSRegion": "us-east-1", "AWSHostNetwork": true, "Registry": "'"$ecr_host"'"}' \
  "$work/registry-token-aws.json" >"$work/registry-token-aws-ec2.json"

# <variant> <cluster> <flavor> <build registry> [extra render flags]
ecr_registry=123456789012.dkr.ecr.us-east-1.amazonaws.com/acme
variants=(
  "k3s demo k3s -"
  "eks demo-eks eks - -region us-west-2 -repo-url git@github.com:demo-org/gitops.git -pull-secret infrared-pull"
  "k3s-builds demo-b k3s $ecr_registry"
  "eks-builds demo-eks-b eks $ecr_registry -region us-west-2 -pull-secret infrared-pull"
  "gateway demo-gw k3s - -data $work/gateway.json"
  "gateway-nocloud demo-gn k3s - -data $work/gateway-nocloud.json"
  "gateway-zones demo-gz k3s - -data $work/gateway-zones.json"
  "gateway-split demo-gs k3s - -data $work/gateway-split.json"
  "tunnel demo-tn k3s - -data $work/tunnel.json"
  "tunnel-split demo-ts k3s - -data $work/tunnel-split.json"
  "tunnel-custom demo-tc k3s - -data $work/tunnel-custom.json"
  "gateway-proof demo-gp k3s - -data $work/gateway-proof.json"
  "tunnel-proof demo-tp k3s - -data $work/tunnel-proof.json"
  "beside demo-bs k3s - -data $work/beside.json"
  "beside-publish demo-bp k3s - -data $work/beside-publish.json"
  "beside-split demo-bx k3s - -data $work/beside-split.json"
  "private demo-pv k3s - -data $work/private.json"
  "private-split demo-px k3s - -data $work/private-split.json"
  "tunnel-private demo-tv k3s - -data $work/tunnel-private.json"
  "beside-private demo-bv k3s - -data $work/beside-private.json"
  "beside-hosts demo-bh k3s - -data $work/beside-hosts.json"
  "beside-hosts-private demo-bq k3s - -data $work/beside-hosts-private.json"
  "tunnel-hosts demo-th k3s - -data $work/tunnel-hosts.json"
  "edge-private demo-ep k3s - -data $work/edge-private.json"
  "edge-private-split demo-es k3s - -data $work/edge-private-split.json"
  "edge-private-signin demo-ei k3s - -data $work/edge-private-signin.json"
  "edge-private-proof demo-eo k3s - -data $work/edge-private-proof.json"
  "tunnel-limit demo-tl k3s - -data $work/tunnel-limit.json"
  "private-count demo-pc k3s - -data $work/private-count.json"
  "stores demo-st k3s - -data $work/stores.json"
  "stores-plain demo-sp k3s - -stores"
  "stores-backup demo-sb k3s - -stores -backup {\"bucket\":\"$backup_bucket\"}"
  "gitea demo-gt k3s - -forge gitea -forge-url $gitea_url"
  "gitea-builds demo-gb k3s 10.43.0.50:5000/demo-org -forge gitea -forge-url $gitea_url"
  "registry demo-rg k3s $zot_registry -data $work/registry.json"
  "registry-plain demo-rp k3s $zot_registry -stores -registry $zot_registry"
  "substrate demo-su k3s $zot_registry -data $work/substrate.json"
  "substrate-off demo-so k3s $zot_registry -data $work/substrate-off.json"
  "agents demo-ag k3s $zot_registry -data $work/agents.json -pull-secret ghcr-pull"
  "agents-elastic demo-ae k3s $zot_registry -data $work/agents-elastic.json -pull-secret ghcr-pull"
  "substrate-plain demo-ss k3s - -stores -registry $zot_registry -substrate-capable"
  "substrate-pull demo-sl k3s - -stores -registry $zot_registry -substrate-capable -pull-secret ghcr-pull"
  "registry-token demo-rt k3s $zot_registry -data $work/registry-token.json"
  "registry-token-aws demo-ra k3s $zot_registry -data $work/registry-token-aws.json"
  "registry-token-aws-ec2 demo-re k3s $zot_registry -data $work/registry-token-aws-ec2.json"
  "copies demo-cp k3s $zot_registry -data $work/copies.json"
  "copies-noreg demo-cn k3s - -data $work/copies-noreg.json"
  "restore demo-rs k3s $zot_registry -data $work/restore.json"
  "restore-plain demo-rr k3s $zot_registry -data $work/restore-plain.json"
  "gcs demo-gc k3s $zot_registry -data $work/gcs.json"
  "gcs-restore demo-gr k3s $zot_registry -data $work/gcs-restore.json"
  "gcs-gke demo-gk k3s $zot_registry -data $work/gcs-gke.json"
  "edge-private-gke demo-eg k3s $zot_registry -data $work/edge-private-gke.json"
  "code-index demo-ci k3s $zot_registry -data $work/code-index.json"
  "code-index-plain demo-cx k3s - -data $work/code-index-plain.json"
  "telemetry demo-tm k3s - -data $work/telemetry.json"
  "telemetry-metrics demo-te k3s - -data $work/telemetry-metrics.json"
  "oidc demo-oi k3s - -data $work/oidc.json"
  "oidc-argocd demo-oa k3s - -data $work/oidc-argocd.json"
  "code-index-pull demo-cq k3s - -image-registry ghcr.io/demo-org -pull-secret ghcr-pull -images $ci_images"
  "code-index-nopull demo-cy k3s - -image-registry ghcr.io/demo-org -images $ci_images"
  "valkey demo-vk k3s - -data $work/valkey.json"
  "valkey-plain demo-vp k3s - -valkey"
)
for v in "${variants[@]}"; do
  read -r variant cluster flavor registry extra <<<"$v"
  [ "$registry" = - ] && registry=""
  # shellcheck disable=SC2086
  "$work/render" -out "$work/$variant" -cluster "$cluster" -flavor "$flavor" -build-registry "$registry" $extra
done

# Agent Substrate's own kinds have no public schema: kubeconform checks them
# against the vendored CRDs' (WorkerPool, SandboxConfig).
mkdir -p "$work/schemas"
kubectl kustomize "$work/substrate/components/substrate-crds" >"$work/substrate-crds.yaml"
for kind in $(yq -N -r 'select(.kind == "CustomResourceDefinition") | .spec.names.kind' "$work/substrate-crds.yaml"); do
  for version in $(yq -N -r "select(.spec.names.kind == \"$kind\") | .spec.versions[].name" "$work/substrate-crds.yaml"); do
    yq -o json "select(.spec.names.kind == \"$kind\") | .spec.versions[] | select(.name == \"$version\") | .schema.openAPIV3Schema" \
      "$work/substrate-crds.yaml" >"$work/schemas/$(tr '[:upper:]' '[:lower:]' <<<"$kind")_$version.json"
  done
done

# The platform's layers, as infrared-api names them (internal/server/layers.go),
# in the order they become available; and the Applications on main, which carry
# no layer label so that their files stay byte for byte as they were: the root
# app-of-apps (registry-$cluster) and the ten under components/.
known_layers="infrared version-control gitops secrets certificates edge databases object-storage registry agent-runtime build-runtime observability backups"
# shellcheck disable=SC2016 # $cluster is replaced per variant, below.
unlabelled='registry-$cluster appprojects argocd aws-load-balancer-controller builds cert-manager external-secrets infisical infrared kpack victoria-metrics-k8s-stack'
layers_labelled=0 layers_by_name=0

# holds_objects <file>: true when the YAML file has at least one object.
holds_objects() { [ -n "$(yq -N -r '.kind // ""' "$1" 2>/dev/null | grep -v '^$' || true)" ]; }
# fits <variant> <its registry folder>: no Application there outgrows what the
# cluster stores. etcd takes an object of 1.5 MiB at most, and Argo CD keeps an
# Application's own manifest in the object once for each sync of its history
# (ten unless it says fewer) and six times more: as the spec, as what was last
# applied, as the operation under way, twice in that operation's state, and as
# what it was compared to. Past the limit Argo CD cannot write down that a sync
# has ended and starts no other one, while all of it reads as in sync and
# healthy. 1 MiB leaves a third for what an install adds to this.
fits() {
  local most
  most="$(yq -N -o json -I0 '.' "$2"/registry.yaml "$2"/components/*.yaml \
    | jq -r 'select(.kind == "Application") | "\(((.spec.revisionHistoryLimit // 10) + 6) * (tojson | utf8bytelength)) \(.metadata.name)"' | sort -rn | head -1)"
  if [ -n "$most" ] && [ "${most%% *}" -le 1048576 ]; then
    ok "$1: no Application outgrows what the cluster stores (the largest, ${most#* }, at most $((${most%% *} / 1024)) of 1024 KiB)"
  else
    bad "$1: the Application ${most#* } can grow to ${most%% *} bytes, and the cluster stores none past 1.5 MiB: move what is large into files of a second source (README, \"An Application's size\")"
  fi
}
# sel <file> <yq expression>: what the expression yields, one value a line.
sel() { yq -N -r "$2" "$1" 2>/dev/null || true; }
# line <file> <yq expression>: the same, joined on one line with spaces; empty
# when it yields nothing.
line() { sel "$1" "$2" | { grep -v '^$' || true; } | tr '\n' ' ' | sed 's/ $//'; }
# sha256: the checksum of standard input.
sha256() { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }
# sorted <file> <yq expression>: the same, sorted, for objects of one kind in
# no order of their own.
sorted() { sel "$1" "$2" | { grep -v '^$' || true; } | sort | tr '\n' ' ' | sed 's/ $//'; }
# words <words>: the words sorted the way sorted sorts them, on one line.
words() { tr ' ' '\n' <<<"$1" | { grep -v '^$' || true; } | sort | tr '\n' ' ' | sed 's/ $//'; }
# one_doc <file> <kind> <name>: that one object of the stream, empty when
# there is none. yq's collect ([...]) answers once for every document even
# after a select drops it, so an expression that collects reads one object.
one_doc() { sel "$1" "select(.kind == \"$2\" and .metadata.name == \"$3\")"; }
# of <object> <yq expression>: the expression on that one object, empty for
# none.
of() { [ -n "$1" ] && yq -N -r "$2" <<<"$1" 2>/dev/null || true; }

# check_cloudflared <built edge> <label> <tunnel id> <credentials key> <host> <domain> <hostnames>:
# behind a Cloudflare Tunnel (ADR 0064), cloudflared routes Infrared's name to
# Envoy's Service as that name, then each of the tunnel's hostnames (ADR 0090,
# space-separated, in the order the operator hands them) as that name, the
# platform domain's wildcard as each request's own, and anything else to a
# 404, custom hostnames or not, each route checking Envoy's certificate
# against the edge's own authority over HTTP/2. Its credentials are the key
# of infrared-platform-tokens the Installation names, copied through
# infrared-platform; its image is pinned by digest; two replicas on two
# nodes, not root, on a read-only filesystem with no ServiceAccount token,
# everything mounted read-only and only the authority's certificate of its
# Secret; ready and alive on /ready; the pods carry the routes, so a change
# rolls them; and a disruption budget keeps one up. With the mode beside
# (ADR 0090), beside the nodes' own ports: first the Let's Encrypt challenge
# path, any name, to Envoy's plain HTTP; then the routes above, none checking
# against an authority of the edge's (cloudflared holds Cloudflare's Origin
# CA and the system's roots), and then the 404; no volume of edge-ca; and the
# annotation says beside. The annotation names every route, so a change of
# any rolls the pods.
check_cloudflared() {
  local e="$1" label="$2" id="$3" key="$4" host="$5" domain="$6" hosts="$7" mode="${8:-}"
  local svc=https://edge.envoy-gateway-system.svc.cluster.local:443 ca=" ca=/etc/cloudflared/ca/ca.crt"
  local cfg rules want d pod c image ann n nm h mounts volumes where=""
  [ "$mode" = beside ] && where=" beside the nodes' ports"
  cfg="$(sel "$e" 'select(.kind == "ConfigMap" and .metadata.name == "cloudflared") | .data["config.yaml"]')"
  rules="$(yq -o json -I0 '.ingress' <<<"$cfg" | jq -r '.[] | (.hostname // (if .path then "path=" + .path else "else" end)) + ">" + .service
    + (if .originRequest.originServerName then " name=" + .originRequest.originServerName else "" end)
    + (if .originRequest.matchSNItoHost then " sni" else "" end)
    + (if .originRequest.caPool then " ca=" + .originRequest.caPool else "" end)
    + (if .originRequest.http2Origin then " h2" else "" end)')"
  want=""
  mounts="config:/etc/cloudflared/config:true credentials:/etc/cloudflared/credentials:true ca:/etc/cloudflared/ca:true"
  volumes="config=cloudflared credentials=cloudflared-credentials ca=edge-ca:ca.crt>ca.crt"
  if [ "$mode" = beside ]; then
    ca="" want='path=^/\.well-known/acme-challenge/>http://edge.envoy-gateway-system.svc.cluster.local:80'$'\n'
    mounts="config:/etc/cloudflared/config:true credentials:/etc/cloudflared/credentials:true"
    volumes="config=cloudflared credentials=cloudflared-credentials"
  fi
  [ -n "$host" ] && want="$want$host>$svc name=$host$ca h2"$'\n'
  for h in $hosts; do want="$want$h>$svc name=$h$ca h2"$'\n'; done
  [ -n "$domain" ] && want="$want*.$domain>$svc sni$ca h2"$'\n'
  want="${want}else>http_status:404"
  if [ "$rules" = "$want" ] \
    && [ "$(yq -r '.tunnel + " " + .["credentials-file"] + " " + .metrics + " " + (.["no-autoupdate"] | tostring)' <<<"$cfg")" \
      = "$id /etc/cloudflared/credentials/credentials.json 0.0.0.0:2000 true" ]; then
    ok "$label: cloudflared routes $(tr '\n' ' ' <<<"$rules" | sed -E 's#https://[^ ]+#Envoy#g; s# ca=[^ ]+##g; s# h2##g; s/ $//')"
  else
    bad "$label: cloudflared's config is wrong: rules '$rules', want '$want'; $(yq -r '[.tunnel, .["credentials-file"], .metrics] | join(" ")' <<<"$cfg")"
  fi
  d='select(.kind == "Deployment" and .metadata.name == "cloudflared")'
  pod="$d | .spec.template.spec"
  c="$pod | .containers[0]"
  image="$(sel "$e" "$c | .image")"
  ann="$(sel "$e" "$d | .spec.template.metadata.annotations[\"infrared.darkshift.io/tunnel\"]")"
  n=0
  # shellcheck disable=SC2086 # the hostnames split on purpose
  for nm in "$id" "$key" ${host:+"$host"} $hosts ${domain:+"*.$domain"} ${mode:+"$mode"} 404; do
    grep -qF -- " $nm " <<<" $ann " || n=$((n + 1))
  done
  if [[ "$image" =~ ^docker\.io/cloudflare/cloudflared:[0-9]{4}\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}$ ]] \
    && [ "$(sel "$e" "$d | .spec.replicas")" = 2 ] \
    && [ "$(sel "$e" "$pod | .affinity.podAntiAffinity.requiredDuringSchedulingIgnoredDuringExecution[0] | .topologyKey + \" \" + .labelSelector.matchLabels[\"app.kubernetes.io/name\"]")" \
      = "kubernetes.io/hostname cloudflared" ] \
    && [ "$(line "$e" "$c | .args[]")" = "tunnel --config /etc/cloudflared/config/config.yaml run" ] \
    && [ "$(sel "$e" "$c | .readinessProbe.httpGet.path + \" \" + .livenessProbe.httpGet.path + \" \" + .readinessProbe.httpGet.port + \" \" + .livenessProbe.httpGet.port")" \
      = "/ready /ready metrics metrics" ] \
    && [ "$(sel "$e" "$c | .ports[] | select(.name == \"metrics\") | .containerPort")" = 2000 ] \
    && [ "$(sel "$e" "$pod | (.securityContext.runAsNonRoot | tostring) + \" \" + (.automountServiceAccountToken | tostring)")" = "true false" ] \
    && [ "$(sel "$e" "$c | .securityContext | (.readOnlyRootFilesystem | tostring) + \" \" + (.allowPrivilegeEscalation | tostring) + \" \" + (.capabilities.drop | join(\",\"))")" \
      = "true false ALL" ] \
    && [ -n "$(sel "$e" "$c | .resources | select(.requests.cpu and .requests.memory and .limits.memory) | .limits.memory")" ] \
    && [ "$(line "$e" "$c | .volumeMounts[] | .name + \":\" + .mountPath + \":\" + (.readOnly | tostring)")" = "$mounts" ] \
    && [ "$(line "$e" "$pod | .volumes[] | .name + \"=\" + (.configMap.name // .secret.secretName) + ((.secret.items // []) | map(\":\" + .key + \">\" + .path) | join(\"\"))")" = "$volumes" ] \
    && [ "$(sel "$e" 'select(.kind == "ExternalSecret" and .metadata.name == "cloudflared-credentials") | .metadata.namespace + " " + .spec.target.name + "/" + .spec.data[0].secretKey + " " + .spec.data[0].remoteRef.key + "/" + .spec.data[0].remoteRef.property')" \
      = "envoy-gateway-system cloudflared-credentials/credentials.json infrared-platform-tokens/$key" ] \
    && [ "$(sel "$e" 'select(.kind == "PodDisruptionBudget" and .metadata.name == "cloudflared") | (.spec.minAvailable | tostring) + " " + .spec.selector.matchLabels["app.kubernetes.io/name"]')" = "1 cloudflared" ] \
    && [ "$n" = 0 ]; then
    ok "$label: cloudflared $image$where, two replicas on two nodes, not root, read-only, its credentials from infrared-platform-tokens/$key, a disruption budget"
  else
    bad "$label: cloudflared's Deployment, credentials or disruption budget are wrong (image $image, routes annotation '$ann')"
  fi
}

for v in "${variants[@]}"; do
  read -r variant cluster flavor registry extra <<<"$v"
  [ "$registry" = - ] && registry=""
  out="$work/$variant"
  # The pull secret this variant passes, by flag or in its -data file.
  pull_secret="$(sed -n -E 's/.*-pull-secret ([^ ]+).*/\1/p' <<<"${extra:-}")"
  data_file="$(sed -n -E 's/.*-data ([^ ]+).*/\1/p' <<<"${extra:-}")"
  if [ -z "$pull_secret" ] && [ -n "$data_file" ]; then
    pull_secret="$(yq -p json -r '.imagePullSecret // .ImagePullSecret // ""' "$data_file")"
  fi
  # The telemetry plane (ADR 0044): with a telemetry URL in the -data file and
  # the metrics stack left out, the telemetry Application and its vmagent
  # render, writing to that URL as that platform, with the token's Secret and
  # the relabel that drops the person's email; otherwise no file of the
  # component holds an object.
  tele_url="" tele_platform="" tele_metrics=true
  if [ -n "$data_file" ]; then
    tele_url="$(jq -r '.Telemetry.URL // ""' "$data_file")"
    tele_platform="$(jq -r '.Telemetry.Platform // ""' "$data_file")"
    jq -e '(.Disabled // []) | index("victoria-metrics-k8s-stack")' "$data_file" >/dev/null 2>&1 && tele_metrics=false
  fi
  tele_app="$out/registry/clusters/$cluster/components/telemetry.yaml"
  # With the metrics stack on, its values carry Infrared's own scrape (every
  # Service port named metrics in the Infrared namespace), and the files beside
  # its chart the dashboards.
  vm_app="$out/registry/clusters/$cluster/components/victoria-metrics-k8s-stack.yaml"
  vm_files="$out/components/victoria-metrics-k8s-stack"
  if [ "$tele_metrics" = true ] && grep -q '^kind: Application' "$vm_app" 2>/dev/null; then
    if grep -q 'kind: VMServiceScrape' "$vm_app" && grep -q 'name: infrared-metrics' "$vm_app" \
      && grep -q 'name: infrared-fleet-dashboard' "$vm_files/fleet-dashboard.yaml" && grep -q '"uid": "infrared-fleet"' "$vm_files/fleet-dashboard.yaml"; then
      ok "$variant: the metrics stack scrapes Infrared's metrics ports and carries the Fleet dashboard"
    else
      bad "$variant: the metrics stack lacks Infrared's scrape or the Fleet dashboard"
    fi
    # The dashboards are files that the Application reads beside its chart, on
    # the gitops repo's own branch: as values of the chart they stood nine times
    # in the Application itself (README, "An Application's size").
    want_files="infrared-fleet-dashboard infrared-installs-dashboard"
    [ -f "$vm_files/edge-zones-dashboard.yaml" ] && holds_objects "$vm_files/edge-zones-dashboard.yaml" && want_files="infrared-edge-zones-dashboard $want_files"
    if [ "$(sel "$vm_app" '[.spec.sources[] | (.path // .chart)] | join(" ")')" = "components/victoria-metrics-k8s-stack victoria-metrics-k8s-stack" ] \
      && [ "$(sel "$vm_app" '.spec.source')" = null ] \
      && [ "$(sel "$vm_app" '.spec.sources[0] | .repoURL + " " + .targetRevision')" = "$(sel "$out/registry/clusters/$cluster/registry.yaml" '.spec.source | .repoURL + " " + .targetRevision')" ] \
      && [ -z "$(sel "$vm_app" '.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "ConfigMap") | .metadata.name')" ] \
      && [ "$(kubectl kustomize "$vm_files" | yq -N -r '.kind + " " + .metadata.namespace + "/" + .metadata.name + " " + .metadata.labels.grafana_dashboard' | sed -n -E 's#^ConfigMap monitoring/(.*) 1$#\1#p' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')" = "$want_files" ] \
      && [ "$(kubectl kustomize "$vm_files" | grep -c '^kind: ')" = "$(wc -w <<<"$want_files" | tr -d ' ')" ]; then
      ok "$variant: the metrics stack reads its dashboards ($(wc -w <<<"$want_files" | tr -d ' ')) from files of their own beside its chart"
    else
      bad "$variant: the metrics stack's sources or its dashboards' files are wrong: $(sel "$vm_app" '[.spec.sources[] | .repoURL + " " + .targetRevision + " " + (.path // .chart)] | join("; ")'); want $want_files"
    fi
    # cert-manager's controller, which InfraredCertificateNotRenewed reads
    # (workspace TODO 1487): the certificate's own namespace, three series.
    if [ "$(sel "$vm_app" '.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "VMServiceScrape" and .metadata.name == "cert-manager") | .spec | [.namespaceSelector.matchNames[0], .selector.matchLabels["app.kubernetes.io/component"], .endpoints[0].port, .endpoints[0].honorLabels, .endpoints[0].metricRelabelConfigs[0].action, .endpoints[0].metricRelabelConfigs[0].regex] | join(" ")')" \
        = "cert-manager controller http-metrics true keep certmanager_certificate_(renewal|expiration)_timestamp_seconds|certmanager_certificate_ready_status" ]; then
      ok "$variant: the metrics stack reads cert-manager's renewal and expiry dates, and nothing else of it"
    else
      bad "$variant: cert-manager's scrape is missing or wrong: $(sel "$vm_app" '.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "VMServiceScrape" and .metadata.name == "cert-manager") | .spec | tojson')"
    fi
    # Argo CD's application controller, which InfraredApplicationsNotAtRest
    # reads (workspace TODO 1525): one series, with the Application's own
    # labels and the operation that is under way, and without its repository's
    # address or how the last one ended.
    if [ "$(sel "$vm_app" '.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "VMServiceScrape" and .metadata.name == "argocd") | .spec | [.namespaceSelector.matchNames[0], .selector.matchLabels["app.kubernetes.io/name"], .endpoints[0].port, (.endpoints[0].honorLabels | tostring), (.endpoints[0].metricRelabelConfigs[] | .action + " " + .regex)] | join(" ")')" \
        = "argocd argocd-metrics metrics true keep argocd_app_info labeldrop repo|dest_server|hydrator_status|phase" ] \
      && [ "$(yq 'select(.kind == "Service" and .metadata.name == "argocd-metrics") | .metadata.labels["app.kubernetes.io/name"] + " " + .spec.ports[0].name' "$out/components/argocd/install.yaml")" = "argocd-metrics metrics" ]; then
      ok "$variant: the metrics stack reads whether each Argo CD Application is in sync, healthy and done syncing, and nothing else of Argo CD"
    else
      bad "$variant: Argo CD's scrape is missing or wrong: $(sel "$vm_app" '.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "VMServiceScrape" and .metadata.name == "argocd") | .spec | tojson')"
    fi
    # Every series the stack scrapes carries cluster and platform, both the
    # install's name, as a Mac's stack writes them (localred finding T4); a
    # platform the API sets itself (infrared_telemetry_writes_total) is kept,
    # not renamed exported_platform; and the Fleet dashboard groups by platform.
    fleet_json="$(sel "$vm_files/fleet-dashboard.yaml" '.data["infrared-fleet.json"]')"
    # With the Installation's telemetry set, platform is the name the install
    # registered under (ADR 0069 T2); cluster stays the cluster's.
    want_platform="${tele_platform:-$cluster}"
    if [ "$(sel "$vm_app" '.spec.sources[1].helm.valuesObject.vmagent.spec.externalLabels | .cluster + "," + .platform')" = "$cluster,$want_platform" ] \
      && [ "$(sel "$vm_app" '.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "VMServiceScrape" and .metadata.name == "infrared-metrics") | .spec.endpoints[0].honorLabels')" = true ]; then
      ok "$variant: the metrics stack labels its series cluster $cluster and platform $want_platform, and keeps the platform the API sets"
    else
      bad "$variant: the metrics stack does not label its series with cluster $cluster and platform $want_platform, or renames the API's platform"
    fi
    # Every install (ADR 0069): VMSingle's caps against a runaway writer; the
    # Alertmanager's root route to the API's platform receiver, with the
    # operator's token mounted the way VMAlertmanager mounts Secrets; the
    # platform VMRule, every rule with severity and infrared_platform and
    # none with infrared_product, each on this install's own platform; the
    # installs dashboard; the Fleet dashboard's provider split and model-call
    # row; and the stack's own remote write to the plane with a URL alone.
    vo='.spec.sources[1].helm.valuesObject'
    [ "$(sel "$vm_app" "$vo.vmsingle.spec.extraArgs | [.maxLabelsPerTimeseries, .[\"storage.maxHourlySeries\"], .[\"storage.maxDailySeries\"]] | join(\" \")")" = "40 2000000 5000000" ] \
      && ok "$variant: VMSingle takes at most 40 labels a series, 2,000,000 new series an hour and 5,000,000 a day" \
      || bad "$variant: VMSingle's caps are missing or wrong: $(sel "$vm_app" "$vo.vmsingle.spec.extraArgs | tojson")"
    if [ "$(sel "$vm_app" "$vo.alertmanager | .config.route.receiver + \" \" + .config.receivers[0].name + \" \" + .config.receivers[0].webhook_configs[0].url + \" \" + (.config.receivers[0].webhook_configs[0].send_resolved | tostring) + \" \" + .config.receivers[0].webhook_configs[0].http_config.authorization.type + \" \" + .config.receivers[0].webhook_configs[0].http_config.authorization.credentials_file + \" \" + (.spec.secrets | join(\",\"))")" \
        = "infrared-platform infrared-platform http://infrared-api.infrared.svc:8080/v1/webhooks/alertmanager/_platform true Bearer /etc/vm/secrets/infrared-alert-webhook/token infrared-alert-webhook" ] \
      && [ "$(sel "$vm_app" "$vo.alertmanager.config | (.route.group_by | join(\",\")) + \" \" + .route.group_wait + \" \" + .route.group_interval + \" \" + .route.repeat_interval + \" \" + (.receivers | length | tostring) + \" \" + ((.route.routes // []) | length | tostring)")" = "alertname,severity 30s 5m 4h 2 7" ] \
      && [ "$(sel "$vm_app" "$vo.alertmanager.config | [.route.routes[] | .receiver + \" \" + (.matchers | join(\",\"))] + [.receivers[1].name + \" \" + (.receivers[1] | length | tostring)] | join(\";\")")" \
        = 'none alertname=~"Watchdog|InfoInhibitor";none severity=~"info|none",infrared_product="";none alertname=~"KubeContainerWaiting|KubePodNotReady",namespace=~"builds|builds-.*";none alertname="KubePersistentVolumeFillingUp",namespace=~"builds|builds-.*|infrared-builds",persistentvolumeclaim=~".+-cache";none alertname="ScrapePoolHasNoTargets",scrape_job=~"(serviceScrape|podScrape)/[^/]+/scrape-proof/.*";none alertname="ScrapePoolHasNoTargets",scrape_job=~"nodeScrape/monitoring/victoria-metrics-k8s-stack-cadvisor-spot|serviceScrape/monitoring/zone-apps/.*";infrared-platform namespace=~"ir-org-.+",infrared_product="";none 1' ] \
      && [ "$(sel "$vm_app" "$vo.alertmanager.config.inhibit_rules | [.[] | (.source_matchers | join(\",\")) + \" > \" + (.target_matchers | join(\",\")) + \" = \" + ((.equal // []) | join(\",\"))] | join(\";\")")" \
        = 'alertname="TargetDown" > alertname="TooManyScrapeErrors" = namespace,job;alertname="TargetDown" > alertname="TooManyLogs",job=~"vmagent.*" = ;alertname="KubeDeploymentReplicasMismatch" > alertname="KubePodNotReady" = namespace' ]; then
      ok "$variant: the Alertmanager's root route takes the install's own alerts to the API's platform receiver, the operator's token mounted, one about an org's own namespace and no Product among them, and Watchdog, InfoInhibitor, info alerts about no Product, a builds namespace's waiting or unready pods, a full build cache and a pool empty by design (scrape-proof, cadvisor-spot, zone-apps) to none; TargetDown mutes the same job's scrape errors and vmagent's warn logs, and a Deployment short of replicas its namespace's unready pods"
    else
      bad "$variant: the Alertmanager's root route or its receiver is wrong: $(sel "$vm_app" "$vo.alertmanager | tojson")"
    fi
    # Every rule reads this install's own series, whatever its store holds of
    # other installs (README "An install's own alerts"): vmalert sends a group's
    # params with each query, and the store holds every selector to
    # extra_filters. The chart's sync job gives its groups defaultRules.group's
    # spec, less what a group's own spec sets; each VMRule of the template's says
    # it on each group, and there is none outside the stack.
    want_own="{platform=~\"$want_platform|.*/.*|\"}"
    own_json="$(sel "$vm_app" "$vo | {\"chart\": .defaultRules.group.spec, \"set\": [.defaultRules.groups // {} | .[] | select(.spec | has(\"params\"))], \"own\": [.extraObjects[] | select(.kind == \"VMRule\") | .metadata.name as \$r | .spec.groups[] | {\"rule\": \$r, \"group\": .name, \"params\": .params}]} | tojson")"
    if jq -e --arg f "$want_own" '.chart == {params: {extra_filters: [$f]}} and .set == [] and ([.own[].rule] | contains(["infrared-platform", "infrared-kubernetes"]))
          and all(.own[]; .params == {extra_filters: [$f]})' <<<"$own_json" >/dev/null \
      && [ "$(grep -rl 'kind: VMRule$' "$out")" = "$vm_app" ]; then
      ok "$variant: every alert and recording rule reads the series of platform $want_platform, of none and of an operating system and architecture, and no other install's: the chart's groups and $(jq -r '[.own[].group] | join(", ")' <<<"$own_json")"
    else
      bad "$variant: a rule group reads more than this install's own series ($want_own): $own_json $(grep -rl 'kind: VMRule$' "$out" | tr '\n' ' ')"
    fi
    vmrule_json="$(sel "$vm_app" "$vo.extraObjects[] | select(.kind == \"VMRule\" and .metadata.name == \"infrared-platform\") | tojson")"
    want_rules="InfraredAPIDown:critical InfraredAPIMemoryHigh:warning InfraredAPIForgeErrors:warning"
    want_rules="$want_rules InfraredOperatorDown:critical InfraredOperatorReconcileErrors:warning InfraredMetricsStoreDown:critical"
    want_rules="$want_rules InfraredConformanceRunStuck:warning InfraredTemplateConformanceStale:warning"
    want_rules="$want_rules InfraredInstallConformanceFailed:warning InfraredInstallConformanceStale:warning"
    want_rules="$want_rules InfraredGrypeCopyStale:warning InfraredGrypeCopyMissing:warning"
    want_rules="$want_rules InfraredStoresDiskLow:warning InfraredStoresDisksUneven:warning InfraredCertificateNotRenewed:warning InfraredModelKeyRefused:critical"
    want_rules="$want_rules InfraredDailyAuditFailed:warning InfraredWorkflowStopped:warning InfraredApplicationsNotAtRest:warning InfraredActorLeftBehind:warning"
    want_rules="$want_rules InfraredGiteaCorrectionsRepeating:warning InfraredRunsHeld:warning"
    want_rules="$want_rules InfraredWorkstationDegraded:warning InfraredWorkstationPlaceDegraded:warning InfraredWorkstationSaveOverdue:warning"
    own_registry=""
    if [ -n "$data_file" ]; then
      own_registry="$(jq -r 'if .Stores then .Registry // "" else "" end' "$data_file")"
    elif grep -qw -- -stores <<<"${extra:-}"; then
      own_registry="$(sed -n -E 's/(^|.* )-registry ([^ ]+).*/\2/p' <<<"$extra")"
    fi
    [ -n "$own_registry" ] && want_rules="$want_rules InfraredImageNotPulled:warning"
    [ -n "$tele_url" ] && want_rules="$want_rules InfraredTelemetryWritesFailing:warning"
    if [ "$(jq -r '[.spec.groups[0].rules[] | .alert + ":" + .labels.severity] | join(" ")' <<<"$vmrule_json")" = "$want_rules" ] \
      && jq -e '[.spec.groups[0].rules[] | select(.labels.infrared_platform != "true" or has("labels") and (.labels | has("infrared_product")))] | length == 0' <<<"$vmrule_json" >/dev/null \
      && jq -e --arg p "$want_platform" '[.spec.groups[0].rules[].expr | select(contains("platform=\"" + $p + "\"") | not)] | length == 0' <<<"$vmrule_json" >/dev/null \
      && jq -e '[.spec.groups[0].rules[] | select(.alert | test("^Infrared(API|Operator)Down$")) | .for] | . == ["10m", "10m"]' <<<"$vmrule_json" >/dev/null \
      && jq -e '[.spec.groups[0].rules[] | select(.alert | test("^InfraredMetrics.*Down$")) | .for] | unique == ["3m"]' <<<"$vmrule_json" >/dev/null \
      && jq -e '[.spec.groups[0].rules[] | select(.alert | test("WritesFailing")) | .for] | unique - ["15m"] == []' <<<"$vmrule_json" >/dev/null \
      && jq -e '.spec.groups[0].rules[] | select(.alert == "InfraredOperatorReconcileErrors") | .for == "1h" and (.expr | contains("increase(") and contains("[20m]"))' <<<"$vmrule_json" >/dev/null \
      && jq -e '[.spec.groups[0].rules[] | select(.alert == "InfraredMetricsStoreDown") | .expr | select(contains("job=\"vmsingle-victoria-metrics-k8s-stack\"") and (contains("=~") | not))] | length == 1' <<<"$vmrule_json" >/dev/null \
      && [ "$(jq -r '.metadata.namespace' <<<"$vmrule_json")" = monitoring ]; then
      ok "$variant: the platform VMRule carries the API's, the operator's, the store's and the conformance runs' alerts$([ -n "$tele_url" ] && echo ", and the writes to the plane,") on platform $want_platform, each with severity and infrared_platform and no infrared_product, the store's on this install's own VMSingle alone"
    else
      bad "$variant: the platform VMRule is wrong: $(jq -c '[.spec.groups[0].rules[] | {alert, for, labels, expr}]' <<<"$vmrule_json")"
    fi
    # The conformance runs' alerts (workspace TODO 832), on the operator's own
    # series by suite and template: a run more than 30 minutes past its time
    # limit, and no pass in 36 hours. They fire at once, with no for, and no
    # absent(): a series no run has written alerts nothing, so an install with
    # no conformance suite never fires them. The summary and description name
    # the template and the suite through the chart's tpl. eks-1125-1500, which
    # started at 15:00:12 UTC on 2026-11-25 and stood in its deletion for a
    # day, had the default 90 minutes: the stuck alert fires on it by 17:01.
    # The two on no pass leave out a suite that is suspended, and they and the
    # failed run's hold for 15 minutes without the operator's series, which each
    # of its restarts drops (workspace TODO 1442).
    # Install conformance's suite, installs (infrared-docs-internal ADR 0100),
    # runs every other day: the 36 hours leave it out, and it has its own, a
    # failed last run and no pass in 60 hours. Its smaller suites, install-*,
    # have both too, with eight days for no pass, since one of them that has a
    # schedule runs weekly (workspace TODO 1526). No pass says nothing while the
    # last run failed: that cause has its alert. Each of the four carries
    # infrared_investigate "false": a person reads it, and no agent
    # investigates (the owner's answer to ADR 0100's question 8). Thirteen
    # rules carry it and no more: these, the copy of Grype's database's two, the
    # object store's disks' two, the refused model key's, the runs' that wait
    # for a person, and the managed workstations' three.
    want_stuck="max by (suite, template) (infrared_conformance_run_overdue_seconds{job=\"infrared-operator\", platform=\"$want_platform\"}) > 1800"
    want_due=$'\n'"unless on (suite) infrared_conformance_suspended{job=\"infrared-operator\", platform=\"$want_platform\"} == 1"
    want_stale="time() - max by (suite, template) (infrared_conformance_last_passed_timestamp_seconds{job=\"infrared-operator\", platform=\"$want_platform\", suite!~\"installs|install-.+\"}) > 36 * 3600$want_due"
    want_failed="max by (suite, template) (infrared_conformance_last_result{job=\"infrared-operator\", platform=\"$want_platform\", suite=~\"installs|install-.+\"}) == 0"
    want_istale="("$'\n'"time() - max by (suite, template) (infrared_conformance_last_passed_timestamp_seconds{job=\"infrared-operator\", platform=\"$want_platform\", suite=\"installs\"}) > 60 * 3600"
    want_istale="$want_istale"$'\n'"or time() - max by (suite, template) (infrared_conformance_last_passed_timestamp_seconds{job=\"infrared-operator\", platform=\"$want_platform\", suite=~\"install-.+\"}) > 192 * 3600"$'\n'")"
    want_istale="$want_istale"$'\n'"unless on (suite, template) infrared_conformance_last_result{job=\"infrared-operator\", platform=\"$want_platform\"} == 0$want_due"
    conformance_rules="$(jq -c '[.spec.groups[0].rules[] | select(.alert | test("^Infrared(ConformanceRunStuck|TemplateConformanceStale|InstallConformanceFailed|InstallConformanceStale)$"))]' <<<"$vmrule_json")"
    stuck_after="$(jq -r '.[0].expr | capture("> (?<s>[0-9]+)$").s // ""' <<<"$conformance_rules" 2>/dev/null || true)"
    if [ "$(jq -r '[.[] | .alert + " " + .expr] | join("\n")' <<<"$conformance_rules")" \
        = "InfraredConformanceRunStuck $want_stuck"$'\n'"InfraredTemplateConformanceStale $want_stale"$'\n'"InfraredInstallConformanceFailed $want_failed"$'\n'"InfraredInstallConformanceStale $want_istale" ] \
      && jq -e 'all(.[]; (has("for") | not) and (.expr | contains("absent") | not) and .labels.infrared_investigate == "false"
          and (.annotations.summary | contains("{{ `{{ $labels.template }}` }}"))
          and (.annotations.description | contains("{{ `{{ $labels.suite }}` }}")))' <<<"$conformance_rules" >/dev/null \
      && [ "$(jq -c 'map(.keep_firing_for)' <<<"$conformance_rules")" = '[null,"15m","15m","15m"]' ] \
      && [ "$(jq '[.spec.groups[0].rules[] | select(.labels | has("infrared_investigate")) | .alert] | length' <<<"$vmrule_json")" = "$([ -n "$own_registry" ] && echo 14 || echo 13)" ] \
      && [ -n "$stuck_after" ] && [ $((12 + 90 * 60 + stuck_after)) -le $((121 * 60)) ]; then
      ok "$variant: the conformance runs' alerts fire at once on the operator's series, by suite and template: a run more than $stuck_after seconds past its time limit (eks-1125-1500 by 17:01 on 2026-11-25), no pass in 36 hours but for installs and install-*, a failed last run of either, and no pass of installs in 60 hours or of install-* in eight days unless its last run failed, never of a suspended suite; the last three hold 15 minutes without the series; each not investigated; a series no run has written alerts nothing"
    else
      bad "$variant: the conformance runs' alerts are wrong: $conformance_rules"
    fi
    # The copy of Grype's database (workspace TODO 1117; README "An install's
    # own alerts"): stale at once, by repository, once the newest copy is more
    # than 36 hours old, the value its age in hours; missing for 30 minutes,
    # while the copy is on and the operator has read no copy since it started.
    # Neither has absent(), so an install whose copy is off, where the
    # operator writes no copy's age and says the copy is off, alerts nothing.
    # Each is a warning, not investigated, and labelled for Slack, with since,
    # cost, action and resolved beside summary and description; since and
    # cost read the store on this install's own platform, and only on Google
    # Cloud does cost name Cloud NAT's price.
    want_gstale="(time() - max by (repository) (infrared_security_evidence_grype_db_built_timestamp_seconds{job=\"infrared-operator\", platform=\"$want_platform\"})) / 3600 > 36"
    want_gmissing="max(infrared_security_evidence_grype_copy_enabled{job=\"infrared-operator\", platform=\"$want_platform\"}) > 0 unless on () max(infrared_security_evidence_grype_db_built_timestamp_seconds{job=\"infrared-operator\", platform=\"$want_platform\"})"
    grype_rules="$(jq -c '[.spec.groups[0].rules[] | select(.alert | startswith("InfraredGrypeCopy"))]' <<<"$vmrule_json")"
    grype_gcp=false
    [ -n "$data_file" ] && [ "$(jq -r '.Cloud // ""' "$data_file")" = gcp ] && grype_gcp=true
    grep -q -- '-cloud gcp' <<<"${extra:-}" && grype_gcp=true
    if [ "$(jq -r '[.[] | .alert + " " + .expr + " " + (.for // "-")] | join("\n")' <<<"$grype_rules")" \
        = "InfraredGrypeCopyStale $want_gstale -"$'\n'"InfraredGrypeCopyMissing $want_gmissing 30m" ] \
      && jq -e 'all(.[]; .labels.severity == "warning" and .labels.infrared_investigate == "false" and .labels.infrared_slack == "true"
          and (.annotations | keys) == ["action", "cost", "description", "resolved", "since", "summary"]
          and (.expr | contains("absent") | not))' <<<"$grype_rules" >/dev/null \
      && jq -e --arg p "$want_platform" 'all(.[]; (.annotations.since + .annotations.cost) | contains("platform=\\\"" + $p + "\\\"")
          and (split("platform=\\\"")[1:] | all(startswith($p + "\\\""))))' <<<"$grype_rules" >/dev/null \
      && jq -e '.[0].annotations.summary | contains("{{ `{{ printf \"%.0f\" $value }}` }} hours old")' <<<"$grype_rules" >/dev/null \
      && jq -e --argjson gcp "$grype_gcp" 'all(.[]; (.annotations.cost | contains("Cloud NAT")) == $gcp)' <<<"$grype_rules" >/dev/null; then
      ok "$variant: the copy of Grype's database alerts stale over 36 hours at once and missing for 30 minutes, on platform $want_platform, each not investigated and labelled for Slack$([ "$grype_gcp" = true ] && echo ", its cost at Cloud NAT's price")"
    else
      bad "$variant: the copy of Grype's database's alerts are wrong: $grype_rules"
    fi
    # A model key Anthropic refuses (workspace TODO 1487, TODO 1576; README "An
    # install's own alerts"): at once, by org and Secret, from the operator's
    # counts of model calls and of steps. A step that succeeded on that same
    # (org, secret) since the last refusal ends it, never an answered call alone
    # nor a step on another key of the org. Only orgs whose key is the install's
    # to keep: never a customer's own. No absent(), so an install whose agents
    # have made no call alerts nothing.
    want_key="(
  max by (org, secret) (
    tlast_change_over_time(infrared_model_calls_total{job=\"infrared-operator\", platform=\"$want_platform\", secret!=\"\", error=~\"invalid_request_error|authentication_error|permission_error|billing_error\"}[3d])
    or tlast_change_over_time(infrared_model_calls_total{job=\"infrared-operator\", platform=\"$want_platform\", provider=\"anthropic-federated\", error=~\"invalid_request_error|authentication_error|permission_error|billing_error\"}[3d])
  )
  unless on (org, secret) (
    max by (org, secret) (tlast_change_over_time(infrared_step_attempts_total{job=\"infrared-operator\", platform=\"$want_platform\", outcome=\"succeeded\"}[3d]))
    >= on (org, secret) max by (org, secret) (
      tlast_change_over_time(infrared_model_calls_total{job=\"infrared-operator\", platform=\"$want_platform\", secret!=\"\", error=~\"invalid_request_error|authentication_error|permission_error|billing_error\"}[3d])
      or tlast_change_over_time(infrared_model_calls_total{job=\"infrared-operator\", platform=\"$want_platform\", provider=\"anthropic-federated\", error=~\"invalid_request_error|authentication_error|permission_error|billing_error\"}[3d])
    )
  )
)
and on (org) (
  last_over_time(infrared_org_info{job=\"infrared-operator\", platform=\"$want_platform\", kind!=\"tenant\"}[15m])
  or on (org) last_over_time(infrared_org_model_provider{job=\"infrared-operator\", platform=\"$want_platform\", provider=\"anthropic-federated\"}[15m])
)"
    key_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredModelKeyRefused")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$key_rule")" = "$want_key" ] \
      && jq -e '(has("for") | not) and (has("keep_firing_for") | not) and .labels.severity == "critical"
          and .labels.infrared_investigate == "false" and .labels.infrared_slack == "true"
          and (.annotations | keys) == ["description", "resolved", "summary"]
          and (.annotations.summary | contains("{{ `{{ with $labels.secret }}the model key {{ . }} of the org {{ $labels.org }}{{ else }}the federated model access of the org {{ $labels.org }}{{ end }}` }}"))
          and (.annotations.description | contains("{{ `{{ with $labels.secret }}"))
          and (.annotations.resolved | contains("{{ `{{ with $labels.secret }}the model key {{ . }} of the org {{ $labels.org }}{{ else }}the federated model access of the org {{ $labels.org }}{{ end }}` }}"))' <<<"$key_rule" >/dev/null; then
      ok "$variant: a model key Anthropic refuses alerts at once by org and Secret on platform $want_platform, until a step succeeds on that key, for the install's own orgs and its federated ones, not investigated and labelled for Slack"
    else
      bad "$variant: the refused model key's alert is wrong: $key_rule"
    fi
    # A step of the night's audits that failed (workspace TODO 1487; README "An
    # install's own alerts"), whose run reads Succeeded: one alert for an org, on
    # the operator's count of attempts, 25 hours long, so that the next night's
    # failure is the same alert. Not the audits a refused model key stopped, not
    # an org that signed itself up, and no absent(), so an install with no
    # audits alerts nothing.
    audit_errors='error=~"invalid_request_error|authentication_error|permission_error|billing_error"'
    want_audit="sum by (org) (increase(infrared_step_attempts_total{job=\"infrared-operator\", platform=\"$want_platform\", workflow=\"daily-audit\", outcome=~\"failed|dead_lettered\"}[25h])) > 0
unless on (org) sum by (org) (increase(infrared_model_calls_total{job=\"infrared-operator\", platform=\"$want_platform\", workflow=\"daily-audit\", $audit_errors}[25h])) > 0
and on (org) last_over_time(infrared_org_info{job=\"infrared-operator\", platform=\"$want_platform\", kind!=\"tenant\"}[15m])"
    audit_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredDailyAuditFailed")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$audit_rule")" = "$want_audit" ] \
      && jq -e --arg p "$want_platform" '(has("for") | not) and (has("keep_firing_for") | not) and .labels == {severity: "warning", infrared_platform: "true"}
          and (.annotations | keys) == ["description", "summary"]
          and (.annotations.summary | contains("of the org {{ `{{ $labels.org }}` }} failed"))
          and (.annotations.description | contains("platform=\\\"" + $p + "\\\"") and contains("{{ . | label \"role\" }}"))' <<<"$audit_rule" >/dev/null; then
      ok "$variant: a step of the night's audits that failed alerts on platform $want_platform, one alert for an org until 25 hours later, not for a refused model key nor for an org that signed itself up"
    else
      bad "$variant: the failed audits' alert is wrong: $audit_rule"
    fi
    # A workflow that its circuit breaker stopped (workspace TODO 1559; README
    # "An install's own alerts"): one alert for an org, at once, on the operator's
    # gauge, ten minutes long so that a restart of the operator ends none. A pod's
    # own labels go first, so that a new operator's series is not counted beside
    # the old one's. Not an org that signed itself up.
    want_stopped="count by (org) (max by (org, workflow) (last_over_time(infrared_workflow_tripped{job=\"infrared-operator\", platform=\"$want_platform\"}[10m])))
and on (org) last_over_time(infrared_org_info{job=\"infrared-operator\", platform=\"$want_platform\", kind!=\"tenant\"}[15m])"
    stopped_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredWorkflowStopped")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$stopped_rule")" = "$want_stopped" ] \
      && jq -e --arg p "$want_platform" '(has("for") | not) and (has("keep_firing_for") | not) and .labels == {severity: "warning", infrared_platform: "true"}
          and (.annotations | keys) == ["description", "summary"]
          and (.annotations.summary | contains("of the org {{ `{{ $labels.org }}` }} stopped themselves"))
          and (.annotations.description | contains("platform=\\\"" + $p + "\\\"") and contains("max by (workflow, product, reason)") and contains("{{ . | label \"workflow\" }}{{ with (. | label \"product\") }} on {{ . }}{{ end }} ({{ . | label \"reason\" }})"))' <<<"$stopped_rule" >/dev/null; then
      ok "$variant: a workflow that its circuit breaker stopped alerts on platform $want_platform, one alert for an org until its spec changes, not of an org that signed itself up"
    else
      bad "$variant: the stopped workflows' alert is wrong: $stopped_rule"
    fi
    # Applications Argo CD has not brought to rest for an hour (workspace TODO
    # 1525; README "An install's own alerts"): the hour is each Application's
    # own, less five minutes, and all of them are one alert. A sync that never
    # ends is one of them, though what it applied reads as in sync and healthy.
    # Not an org's, whose release says so, and not the sync of one a person took
    # off automatic sync.
    app_mine="argocd_app_info{job=\"argocd-metrics\", platform=\"$want_platform\", project!~\"products|org-.+\""
    want_apps="count(count_over_time((max by (name) (
  $app_mine, autosync_enabled=\"true\", sync_status!=\"Synced\"}
  or $app_mine, health_status!~\"Healthy|Suspended\"}
  or $app_mine, operation!=\"\"}
))[1h:1m]) >= 55)"
    apps_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredApplicationsNotAtRest")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$apps_rule")" = "$want_apps" ] \
      && jq -e --arg p "$want_platform" '(has("for") | not) and (has("keep_firing_for") | not) and .labels == {severity: "warning", infrared_platform: "true"}
          and (.annotations | keys) == ["description", "summary"]
          and (.annotations.summary | startswith("{{ `{{ $value }}` }} of this install"))
          and (.annotations.description | (split("platform=\\\"" + $p + "\\\"") | length) == 4 and contains("limitk(10, ") and contains("{{ . | label \"name\" }}")
            and contains("{{ with (. | label \"operation\") }}"))' <<<"$apps_rule" >/dev/null; then
      ok "$variant: Applications Argo CD has not brought to rest for an hour are one alert on platform $want_platform, an org's Products and what a person holds out of sync left out"
    else
      bad "$variant: the alert on Applications that are not at rest is wrong: $apps_rule"
    fi
    # An actor no run is at work in (workspace TODO 1527; README "An install's
    # own alerts"): more steps on actors than runs at work, for an hour, on this
    # platform alone. An operator just started counts no runs for a moment.
    want_actor="max(infrared_actor_pool_steps{job=\"infrared-operator\", platform=\"$want_platform\"})
> (sum(infrared_runs{job=\"infrared-operator\", platform=\"$want_platform\", phase=\"Running\"}) or vector(0))"
    actor_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredActorLeftBehind")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$actor_rule")" = "$want_actor" ] \
      && jq -e '.for == "1h" and .labels == {severity: "warning", infrared_platform: "true"} and (.annotations | keys) == ["description", "summary"]' <<<"$actor_rule" >/dev/null; then
      ok "$variant: an actor of Agent Substrate's that no run is at work in for an hour is an alert on platform $want_platform"
    else
      bad "$variant: the alert on an actor left behind is wrong: $actor_rule"
    fi
    # A setting of the Gitea steps user or team that the operator keeps
    # setting back (workspace TODO 1513; README "An install's own alerts"): more
    # than three in three hours in an org, for 15 minutes, one alert for each
    # kind of setting however many orgs, on this platform alone. The
    # description names the orgs from the same series.
    want_gitea="count by (object) (sum by (org, object) (increase(infrared_gitea_corrections_total{job=\"infrared-operator\", platform=\"$want_platform\"}[3h])) > 3)"
    gitea_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredGiteaCorrectionsRepeating")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$gitea_rule")" = "$want_gitea" ] \
      && jq -e '.for == "15m" and .labels == {severity: "warning", infrared_platform: "true"} and (.annotations | keys) == ["description", "summary"]' <<<"$gitea_rule" >/dev/null \
      && jq -e --arg p "$want_platform" '.annotations.description | contains("infrared_gitea_corrections_total{job=\\\"infrared-operator\\\", platform=\\\"" + $p + "\\\", object=\\\"%s\\\"}[3h])) > 3")' <<<"$gitea_rule" >/dev/null; then
      ok "$variant: a setting of the Gitea steps user or team that the operator keeps setting back is an alert on platform $want_platform, one for each kind of setting"
    else
      bad "$variant: the alert on Gitea settings set back again and again is wrong: $gitea_rule"
    fi
    # The API near its memory limit (workspace TODO 1545; README "An install's
    # own alerts"): the highest point of five minutes, over four fifths of the
    # limit, at once, and one alert for an evening of such moments.
    want_memory="max(max_over_time(container_memory_working_set_bytes{namespace=\"infrared\", container=\"api\", platform=\"$want_platform\"}[5m]))
/ max(kube_pod_container_resource_limits{job=\"kube-state-metrics\", namespace=\"infrared\", container=\"api\", resource=\"memory\", platform=\"$want_platform\"}) > 0.8"
    memory_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredAPIMemoryHigh")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$memory_rule")" = "$want_memory" ] \
      && jq -e '(has("for") | not) and .keep_firing_for == "1h" and .labels == {severity: "warning", infrared_platform: "true"}
          and (.annotations.summary | contains("{{ `{{ $value | humanizePercentage }}` }}"))' <<<"$memory_rule" >/dev/null; then
      ok "$variant: the API over four fifths of its memory limit is an alert on platform $want_platform, at once and for an hour after"
    else
      bad "$variant: the alert on the API's memory is wrong: $memory_rule"
    fi
    # The API failing an operation on the forge's answers (workspace TODO 1578;
    # README "An install's own alerts"): a 502 to one of the operations that
    # read or write the forge, in every five minutes of fifteen, one alert for
    # each operation, on this platform alone.
    forge_ops='(list|create|move|hydrate|replan)-product-issues?|list-product-run-issues|(list|add)-issue-comments?|announce-product-done|start-incident-change'
    forge_ops="$forge_ops"'|(list|create)-org-repos?|get-repo-(kind|activity)|upload-repo-starter|set-product-environments'
    forge_ops="$forge_ops"'|(get|set)-team-context(-file|-entry)?|add-team-history|get-team-suggestions|seed-team-context'
    forge_ops="$forge_ops"'|(get|set|delete)-human-office(-note)?|(list|export)-human-library|(get|set)-human-library-entry'
    want_forge="sum by (op) (increase(infrared_api_requests_total{job=\"infrared-api\", platform=\"$want_platform\", status=\"502\", op=~\"$forge_ops\"}[5m])) > 0"
    forge_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredAPIForgeErrors")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$forge_rule")" = "$want_forge" ] \
      && jq -e '.for == "15m" and (has("keep_firing_for") | not) and .labels == {severity: "warning", infrared_platform: "true"}
          and (.annotations | keys) == ["description", "summary"] and (.annotations.summary | contains("{{ `{{ $labels.op }}` }}"))' <<<"$forge_rule" >/dev/null; then
      ok "$variant: an operation on the forge that the API has answered with 502 for 15 minutes is an alert on platform $want_platform, one for each operation"
    else
      bad "$variant: the alert on the API's forge errors is wrong: $forge_rule"
    fi
    # Agents that stand still while nothing is broken (workspace TODO 1561;
    # README "An install's own alerts"): the runs that wait for a person, by org
    # and reason, and one for a missing license, which holds every org. On this
    # platform alone, across a restart of the operator, and without the orgs that
    # signed themselves up. A person reads it, and no investigation starts.
    held_of="last_over_time(infrared_runs_held{job=\"infrared-operator\", platform=\"$want_platform\", reason"
    own_orgs="and on (org) last_over_time(infrared_org_info{job=\"infrared-operator\", platform=\"$want_platform\", kind!=\"tenant\"}[15m])"
    want_held="max by (org, reason) ($held_of!=\"LicenseRequired\"}[10m]))
  $own_orgs
or sum by (reason) (max by (org, reason) ($held_of=\"LicenseRequired\"}[10m])))"
    held_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredRunsHeld")' <<<"$vmrule_json")"
    if [ "$(jq -r '.expr' <<<"$held_rule")" = "$want_held" ] \
      && jq -e '.for == "1h" and (has("keep_firing_for") | not) and .labels == {severity: "warning", infrared_platform: "true", infrared_investigate: "false", infrared_slack: "true"}
          and (.annotations | keys) == ["description", "resolved", "summary"]
          and [.annotations.summary | scan("eq \\$labels\\.reason \"([A-Za-z]+)\"")[0]] == ["BudgetExhausted", "BudgetUnset", "BillingHeld"]' <<<"$held_rule" >/dev/null; then
      ok "$variant: runs that have waited an hour for a person are an alert on platform $want_platform, one for each of the install's own orgs and reason, and one for the license"
    else
      bad "$variant: the alert on runs that wait for a person is wrong: $held_rule"
    fi
    # Managed workstations (workspace TODO 1571; README "An install's own
    # alerts"): one that waits for a person, by org and reason; a place of
    # theirs that does, by reason, in place of an alert for each workstation
    # there; and a home that was not saved in time, by org. On this platform
    # alone, and across a restart of the operator. Each says which command names
    # what its series does not. A person reads it, and no investigation starts.
    stations_of="job=\"infrared-operator\", platform=\"$want_platform\""
    want_stations="InfraredWorkstationDegraded 15m max by (org, reason) (last_over_time(infrared_managed_workstations{$stations_of, state=\"Degraded\"}[10m]))
  unless on (reason) last_over_time(infrared_workstation_places{$stations_of, state=\"Degraded\"}[10m])
InfraredWorkstationPlaceDegraded 30m max by (reason) (last_over_time(infrared_workstation_places{$stations_of, state=\"Degraded\"}[10m]))
InfraredWorkstationSaveOverdue 30m max by (org) (last_over_time(infrared_workstation_save_overdue_seconds{$stations_of}[10m])) > 3600"
    station_rules="$(jq -c '[.spec.groups[0].rules[] | select(.alert | startswith("InfraredWorkstation"))]' <<<"$vmrule_json")"
    if [ "$(jq -r '.[] | .alert + " " + .for + " " + .expr' <<<"$station_rules")" = "$want_stations" ] \
      && jq -e 'all(.[]; (has("keep_firing_for") | not) and .labels == {severity: "warning", infrared_platform: "true", infrared_investigate: "false", infrared_slack: "true"}
          and (.annotations | keys) == ["description", "resolved", "summary"])
          and [.[].annotations.description | gsub("\\s+"; " ") | if contains("kubectl -n ir-org-{{ `{{ $labels.org }}` }} get workstations -o wide") then "its" elif contains("kubectl get workstationplaces -o wide") then "places" else "none" end] == ["its", "places", "its"]
          and [.[1].annotations.summary | scan("eq \\$labels\\.reason \"([A-Za-z]+)\"")[0]] == ["PlaceNotReady", "LeftBehind"]' <<<"$station_rules" >/dev/null; then
      ok "$variant: managed workstations that wait for a person, a place of theirs that does, and a home that is not saved in time are alerts on platform $want_platform, one for a cause"
    else
      bad "$variant: the alerts on managed workstations are wrong: $station_rules"
    fi
    # A container that waits for an image from the install's own registry
    # (README "An install's own alerts"), where the template runs one: ten of the last
    # twelve minutes, each container's own and either reason, on whichever
    # cluster, so with no job; and the description lists the ones it counts.
    if [ -n "$own_registry" ]; then
      want_pulled="count(count_over_time((
  max by (cluster, namespace, pod, container) (kube_pod_container_status_waiting_reason{platform=\"$want_platform\", reason=~\"ImagePullBackOff|ErrImagePull\"} == 1)
  and on (cluster, namespace, pod, container)
    kube_pod_container_info{platform=\"$want_platform\", image_spec=~\"${own_registry//./[.]}/.+\"}
)[12m:1m]) >= 10)"
      pulled_rule="$(jq -c '.spec.groups[0].rules[] | select(.alert == "InfraredImageNotPulled")' <<<"$vmrule_json")"
      if [ "$(jq -r '.expr' <<<"$pulled_rule")" = "$want_pulled" ] \
        && jq -e 'def flat: gsub("\\s+"; " ") | gsub("\\( "; "(") | gsub(" \\)"; ")");
            (.expr | flat | ltrimstr("count(") | rtrimstr(")")) as $counted
            | (has("for") | not) and (has("keep_firing_for") | not) and .labels == {severity: "warning", infrared_platform: "true", infrared_investigate: "false", infrared_slack: "true"}
            and (.annotations | keys) == ["description", "resolved", "summary"] and (.annotations.summary | startswith("{{ `{{ $value }}` }} container(s) "))
            and (.annotations.description | gsub("\\\\\""; "\"") | flat | contains("limitk(10, " + $counted + ")"))' <<<"$pulled_rule" >/dev/null; then
        ok "$variant: a container that has waited ten minutes for an image from the install's own registry, $own_registry, is an alert on platform $want_platform, all of them one"
      else
        bad "$variant: the alert on an image that is not pulled is wrong: $pulled_rule"
      fi
    fi
    installs_json="$(sel "$vm_files/installs-dashboard.yaml" '.data["infrared-installs.json"]')"
    if [ "$(sel "$vm_files/installs-dashboard.yaml" '.metadata.name + " " + .metadata.namespace + " " + .metadata.labels.grafana_dashboard')" = "infrared-installs-dashboard monitoring 1" ] \
      && jq -e '.uid == "infrared-installs" and .title == "New installs: install to first Bedrock run"' <<<"$installs_json" >/dev/null \
      && jq -e '.templating.list[0] | .name == "platform" and .multi == true and .includeAll == true and .current.value == "$__all"' <<<"$installs_json" >/dev/null \
      && jq -e '[.panels[].targets[]?.expr | select(contains("platform=~\"$platform\"") | not)] | length == 0' <<<"$installs_json" >/dev/null \
      && jq -e '[.panels[] | select(.type == "row") | .title | ascii_downcase | split(":")[0]] == ["installs", "the funnel", "bedrock", "open platform incidents"]' <<<"$installs_json" >/dev/null \
      && jq -e '([.panels[] | select(.type == "table")] | length) == 1 and ([.panels[] | select(.type == "stat")] | length) >= 9' <<<"$installs_json" >/dev/null \
      && jq -e '[.panels[].targets[]?.expr] | map(select(test("infrared_(install_info|installation_ready|installation_created_timestamp_seconds|orgs_total|products_total|humans_total|cloud_accounts|org_model_provider|step_attempts_total|model_calls_total|model_call_seconds_total|step_tokens_total|step_cost_usd_total|incidents_open|api_requests_total)"))) | length == length' <<<"$installs_json" >/dev/null \
      && jq -e '[.panels[].targets[]?.expr | select(contains("op=~\"login|complete-google-login|complete-github-login|redeem-sign-in-link\""))] | length == 1' <<<"$installs_json" >/dev/null \
      && jq -e '[.panels[].targets[]?.expr | select(contains("provider=\"bedrock\""))] | length >= 8' <<<"$installs_json" >/dev/null \
      && jq -e '[.panels[] | select(.type != "row") | .gridPos | (.x + .w) <= 24] | all' <<<"$installs_json" >/dev/null; then
      ok "$variant: the installs dashboard, from Ready to the first Bedrock call, by platform"
    else
      bad "$variant: the installs dashboard is missing or wrong"
    fi
    if jq -e '[.panels[] | select(.id == 19 or .id == 20 or .id == 22) | .targets[0] | select((.expr | contains("provider")) and (.legendFormat | contains("provider")))] | length == 3' <<<"$fleet_json" >/dev/null \
      && jq -e '[.panels[] | select(.type == "row" and (.title | startswith("Model calls")))] | length == 1' <<<"$fleet_json" >/dev/null \
      && jq -e '([.panels[].targets[]?.expr | select(contains("infrared_model_calls_total"))] | length) == 3 and ([.panels[].targets[]?.expr | select(contains("infrared_model_call_seconds_total"))] | length) == 1' <<<"$fleet_json" >/dev/null \
      && jq -e '[.panels[] | select(.type != "row") | .gridPos | (.x + .w) <= 24] | all' <<<"$fleet_json" >/dev/null \
      && jq -e '[.panels[].id] | length == (unique | length)' <<<"$fleet_json" >/dev/null; then
      ok "$variant: the Fleet dashboard splits the agent steps by provider and shows the model calls"
    else
      bad "$variant: the Fleet dashboard lacks the provider split or the model-call row"
    fi
    rw_count="$(sel "$vm_app" "$vo.vmagent.additionalRemoteWrites // [] | length")"
    if [ -n "$tele_url" ]; then
      if [ "$rw_count" = 1 ] \
        && [ "$(sel "$vm_app" "$vo.vmagent.additionalRemoteWrites[0] | .url + \" \" + .bearerTokenSecret.name + \"/\" + .bearerTokenSecret.key + \" \" + .maxDiskUsage + \" \" + (.inlineUrlRelabelConfig | length | tostring)")" = "$tele_url telemetry-token/token 800MiB 9" ] \
        && [ "$(sel "$vm_app" "$vo.vmagent.spec.remoteWriteSettings.showURL")" = true ]; then
        ok "$variant: the metrics stack's own vmagent writes to $tele_url as platform $want_platform, with the token of telemetry-token and a disk buffer, and names the URL on its write series"
      else
        bad "$variant: the metrics stack's vmagent does not write to $tele_url with the token, the buffer and showURL: $(sel "$vm_app" "$vo.vmagent | tojson")"
      fi
      # Each queue flushes by itself, so the interval holds the number of writes
      # down only with the queues named, and VMSingle's too: the operator writes
      # 0 for a URL without one, which vmagent takes as 1 (workspace TODO 1412).
      if [ "$(sel "$vm_app" "$vo.vmagent | [.spec.remoteWriteSettings.flushInterval, .additionalRemoteWrites[0].queues, .spec.remoteWriteSettings.queues] | join(\" \")")" = "15s 1 4" ]; then
        ok "$variant: the metrics stack's vmagent writes to $tele_url from one queue every 15 s, and VMSingle keeps four"
      else
        bad "$variant: the metrics stack's vmagent does not write to $tele_url from one queue every 15 s beside VMSingle's four"
      fi
    elif [ "$rw_count" = 0 ] && [ "$(sel "$vm_app" "$vo.vmagent.spec | has(\"remoteWriteSettings\")")" = false ]; then
      ok "$variant: the metrics stack's vmagent writes to no plane without a telemetry URL, and its settings are the chart's"
    else
      bad "$variant: the metrics stack's vmagent has a remote write or write settings without a telemetry URL"
    fi
    if jq -e '.templating.list[0] | .name == "platform" and .query.query == "label_values(up, platform)"' <<<"$fleet_json" >/dev/null \
      && jq -e '[.panels[].targets[]?.expr | select(contains("platform=~\"$platform\""))] | length > 0' <<<"$fleet_json" >/dev/null \
      && jq -e '[.panels[].targets[]?.expr | select(contains("cluster"))] | length == 0' <<<"$fleet_json" >/dev/null; then
      ok "$variant: the Fleet dashboard groups by platform"
    else
      bad "$variant: the Fleet dashboard does not group by platform, or still names cluster"
    fi
  fi
  tele_vm="$out/components/telemetry/vmagent.yaml"
  tele_kust="$out/components/telemetry/kustomization.yaml"
  if [ -n "$tele_url" ] && [ "$tele_metrics" = false ]; then
    if grep -q '^kind: Application' "$tele_app" && grep -q -- "-remoteWrite.url=$tele_url" "$tele_vm" \
      && grep -q -- "-remoteWrite.label=platform=$tele_platform" "$tele_vm" && grep -q '^kind: Deployment' "$tele_vm" \
      && grep -q -- '^            - -remoteWrite.showURL=true$' "$tele_vm" \
      && grep -q 'secretName: telemetry-token' "$tele_vm" && grep -q 'user_email' "$tele_vm" \
      && grep -q 'infrared.darkshift.io/layer: observability' "$tele_app" && grep -q -- '- vmagent.yaml' "$tele_kust"; then
      ok "$variant: telemetry renders a vmagent writing to $tele_url as platform $tele_platform"
    else
      bad "$variant: telemetry does not render the vmagent for $tele_url as platform $tele_platform"
    fi
    if grep -q -- '^            - -remoteWrite.flushInterval=15s$' "$tele_vm" && grep -q -- '^            - -remoteWrite.queues=1$' "$tele_vm"; then
      ok "$variant: telemetry's vmagent writes from one queue every 15 s"
    else
      bad "$variant: telemetry's vmagent does not write from one queue every 15 s"
    fi
  elif grep -q '^kind:' "$tele_app" "$tele_vm" "$tele_kust" 2>/dev/null; then
    bad "$variant: telemetry holds objects without a telemetry URL or beside the metrics stack"
  else
    ok "$variant: telemetry holds no objects"
  fi
  # The variant's edge, stores, cloud, names, backup bucket, components left
  # out and forge, by flag or in its -data file.
  edge="$(sed -n -E 's/.*-edge ([^ ]+).*/\1/p' <<<"${extra:-}")"
  stores=false cloud="" backup="" endpoint="" region="" provider="" domain="" host="" token_key="" disabled="[]"
  tunnel_id="" tunnel_key="" custom=false proof="" tunnel_mode="" publish=false private=false tunnel_hosts="" tunnel_hosts_json="[]"
  edge_private=false limit=null
  forge="$(sed -n -E 's/.*-forge ([^ ]+).*/\1/p' <<<"${extra:-}")"
  grep -qw -- -stores <<<"${extra:-}" && stores=true
  capable=false
  grep -qw -- -substrate-capable <<<"${extra:-}" && capable=true
  # The backups' settings, Zot's retention, the archive's server name and a
  # restore: only the -data variants set them. *_app is what the infrared
  # Application carries.
  copies_recipients="[]" pg_archive=false pg_schedule="" pg_retention="" mirror_schedule="" mirror_retention=""
  pg_server="" restoring_point="" prefix="" backup_app="{}" retention_app="{}"
  zot_addr="$(sed -n -E 's/(^|.* )-registry ([^ ]+).*/\2/p' <<<"${extra:-}")"
  backup="$(sed -n -E 's/.*-backup [^ ]*"bucket":"([^"]*)".*/\1/p' <<<"${extra:-}")"
  if [ -n "$data_file" ]; then
    edge="$(yq -p json -r '.Edge // ""' "$data_file")"
    stores="$(yq -p json -r '.Stores // false' "$data_file")"
    cloud="$(yq -p json -r '.Cloud // ""' "$data_file")"
    backup="$(yq -p json -r '.Backup.Bucket // ""' "$data_file")"
    endpoint="$(yq -p json -r '.Backup.Endpoint // ""' "$data_file")"
    region="$(yq -p json -r '.Backup.Region // ""' "$data_file")"
    provider="$(yq -p json -r '.Backup.Provider // ""' "$data_file")"
    domain="$(yq -p json -r '.PlatformDomain // ""' "$data_file")"
    host="$(yq -p json -r '.InfraredHost // ""' "$data_file")"
    token_key="$(jq -r '.DomainTokenKey // ""' "$data_file")"
    tunnel_id="$(jq -r '.TunnelID // ""' "$data_file")"
    tunnel_key="$(jq -r '.TunnelCredentialsKey // ""' "$data_file")"
    custom="$(jq -r '.CustomHostnames // false' "$data_file")"
    proof="$(jq -r '.EdgeProofSecret // ""' "$data_file")"
    tunnel_mode="$(jq -r '.TunnelMode // ""' "$data_file")"
    publish="$(jq -r '.TunnelPublish // false' "$data_file")"
    private="$(jq -r '.SignInPrivate // false' "$data_file")"
    edge_private="$(jq -r '.PrivateEdge // false' "$data_file")"
    limit="$(jq -c '.VisitorLimit // null' "$data_file")"
    tunnel_hosts="$(jq -r '(.TunnelHostnames // []) | join(" ")' "$data_file")"
    tunnel_hosts_json="$(jq -c '.TunnelHostnames // []' "$data_file")"
    disabled="$(yq -p json -o json -I0 '.Disabled // []' "$data_file")"
    forge="$(yq -p json -r '.Forge // ""' "$data_file")"
    zot_addr="$(yq -p json -r '.Registry // ""' "$data_file")"
    capable="$(yq -p json -r '.SubstrateCapable // false' "$data_file")"
    copies_recipients="$(jq -c '.Copies.Recipients // []' "$data_file")"
    pg_archive="$(jq -r '.PostgresArchive.Enabled // false' "$data_file")"
    pg_schedule="$(jq -r '.PostgresArchive.Schedule // ""' "$data_file")"
    pg_retention="$(jq -r '.PostgresArchive.Retention // ""' "$data_file")"
    mirror_schedule="$(jq -r '.Copies.Mirror.Schedule // ""' "$data_file")"
    mirror_retention="$(jq -r '.Copies.Mirror.Retention // ""' "$data_file")"
    pg_server="$(jq -r '.PostgresServerName // ""' "$data_file")"
    restoring_point="$(jq -r '.Restore.Point // ""' "$data_file")"
    prefix="$(jq -r '.Backup.Prefix // ""' "$data_file")"
    # The backups' settings that are set, as the chart's backup values name
    # them: recipients, mirror.schedule, retention (the mirror's) and
    # postgres.archive.
    backup_app="$(jq -c '(.Copies // {}) as $c
      | {recipients: ($c.Recipients // []), mirror: {schedule: ($c.Mirror.Schedule // "")},
         retention: ($c.Mirror.Retention // ""), postgres: {archive: (.PostgresArchive.Enabled // false)}}
      | .mirror |= with_entries(select(.value != "")) | .postgres |= with_entries(select(.value == true))
      | with_entries(select(.value != {} and .value != [] and .value != ""))' "$data_file")"
    retention_app="$(jq -c '(.RegistryRetention // {})
      | {untaggedAfter: .UntaggedAfter, keepTags: .KeepTags, keepNewest: .KeepNewest, gcInterval: .GCInterval, gcDelay: .GCDelay}
      | with_entries(select(.value != null and .value != "" and .value != [] and .value != 0))' "$data_file")"
  fi
  # Behind a Cloudflare Tunnel (ADR 0064): a gateway edge and the tunnel's id;
  # beside the nodes' own ports with mode beside (ADR 0090), where the edge
  # renders as without one and cloudflared runs beside it.
  tunnel=false beside=false
  if [ "$edge" = gateway ] && [ -n "$tunnel_id" ]; then
    if [ "$tunnel_mode" = beside ]; then beside=true; else tunnel=true; fi
  fi
  # The private edge (ADR 0100), on a gateway edge: the tunnel's edge without
  # cloudflared. inside: the edge on the authority inside the cluster, behind
  # a tunnel or private (hack/render refuses the two together).
  [ "$edge" = gateway ] || edge_private=false
  inside="$tunnel" inside_said="behind the tunnel"
  [ "$edge_private" = true ] && inside=true inside_said="with the edge private"
  # Infrared's own name on the edge: its host, unless the private sign-in
  # keeps it off (ADR 0090).
  ihost="$host"
  [ "$edge" = gateway ] && [ "$private" = true ] && ihost=""
  # The platform domain on a Cloudflare token of its own (ADR 0063): a
  # gateway edge, a platform domain and the key, never behind a tunnel or with
  # the edge private.
  split=false
  [ "$edge" = gateway ] && [ -n "$domain" ] && [ -n "$token_key" ] && [ "$inside" = false ] && split=true
  # Agent Substrate: the stores, the registry and the preflight's yes.
  substrate=false
  [ "$stores" = true ] && [ -n "$zot_addr" ] && [ "$capable" = true ] && substrate=true
  # The infrared Application carries the install's backup bucket even without
  # the stores, but backups need the stores.
  carried_backup="$backup"
  [ "$stores" = true ] || backup=""
  # The copies' buckets need the stores, a backup bucket and a recipient; a
  # restore the stores and a backup bucket; the WAL archive the stores, a
  # backup bucket and .PostgresArchive.Enabled.
  copies_on=false restoring=false archive_on=false
  # Substrate's test actors: on unless substrate-test-actors is left out. The
  # infrared Application never carries that name, and carries
  # substrate.testActors: true with the stores and a registry when it is absent.
  test_actors=true carried_disabled="$disabled"
  if jq -e 'index("substrate-test-actors") != null' <<<"$disabled" >/dev/null; then test_actors=false; fi
  carried_disabled="$(jq -c 'map(select(. != "substrate-test-actors"))' <<<"$disabled")"
  [ -n "$backup" ] && [ "$copies_recipients" != "[]" ] && copies_on=true
  [ -n "$backup" ] && [ -n "$restoring_point" ] && restoring=true
  [ -n "$backup" ] && [ "$pg_archive" = true ] && archive_on=true
  # The code index: on with the image registry and its pin among the images,
  # by flag or in the -data file; with a pull secret, copied through
  # infrared-platform.
  image_registry="$(sed -n -E 's/.*-image-registry ([^ ]+).*/\1/p' <<<"${extra:-}")"
  var_images="$(sed -n -E 's/.*-images ([^ ]+).*/\1/p' <<<"${extra:-}")"
  if [ -n "$data_file" ]; then
    image_registry="$(yq -p json -r '.ImageRegistry // ""' "$data_file")"
    var_images="$(yq -p json -o json -I0 '.Images // {}' "$data_file")"
  fi
  [ -n "$var_images" ] || var_images='{}'
  pin_tag="$(jq -r '(.["code-index"] // {}) | (.tag // .Tag // "")' <<<"$var_images")"
  pin_digest="$(jq -r '(.["code-index"] // {}) | (.digest // .Digest // "")' <<<"$var_images")"
  code_index=false ci_pull=false
  if [ -n "$image_registry" ] && { [ -n "$pin_tag" ] || [ -n "$pin_digest" ]; }; then code_index=true; fi
  [ "$code_index" = true ] && [ -n "$pull_secret" ] && ci_pull=true
  # Valkey, Infrared's API's shared cache (ADR 0122): on with Valkey, by flag
  # or in the -data file.
  valkey=false
  if [ -n "$data_file" ]; then
    [ "$(jq -r '.Valkey // false' "$data_file")" = true ] && valkey=true
  elif grep -qE '(^| )-valkey( |$)' <<<"${extra:-}"; then
    valkey=true
  fi
  # The chart's repository, where Substrate's images come from, and the
  # registry token, by flag or in the -data file.
  chart_repo="$(sed -n -E 's/.*-chart-repo ([^ ]+).*/\1/p' <<<"${extra:-}")"
  sub_registry="$(sed -n -E 's/.*-substrate-registry ([^ ]+).*/\1/p' <<<"${extra:-}")"
  token_gsa="" token_host="" token_region="" token_role="" token_hostnet=""
  agent_pool=""
  if [ -n "$data_file" ]; then
    chart_repo="$(jq -r '.infraredChartRepo // .InfraredChartRepo // ""' "$data_file")"
    sub_registry="$(jq -r '.SubstrateRegistry // ""' "$data_file")"
    agent_pool="$(jq -c '.AgentPool // empty' "$data_file")"
    token_gsa="$(jq -r '.RegistryToken.GCPServiceAccount // ""' "$data_file")"
    token_host="$(jq -r '.RegistryToken.Registry // ""' "$data_file")"
    token_region="$(jq -r '.RegistryToken.AWSRegion // ""' "$data_file")"
    token_role="$(jq -r '.RegistryToken.AWSRoleARN // ""' "$data_file")"
    token_hostnet="$(jq -r '.RegistryToken.AWSHostNetwork // false' "$data_file")"
  fi
  [ -n "$chart_repo" ] || chart_repo=us-central1-docker.pkg.dev/darkshift-preprod/infrared/charts
  sub_reg="${sub_registry:-ghcr.io/agent-substrate/substrate}"

  # Leftover template syntax, only in files that came from a .tmpl (vendored
  # upstream files are copied verbatim and are none of our business).
  while IFS= read -r t; do
    rel="${t#template/}"; rel="${rel%.tmpl}"
    rel="${rel//__cluster__/$cluster}"
    if grep -nE '\[\[|\]\]' "$out/$rel" >/dev/null; then bad "$variant: template syntax left in $rel"; fi
  done < <(find template -type f -name '*.tmpl')
  if find "$out" -name '*__cluster__*' | grep -q .; then bad "$variant: __cluster__ left in a path"; fi
  if find "$out" -name '*.tmpl' | grep -q .; then bad "$variant: a .tmpl suffix survived"; fi

  # Every file parses.
  while IFS= read -r f; do
    yq -e 'true' "$f" >/dev/null 2>&1 || yq '.' "$f" >/dev/null 2>&1 || bad "$variant: $f does not parse as YAML"
  done < <(find "$out" -type f \( -name '*.yaml' -o -name '*.yml' \))

  reg="$out/registry/clusters/$cluster"
  [ -f "$reg/registry.yaml" ] || bad "$variant: no registry.yaml"
  [ "$(yq -r '.metadata.name' "$reg/registry.yaml")" = "registry-$cluster" ] || bad "$variant: root Application is not registry-$cluster"

  # Application conventions.
  for f in "$reg/registry.yaml" "$reg"/components/*.yaml; do
    holds_objects "$f" || continue
    [ "$(yq -N -r '.metadata.labels["app.kubernetes.io/part-of"]' "$f")" = "infrared-gitops" ] \
      || bad "$variant: $(basename "$f") lacks app.kubernetes.io/part-of: infrared-gitops"
    [ "$(yq -N -r '.spec.syncPolicy.retry.limit' "$f")" = "5" ] || bad "$variant: $(basename "$f") retry.limit is not 5"
    if [ "$f" != "$reg/registry.yaml" ]; then
      [ "$(yq -N -r '.metadata.annotations["argocd.argoproj.io/sync-wave"] // ""' "$f")" != "" ] \
        || bad "$variant: $(basename "$f") has no sync wave"
      yq -N -e '.spec.syncPolicy.syncOptions[] | select(. == "SkipDryRunOnMissingResource=true")' "$f" >/dev/null \
        || bad "$variant: $(basename "$f") lacks SkipDryRunOnMissingResource=true"
    fi
  done

  fits "$variant" "$reg"

  # Layers: every Application names its layer with infrared.darkshift.io/layer,
  # one of the layers infrared-api knows, except the root and the ten
  # Applications on main, which keep their files byte for byte and take their
  # layer from their names (README, "Layers and wave bands").
  for f in "$reg/registry.yaml" "$reg"/components/*.yaml; do
    holds_objects "$f" || continue
    while IFS=$'\t' read -r name layer; do
      [ -n "$name" ] || continue
      if [ -z "$layer" ]; then
        # Whole names only: grep -w would take a hyphen for a word's end.
        if tr ' ' '\n' <<<"${unlabelled//\$cluster/$cluster}" | grep -qxF -- "$name"; then
          layers_by_name=$((layers_by_name + 1))
        else
          bad "$variant: Application $name has no infrared.darkshift.io/layer"
        fi
      elif tr ' ' '\n' <<<"$known_layers" | grep -qxF -- "$layer"; then
        layers_labelled=$((layers_labelled + 1))
      else
        bad "$variant: Application $name names layer $layer, which infrared-api does not know ($known_layers)"
      fi
    done < <(sel "$f" 'select(.kind == "Application") | [.metadata.name, (.metadata.labels["infrared.darkshift.io/layer"] // "")] | @tsv')
  done

  # Flavor-specific components.
  alb="$(yq -N -r '.kind // ""' "$reg/components/aws-load-balancer-controller.yaml" | grep -c Application || true)"
  if [ "$flavor" = eks ]; then
    [ "$alb" = 1 ] && ok "$variant: aws-load-balancer-controller present" || bad "$variant: aws-load-balancer-controller missing"
  else
    [ "$alb" = 0 ] && ok "$variant: aws-load-balancer-controller absent" || bad "$variant: aws-load-balancer-controller rendered"
  fi
  # Metrics: on k3s with the stores VMSingle's data is on an emptyDir of 10Gi,
  # named data, and its claim asks for no space, which the operator makes no
  # claim for (a null would not survive an apply of the Application); without
  # the stores, on EKS, and on Google Cloud (Cloud gcp, where the default class
  # is a persistent disk that follows the pod), its 10Gi claim of the default
  # class. With the store's size (MetricsStorage, by flag or in the -data
  # file) the emptyDir or the claim is that size instead.
  # Nothing else in the stack asks for a claim: Grafana's persistence,
  # Alertmanager's storage and vmagent's stateful mode stay off.
  vm="$reg/components/victoria-metrics-k8s-stack.yaml"
  if holds_objects "$vm"; then
    vmsingle="$(yq -o json -I0 '.spec.sources[1].helm.valuesObject.vmsingle.spec | {"storage": .storage, "volumes": .volumes}' "$vm")"
    vm_size="$(sed -n -E 's/.*-metrics-storage ([^ ]+).*/\1/p' <<<"${extra:-}")"
    if [ -z "$vm_size" ] && [ -n "$data_file" ]; then
      vm_size="$(jq -r '.MetricsStorage // ""' "$data_file")"
    fi
    vm_size="${vm_size:-10Gi}"
    vm_empty=false
    [ "$flavor" = k3s ] && [ "$stores" = true ] && [ "$cloud" != gcp ] && vm_empty=true
    if [ "$vm_empty" = true ]; then
      want_vm='{"storage":{"resources":{"requests":{"storage":"0"}}},"volumes":[{"name":"data","emptyDir":{"sizeLimit":"'"$vm_size"'"}}]}'
    else
      want_vm='{"storage":{"resources":{"requests":{"storage":"'"$vm_size"'"}}},"volumes":null}'
    fi
    [ "$vmsingle" = "$want_vm" ] \
      && [ "$(yq -r '.spec.sources[1].helm.valuesObject | [(.grafana.persistence.enabled // false), (.alertmanager.spec.storage // "none"), (.vmagent.spec.statefulMode // false), (.vmagent.spec.statefulStorage // "none")] | join(" ")' "$vm")" = "false none false none" ] \
      && ok "$variant: VMSingle's data $([ "$vm_empty" = true ] && echo "on an emptyDir of $vm_size, no claim" || echo "on a $vm_size claim"), and nothing else in the stack asks for one" \
      || bad "$variant: VMSingle's storage is $vmsingle, want $want_vm, or another part of the stack asks for a claim"
    # The metrics' nightly copy: only on Google Cloud with the backup bucket on
    # Google Cloud Storage, a CronJob on VMSingle's node that mounts its claim
    # read-only and writes as its own ServiceAccount under <prefix>/metrics/.
    mb="$(yq -o json -I0 '[.spec.sources[1].helm.valuesObject.extraObjects[] | select(.metadata.name == "metrics-backup") | .kind] | sort' "$vm")"
    if [ "$cloud" = gcp ] && [ "$provider" = gcs ] && [ -n "$backup" ]; then
      cj="$(yq -o json -I0 '.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "CronJob" and .metadata.name == "metrics-backup") | .spec.jobTemplate.spec.template.spec' "$vm")"
      [ "$mb" = '["CronJob","ServiceAccount","VMRule"]' ] \
        && [ "$(jq -r '.serviceAccountName + " " + (.volumes[0].persistentVolumeClaim | .claimName + " " + (.readOnly | tostring)) + " " + .affinity.podAffinity.requiredDuringSchedulingIgnoredDuringExecution[0].labelSelector.matchLabels["app.kubernetes.io/name"]' <<<"$cj")" = "metrics-backup vmsingle-victoria-metrics-k8s-stack true vmsingle" ] \
        && grep -qF "gcs://$backup/" <<<"$(jq -r '.containers[0].args[0]' <<<"$cj")" \
        && grep -qE '/metrics"$' <<<"$(jq -r '.containers[0].args[0]' <<<"$cj" | grep '^base=')" \
        && ok "$variant: the metrics are copied every night to gcs://$backup/<prefix>/metrics/ from VMSingle's node, as metrics-backup" \
        || bad "$variant: the metrics' nightly copy is not rendered as it should be: $mb"
    else
      [ "$mb" = '[]' ] && ok "$variant: no nightly copy of the metrics, which needs Google Cloud and a gcs bucket" \
        || bad "$variant: the metrics' nightly copy rendered without Google Cloud and a gcs bucket: $mb"
    fi
    # Grafana's own metrics and local admin (README "Grafana's own metrics";
    # workspace TODO 794, TODO 1553), at every stage of the door:
    # grafana.admin.existingSecret names grafana-admin; Grafana's /metrics takes
    # basic auth from the Secret grafana-metrics through its environment, never
    # grafana.ini; vmagent's scrape of Grafana, the chart's one endpoint, sends
    # the same; and the PreSync hook grafana-metrics-prepare makes both Secrets
    # in monitoring: its image by digest, a Role that gets those two Secrets
    # alone and creates, and a script that reads each Secret before it creates
    # one and never deletes, patches or replaces either. No Secret of those
    # names renders.
    gm_values="$(yq -o json -I0 '.spec.sources[1].helm.valuesObject | {
        "admin": (.grafana.admin // null),
        "env": [.grafana.envValueFrom | to_entries[] | select(.key | test("^GF_METRICS_")) | .key + "=" + .value.secretKeyRef.name + "/" + .value.secretKeyRef.key],
        "ini": (.grafana["grafana.ini"].metrics // null),
        "scrape": [.grafana.vmScrape.spec.endpoints[] | .port + " " + .basicAuth.username.name + "/" + .basicAuth.username.key + " " + .basicAuth.password.name + "/" + .basicAuth.password.key],
        "hook": [.extraObjects[] | select(.metadata.name == "grafana-metrics-prepare") | .kind + " " + .metadata.namespace + " " + .metadata.annotations["argocd.argoproj.io/hook"] + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"]],
        "rules": [.extraObjects[] | select(.kind == "Role" and .metadata.name == "grafana-metrics-prepare") | .rules[]],
        "secret": [.extraObjects[] | select(.kind == "Secret" and (.metadata.name == "grafana-admin" or .metadata.name == "grafana-metrics" or .metadata.name == "victoria-metrics-k8s-stack-grafana"))]}' "$vm")"
    gm_want='{"admin":{"existingSecret":"grafana-admin"},'
    gm_want="$gm_want"'"env":["GF_METRICS_BASIC_AUTH_USERNAME=grafana-metrics/username","GF_METRICS_BASIC_AUTH_PASSWORD=grafana-metrics/password"],"ini":null,'
    gm_want="$gm_want"'"scrape":["{{ .Values.grafana.service.portName }} grafana-metrics/username grafana-metrics/password"],'
    gm_want="$gm_want"'"hook":["ServiceAccount monitoring PreSync -10","Role monitoring PreSync -10","RoleBinding monitoring PreSync -10","Job monitoring PreSync -9"],'
    gm_want="$gm_want"'"rules":[{"apiGroups":[""],"resources":["secrets"],"resourceNames":["grafana-admin","grafana-metrics"],"verbs":["get"]},{"apiGroups":[""],"resources":["secrets"],"verbs":["create"]}],"secret":[]}'
    gm_job='.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "Job" and .metadata.name == "grafana-metrics-prepare") | .spec.template.spec'
    gm_sh="$(yq -r "$gm_job | .containers[0].command[2]" "$vm")"
    if [ "$gm_values" = "$gm_want" ] \
      && [ "$(yq -r "$gm_job | .serviceAccountName + \" \" + (.securityContext.runAsNonRoot | tostring)" "$vm")" = "grafana-metrics-prepare true" ] \
      && yq -r "$gm_job | .containers[0].image" "$vm" | grep -qE '^docker\.io/alpine/k8s:[0-9.]+@sha256:[0-9a-f]{64}$' \
      && [ "$(grep -oE 'kubectl [a-z]+' <<<"$gm_sh" | tr '\n' ' ')" = "kubectl get kubectl create " ] \
      && grep -qFx "  if kubectl get secret \"\$name\" >/dev/null 2>&1; then" <<<"$gm_sh" \
      && grep -qFx "type: \$type" <<<"$gm_sh" && grep -qFx "  name: \$name" <<<"$gm_sh" \
      && grep -qFx "  \$user_key: \$user" <<<"$gm_sh" && grep -qFx "  \$pass_key: \$password" <<<"$gm_sh" \
      && grep -qFx 'ensure_secret grafana-admin Opaque admin-user admin admin-password' <<<"$gm_sh" \
      && grep -qFx 'ensure_secret grafana-metrics kubernetes.io/basic-auth username vmagent password' <<<"$gm_sh" \
      && grep -qF "head -c 48)" <<<"$gm_sh"; then
      ok "$variant: Grafana uses grafana-admin, its /metrics takes grafana-metrics from its environment, vmagent's scrape sends it, and a PreSync hook makes both once"
    else
      bad "$variant: Grafana's admin or metrics credential is $gm_values, want $gm_want, or the hook grafana-metrics-prepare is wrong"
    fi
  fi
  if [ -n "$token_host" ]; then
    # The chart derives its pull secret from registryToken: none named here.
    [ "$(yq -r '.spec.sources[0].helm.valuesObject.imagePullSecrets | length' "$reg/components/infrared.yaml")" = 0 ] \
      && ok "$variant: the infrared Application names no pull secret: the chart's registryToken is it" \
      || bad "$variant: imagePullSecrets should be empty with the registry token"
  elif [ -n "$pull_secret" ]; then
    [ "$(yq -r '.spec.sources[0].helm.valuesObject.imagePullSecrets[0].name' "$reg/components/infrared.yaml")" = "$pull_secret" ] \
      || bad "$variant: imagePullSecrets not rendered into the infrared Application"
  else
    [ "$(yq -r '.spec.sources[0].helm.valuesObject.imagePullSecrets | length' "$reg/components/infrared.yaml")" = 0 ] \
      || bad "$variant: imagePullSecrets should be empty"
  fi
  [ "$(yq -r '.spec.sources[0].helm.valuesObject.builds.registry' "$reg/components/infrared.yaml")" = "$registry" ] \
    || bad "$variant: infrared Application builds.registry is not \"$registry\""
  # The chart's repository, which Argo CD pulls the chart from, carried as the
  # chart's gitops.chartRepository so adoption keeps the operator's.
  [ "$(yq -r '.spec.sources[0] | .repoURL + " " + .helm.valuesObject.gitops.chartRepository' "$reg/components/infrared.yaml")" = "$chart_repo $chart_repo" ] \
    && ok "$variant: the infrared Application pulls the chart from $chart_repo and carries it" \
    || bad "$variant: the infrared Application's chart repository or gitops.chartRepository is not $chart_repo"
  # The install's settings that Argo CD's render of the chart has to keep once
  # it adopts the release, each carried only when it is set: exactly these
  # keys, with these values. The edge and its previews only in gateway mode.
  want=""
  if [ "$edge" = gateway ]; then
    want="installation: {edge: gateway"
    # The private edge (ADR 0100).
    [ "$edge_private" = true ] && want="$want, privateEdge: true"
    signin_private=""
    [ "$private" = true ] && signin_private=", signInPrivate: true"
    [ -n "$domain" ] && [ -n "$host" ] \
      && want="$want, previews: {domain: \"$domain\", signInURL: \"https://$host\"${token_key:+, domainTokenKey: \"$token_key\"}$signin_private}"
    # The tunnel, alone or beside the nodes' own ports, with its mode and
    # publish when beside, and its hostnames, alone or beside (ADR 0090).
    tunnel_carried=""
    [ "$beside" = true ] && tunnel_carried=", mode: beside"
    [ "$beside" = true ] && [ "$publish" = true ] && tunnel_carried="$tunnel_carried, publish: true"
    [ "$tunnel_hosts_json" != "[]" ] && tunnel_carried="$tunnel_carried, hostnames: $tunnel_hosts_json"
    { [ "$tunnel" = true ] || [ "$beside" = true ]; } \
      && want="$want, tunnel: {id: \"$tunnel_id\", credentialsKey: \"${tunnel_key:-cloudflare-tunnel-credentials}\"$tunnel_carried}"
    want="$want}"$'\n'
  fi
  [ "$stores" = true ] && want="${want}stores: {enabled: true}"$'\n'
  # backup: the bucket with its endpoint, region and prefix as set, and the
  # backups' settings that are set.
  carried="$(jq -cn --arg b "$carried_backup" --arg e "$endpoint" --arg r "$region" --arg p "$prefix" --argjson s "$backup_app" '
    (if $b == "" then {} else {bucket: $b} + (if $e == "" then {} else {endpoint: $e} end)
      + (if $r == "" then {} else {region: $r} end) + (if $p == "" then {} else {prefix: $p} end) end) + $s')"
  [ "$carried" != "{}" ] && want="${want}backup: $carried"$'\n'
  [ "$carried_disabled" != "[]" ] && want="${want}components: {disabled: $carried_disabled}"$'\n'
  [ "$stores" = true ] && [ -n "$zot_addr" ] && [ "$test_actors" = true ] && want="${want}substrate: {testActors: true}"$'\n'
  [ "$code_index" = true ] && want="${want}codeIndex: {enabled: true, image: {tag: \"$pin_tag\", digest: \"$pin_digest\"}}"$'\n'"platformTokens: {existingSecret: infrared-platform-tokens}"$'\n'
  if [ "$forge" = gitea ]; then
    gitea_class=""
    [ "$cloud" = linode ] && gitea_class=", persistence: {storageClass: linode-block-storage-retain}"
    want="${want}gitea: {enabled: true$gitea_class}"$'\n'"giteaAdmin: {existingSecret: infrared-gitea-admin}"$'\n'
  fi
  [ -n "$token_gsa" ] && want="${want}registryToken: {gcpServiceAccount: \"$token_gsa\", registry: \"$token_host\"}"$'\n'
  if [ -n "$token_region" ]; then
    aws_token="region: \"$token_region\""
    [ -n "$token_role" ] && aws_token="$aws_token, roleArn: \"$token_role\""
    [ "$token_hostnet" = true ] && aws_token="$aws_token, hostNetwork: true"
    want="${want}registryToken: {aws: {$aws_token}, registry: \"$token_host\"}"$'\n'
  fi
  if [ -n "$zot_addr" ] || [ "$retention_app" != "{}" ]; then
    want="${want}registry: $(jq -cn --arg a "$zot_addr" --argjson r "$retention_app" '{} + (if $a != "" then {address: $a} else {} end) + (if $r != {} then {retention: $r} else {} end)')"$'\n'
  fi
  want="$(yq -o json -I0 'sort_keys(..)' <<<"${want:-"{}"}")"
  got="$(yq -o json -I0 '.spec.sources[0].helm.valuesObject
      | with_entries(select(.key | test("^(installation|stores|backup|components|gitea|giteaAdmin|registry|registryToken|copies|substrate|codeIndex|platformTokens)$"))) | sort_keys(..)' \
    "$reg/components/infrared.yaml")"
  [ "$got" = "$want" ] && ok "$variant: infrared Application carries the install's settings: $got" \
    || bad "$variant: infrared Application carries $got, want $want"

  # The infrared Application: the chart first, with the org's values file from
  # this repo ($values) under the template's own valuesObject.
  app="$reg/components/infrared.yaml"
  if [ "$(yq -r '.spec.sources | length' "$app")" = 2 ] && [ "$(yq -r '.spec.source' "$app")" = null ] \
    && [ "$(yq -r '.spec.sources[0].chart' "$app")" = infrared ] \
    && [ "$(yq -r '.spec.sources[0].helm.valueFiles | join(",")' "$app")" = "\$values/registry/clusters/$cluster/values/infrared.yaml" ] \
    && [ "$(yq -r '.spec.sources[0].helm.ignoreMissingValueFiles' "$app")" = true ] \
    && [ "$(yq -r '.spec.sources[1].ref' "$app")" = values ] \
    && [ "$(yq -r '.spec.sources[1].repoURL' "$app")" = "$(yq -r '.spec.source.repoURL' "$reg/registry.yaml")" ] \
    && [ "$(yq -r '.spec.sources[1].targetRevision' "$app")" = "$(yq -r '.spec.source.targetRevision' "$reg/registry.yaml")" ]; then
    ok "$variant: infrared Application reads the org's values/infrared.yaml"
  else
    bad "$variant: infrared Application lacks the chart source or the org's \$values file"
  fi
  # The operator keeps the higher chart pin across a template bump by reading
  # the first targetRevision that starts with a digit (keepHigherPin).
  pin="$(sed -n -E 's/^[[:space:]]*targetRevision:[[:space:]]*"?([0-9][^"[:space:]]*)"?[[:space:]]*$/\1/p' "$app" | head -n 1)"
  [ -n "$pin" ] && [ "$pin" = "$(yq -r '.spec.sources[0].targetRevision' "$app")" ] \
    && ok "$variant: the operator reads the chart pin ($pin)" || bad "$variant: the operator would read pin '$pin', not the chart's"
  # Hydration overlays the template and never deletes, so the org's values
  # file survives only while the template renders nothing beside it.
  [ ! -e "$reg/values" ] && ok "$variant: nothing rendered into the org's values/" || bad "$variant: the template renders into registry/clusters/$cluster/values/"
  [ "$(yq -N -r 'select(.metadata.name == "infrared") | .spec.sourceRepos[]' "$out/components/appprojects/appprojects.yaml" \
      | grep -cxF "$(yq -r '.spec.sources[1].repoURL' "$app")")" = 1 ] \
    && ok "$variant: AppProject infrared allows the \$values repo" || bad "$variant: AppProject infrared does not allow the \$values repo"
  # The chart's cluster-wide kinds, and no others: its admission policy and binding for
  # runner.roleImages (infrared-docs-internal ADR 0127) among them.
  kinds="$(yq -N -r 'select(.metadata.name == "infrared") | .spec.clusterResourceWhitelist[] | .group + "/" + .kind' \
    "$out/components/appprojects/appprojects.yaml" | LC_ALL=C sort | tr '\n' ' ')"
  [ "$kinds" = "/Namespace admissionregistration.k8s.io/ValidatingAdmissionPolicy admissionregistration.k8s.io/ValidatingAdmissionPolicyBinding apiextensions.k8s.io/CustomResourceDefinition rbac.authorization.k8s.io/ClusterRole rbac.authorization.k8s.io/ClusterRoleBinding " ] \
    && ok "$variant: AppProject infrared allows the chart's cluster-wide kinds, its role images' admission policy among them" \
    || bad "$variant: AppProject infrared allows the cluster-wide kinds '$kinds', not the chart's"

  # Kustomize builds (a component that renders to comments only is skipped).
  mkdir -p "$work/$variant-built"
  for k in "$out"/components/*/kustomization.yaml; do
    d="$(dirname "$k")"; name="$(basename "$d")"
    holds_objects "$k" || continue
    if kubectl kustomize "$d" > "$work/$variant-built/$name.yaml"; then :; else bad "$variant: kustomize build components/$name"; fi
  done

  # Order (the edge race of a first install). On a fresh cluster
  # every Application syncs at once, so a component that needs another one's
  # webhook or store waits for it in a PreSync hook, and an object such a
  # webhook admits has a sync wave of its own: a refused apply then fails the
  # sync, which Argo CD retries, instead of leaving it waiting for ever on the
  # health of what depended on that object.
  for b in "$work/$variant-built"/*.yaml; do
    name="$(basename "$b" .yaml)"
    shared="$(yq -N -r 'select(.metadata.annotations["argocd.argoproj.io/hook"] == null)
        | (.metadata.annotations["argocd.argoproj.io/sync-wave"] // "0") + " " + (.apiVersion | sub("/.*", "")) + "/" + .kind' "$b" \
      | sort -u | awk '
        $2 ~ /^(external-secrets\.io|cert-manager\.io|postgresql\.cnpg\.io)\// { admitted[$1] = admitted[$1] " " $2 }
        { kinds[$1]++ }
        END { for (w in admitted) if (kinds[w] > 1) print "wave " w ":" admitted[w] }')"
    [ -z "$shared" ] || bad "$variant: components/$name: an object a webhook admits shares its wave with other kinds ($shared)"
    waits="$(sel "$b" 'select(.kind == "Job" and .metadata.annotations["argocd.argoproj.io/hook"] == "PreSync") | .spec.template.spec.containers[].env[]? | select(.name | test("^WAIT_")) | .value' | tr '\n' ' ')"
    for store in $(sel "$b" 'select(.kind == "ExternalSecret") | .spec.secretStoreRef | select(.kind == "ClusterSecretStore") | .name' | sort -u); do
      # A store the component makes itself is applied by the same sync, which a
      # PreSync wait would never see: its ExternalSecrets come in a later wave.
      made="$(sel "$b" "select(.kind == \"ClusterSecretStore\" and .metadata.name == \"$store\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] // \"0\"")"
      if [ -n "$made" ]; then
        early="$(sel "$b" "select(.kind == \"ExternalSecret\" and .spec.secretStoreRef.name == \"$store\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] // \"0\"" \
          | awk -v w="$made" '$1 + 0 <= w + 0')"
        [ -z "$early" ] || bad "$variant: components/$name copies through $store, which it makes, in a wave not after the store's"
      else
        grep -qw -- "$store" <<<"$waits" || bad "$variant: components/$name copies through $store but does not wait for it"
      fi
    done
    if [ -n "$(sel "$b" 'select(.apiVersion | test("^cert-manager\\.io/")) | .kind')" ]; then
      grep -qw -- cert-manager/cert-manager-webhook <<<"$waits" || bad "$variant: components/$name asks cert-manager without waiting for its webhook"
    fi
    if [ -n "$(sel "$b" 'select(.kind == "ClusterSecretStore") | .kind')" ]; then
      grep -qw -- external-secrets/external-secrets-webhook <<<"$waits" || bad "$variant: components/$name makes a store without waiting for External Secrets' webhook"
    fi
    if [ -n "$(sel "$b" 'select(.apiVersion | test("^postgresql\\.cnpg\\.io/")) | .kind')" ]; then
      grep -qw -- cnpg-system/cnpg-webhook-service <<<"$waits" || bad "$variant: components/$name applies CloudNativePG objects without waiting for its webhook"
    fi
  done

  # builds: all of it with a build registry, none of it without.
  if [ -n "$registry" ]; then
    app="$reg/components/builds.yaml"
    [ "$(yq -N -r '.metadata.name' "$app")" = builds ] && [ "$(yq -N -r '.metadata.annotations["argocd.argoproj.io/sync-wave"]' "$app")" = 26 ] \
      && [ "$(yq -N -r '.spec.source.path' "$app")" = components/builds ] \
      && ok "$variant: builds Application (wave 26)" || bad "$variant: builds Application missing or wrong"
    b="$work/$variant-built/builds.yaml"
    if [ -s "$b" ]; then
      has() { [ -n "$(yq -N -r "select(.kind == \"$1\" and .metadata.name == \"$2\") | .metadata.name" "$b")" ]; }
      # ECR's login job only for ECR; the GitHub App's token job only for
      # GitHub. On Gitea kpack clones with builds/gitea-git, which the operator
      # writes, so nothing of GitHub's is rendered.
      wants="Namespace/builds ClusterStore/paketo ClusterStack/noble ClusterLifecycle/buildpacks-lifecycle ClusterBuilder/infrared-builder"
      # The builder runs upstream's lifecycle, pinned, never kpack's
      # default-lifecycle (0.21.14, built with Go 1.26.5), whose launcher every
      # image would carry.
      [ "$(sel "$b" 'select(.kind == "ClusterBuilder") | .spec.lifecycle.kind + "/" + .spec.lifecycle.name')" = ClusterLifecycle/buildpacks-lifecycle ] \
        && [[ "$(sel "$b" 'select(.kind == "ClusterLifecycle") | .spec.image')" =~ ^docker\.io/buildpacksio/lifecycle:[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64}$ ]] \
        && ok "$variant: the builder names the pinned lifecycle buildpacks-lifecycle" \
        || bad "$variant: the builder does not name ClusterLifecycle buildpacks-lifecycle pinned by tag and digest"
      if [ -n "$zot_addr" ]; then
        # The registry inside the cluster: the builder is pushed as platform,
        # with kpack/infrared-builder, once Zot and the credential are there.
        wants="$wants ServiceAccount/infrared-builder Job/registry-wait"
      else
        wants="$wants ServiceAccount/builder"
        case "$registry" in *.dkr.ecr.*) wants="$wants Namespace/build-credentials CronJob/ecr-login Job/ecr-login-bootstrap" ;; esac
      fi
      source_secret=github-git
      if [ "$forge" = gitea ]; then
        source_secret=gitea-git
        [ -z "$(sel "$b" 'select(.metadata.name | test("github")) | .kind + "/" + .metadata.name')" ] \
          || bad "$variant: GitHub's token job or its scripts rendered for Gitea"
      else
        wants="$wants CronJob/github-token Job/github-token-bootstrap Role/builds-github-token"
        [ "$(yq -N -r 'select(.kind == "Role" and .metadata.name == "builds-github-token") | .metadata.namespace' "$b")" = ir-org-demo-org ] \
          || bad "$variant: github App Role is not in ir-org-demo-org"
      fi
      for want in $wants; do
        has "${want%%/*}" "${want#*/}" || bad "$variant: builds lacks $want"
      done
      if [ -n "$zot_addr" ]; then
        sa='select(.kind == "ServiceAccount" and .metadata.name == "infrared-builder")'
        rw='select(.kind == "Job" and .metadata.name == "registry-wait")'
        rw_env() { sel "$b" "$rw | .spec.template.spec.containers[0].env[] | select(.name == \"$1\") | .value"; }
        want_wait=""
        [ "$stores" = true ] && want_wait=registry/zot
        [ "$(sel "$b" "$sa | .metadata.namespace + \" \" + (.secrets | map(.name) | join(\",\")) + \" \" + (.imagePullSecrets | map(.name) | join(\",\"))")" \
            = "kpack registry-push registry-push" ] \
          && [ "$(sel "$b" 'select(.kind == "ClusterBuilder") | .spec.tag + " " + .spec.serviceAccountRef.namespace + "/" + .spec.serviceAccountRef.name')" \
            = "$zot_addr/platform/kpack-builder kpack/infrared-builder" ] \
          && [ -z "$(sel "$b" 'select((.kind == "ServiceAccount" and .metadata.name == "builder") or (.metadata.name | test("ecr-login|build-credentials"))) | .kind')" ] \
          && [ "$(sel "$b" "$rw | .metadata.annotations[\"argocd.argoproj.io/hook\"] + \" \" + .metadata.annotations[\"argocd.argoproj.io/sync-wave\"]")" = "Sync -1" ] \
          && [ "$(rw_env WAIT_SECRETS)" = kpack/registry-push ] && [ "$(rw_env WAIT_SERVICES)" = "$want_wait" ] \
          && [ "$(line "$b" 'select(.kind == "Role" and .metadata.name == "builds-registry-wait") | .metadata.namespace + " " + (.rules[0].resourceNames | join(","))')" = "kpack registry-push" ] \
          && ok "$variant: the builder is pushed to $zot_addr/platform/kpack-builder as platform (kpack/infrared-builder), after Zot${want_wait:+ answers} and kpack/registry-push" \
          || bad "$variant: builds to the registry inside the cluster are wrong"
      else
        [ "$(line "$b" 'select(.kind == "ServiceAccount" and .metadata.name == "builder") | .secrets[].name')" = "registry-push $source_secret" ] \
          || bad "$variant: ServiceAccount builder does not list registry-push and $source_secret"
        [ "$(yq -N -r 'select(.kind == "ClusterBuilder") | .spec.tag' "$b")" = "$registry/kpack-builder" ] \
          || bad "$variant: ClusterBuilder tag is not $registry/kpack-builder"
      fi
      [ "$(yq -N -r 'select(.kind == "Namespace" and .metadata.name == "builds") | .metadata.labels["pod-security.kubernetes.io/enforce"]' "$b")" = restricted ] \
        || bad "$variant: namespace builds is not restricted"
      if grep -nE '\| *kubectl apply' "$b" | grep -v -- '--server-side' | grep -q .; then bad "$variant: a client-side kubectl apply in builds"; fi
      # The last group builds files and a start command with no language
      # (procfile alone), after every language's group.
      [ "$(sel "$b" 'select(.kind == "ClusterBuilder") | .spec.order | map(.group | map(.id) | join("+")) | join(" ")')" \
          = "paketo-buildpacks/ca-certificates+paketo-buildpacks/node-engine+paketo-buildpacks/npm-install+paketo-buildpacks/node-run-script+paketo-buildpacks/go-dist+paketo-buildpacks/git+paketo-buildpacks/go-mod-vendor+paketo-buildpacks/go-build+paketo-buildpacks/procfile+paketo-buildpacks/environment-variables+paketo-buildpacks/image-labels paketo-buildpacks/go paketo-buildpacks/web-servers paketo-buildpacks/nodejs paketo-buildpacks/python paketo-buildpacks/ruby paketo-buildpacks/java paketo-buildpacks/dotnet-core paketo-buildpacks/procfile" ] \
        && ok "$variant: the builder's groups end with procfile alone" \
        || bad "$variant: the builder's groups are not Go with a UI, go, web-servers, nodejs, python, ruby, java, dotnet-core, then procfile alone"
      ok "$variant: builds component complete, kpack clones with $source_secret"
    else
      bad "$variant: components/builds built nothing"
    fi
  else
    left="$(for f in "$reg/components/builds.yaml" $(find "$out/components/builds" -name '*.yaml'); do holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: no build registry, no builds objects" || bad "$variant: builds objects rendered without a build registry: $left"
    [ ! -e "$work/$variant-built/builds.yaml" ] || bad "$variant: components/builds was built without a build registry"
  fi

  # The edge: all of it with Edge gateway, none of it without.
  edge_files="$(printf '%s\n' "$reg/components/envoy-gateway.yaml" "$reg/components/origin-ca-issuer.yaml" \
    "$reg/components/platform-tokens.yaml" "$reg/components/external-dns.yaml" "$reg/components/external-dns-domain.yaml" \
    "$reg/components/edge.yaml"
    find "$out/components/edge" "$out/components/external-dns" "$out/components/external-dns-domain" \
      "$out/components/platform-tokens" -name '*.yaml')"
  if [ "$edge" = gateway ]; then
    edge_apps="envoy-gateway:11 origin-ca-issuer:11 platform-tokens:11 external-dns:12 edge:13"
    [ "$inside" = true ] && edge_apps="envoy-gateway:11 platform-tokens:11 edge:13"
    for a in $edge_apps; do
      name="${a%%:*}" f="$reg/components/${a%%:*}.yaml"
      [ "$(sel "$f" '.metadata.name')" = "$name" ] && [ "$(sel "$f" '.metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "${a#*:}" ] \
        && [ "$(sel "$f" '.spec.project')" = platform ] \
        && ok "$variant: $name Application (wave ${a#*:})" || bad "$variant: $name Application missing or wrong"
    done
    if [ "$inside" = true ]; then
      # Behind the tunnel, or with the edge private (ADR 0100), nothing writes
      # DNS or asks Cloudflare's Origin CA, so neither Application nor its
      # components hold an object.
      left="$(for f in "$reg/components/origin-ca-issuer.yaml" "$reg/components/external-dns.yaml" "$reg/components/external-dns-domain.yaml" \
          $(find "$out/components/external-dns" "$out/components/external-dns-domain" -name '*.yaml'); do holds_objects "$f" && echo "$f"; done || true)"
      [ -z "$left" ] && [ ! -e "$work/$variant-built/external-dns.yaml" ] && [ ! -e "$work/$variant-built/external-dns-domain.yaml" ] \
        && ok "$variant: $inside_said no origin issuer, external-dns or external-dns-domain, nor their components" \
        || bad "$variant: $inside_said these still hold objects: $left"
    fi
    f="$reg/components/envoy-gateway.yaml"
    # The Gateway API CRDs: k3s on Linode brings them, so the chart leaves them out there; elsewhere (GKE) the chart installs them.
    if [ "$cloud" = linode ]; then gw_crds=false; else gw_crds=true; fi
    [ "$(sel "$f" '.spec.sources[] | select(.chart == "gateway-crds-helm") | .helm.valuesObject.crds.gatewayAPI.enabled')" = "$gw_crds" ] \
      && [ "$(sel "$f" '.spec.sources[] | select(.chart == "gateway-helm") | .helm.valuesObject.crds.enabled')" = false ] \
      && ok "$variant: Envoy Gateway's CRD chart installs the Gateway API CRDs: $gw_crds (cloud '$cloud'); gateway-helm's subchart off" \
      || bad "$variant: Envoy Gateway's Gateway API CRDs are not $gw_crds for cloud '$cloud', or gateway-helm's CRD subchart is on"
    e="$work/$variant-built/edge.yaml" t="$work/$variant-built/platform-tokens.yaml" x="$work/$variant-built/external-dns.yaml"
    dns="$reg/components/external-dns.yaml"
    if [ "$inside" = true ]; then
      # Behind the tunnel, or with the edge private: Envoy on no node's ports,
      # behind a ClusterIP.
      [ "$(sel "$e" 'select(.kind == "EnvoyProxy") | .spec.provider.kubernetes.envoyService | .name + " " + .type + " " + (.externalTrafficPolicy // "none")')" = "edge ClusterIP none" ] \
        && [ "$(sel "$e" 'select(.kind == "EnvoyProxy") | .spec.provider.kubernetes.envoyDaemonSet.patch // "none"')" = none ] \
        && ! grep -q hostPort "$e" \
        && [ "$(sel "$e" 'select(.kind == "GatewayClass") | .spec.parametersRef.name')" = "$(sel "$e" 'select(.kind == "EnvoyProxy") | .metadata.name')" ] \
        && ok "$variant: $inside_said Envoy binds no node's port, behind the ClusterIP Service edge" \
        || bad "$variant: $inside_said Envoy binds a host port, or its Service is not the ClusterIP edge"
    else
    # Envoy on each node's own ports, behind a NodePort Service.
    [ "$(sel "$e" 'select(.kind == "EnvoyProxy") | .spec.provider.kubernetes.envoyService.type')" = NodePort ] \
      && [ "$(sel "$e" 'select(.kind == "EnvoyProxy") | .spec.provider.kubernetes.envoyService.externalTrafficPolicy')" = Local ] \
      && [ "$(line "$e" 'select(.kind == "EnvoyProxy") | .spec.provider.kubernetes.envoyDaemonSet.patch.value.spec.template.spec.containers[] | select(.name == "envoy") | .ports[] | (.hostPort | tostring) + ":" + (.containerPort | tostring)')" = "80:10080 443:10443" ] \
      && [ "$(sel "$e" 'select(.kind == "GatewayClass") | .spec.parametersRef.name')" = "$(sel "$e" 'select(.kind == "EnvoyProxy") | .metadata.name')" ] \
      && [ "$(sel "$e" 'select(.kind == "EnvoyProxy") | .spec.provider.kubernetes.envoyService.name')" = edge ] \
      && ok "$variant: Envoy answers on each node's ports 80 and 443, no load balancer, behind the Service edge" || bad "$variant: the Envoy fleet is not on host ports behind a NodePort Service"
    fi
    # One Gateway: the platform domain's wildcard for zones, Infrared's own
    # name apart, unless the private sign-in keeps it off the edge (ADR 0090).
    want_listeners="http=*.$domain https=*.$domain infrared-http=$ihost infrared-https=$ihost http-any=" want_ins=infrared
    [ -n "$ihost" ] || want_listeners="http=*.$domain https=*.$domain http-any=" want_ins=""
    [ "$(line "$e" 'select(.kind == "Gateway") | .spec.listeners[] | .name + "=" + .hostname')" = "$want_listeners" ] \
      && [ "$(sel "$e" 'select(.kind == "Gateway") | .spec.listeners[] | select(.name == "http-any") | .protocol + ":" + (.port | tostring) + ":" + .allowedRoutes.namespaces.from')" = HTTP:80:Same ] \
      && [ "$(sel "$e" 'select(.kind == "Gateway") | .spec.allowedListeners.namespaces.from')" = Same ] \
      && [ "$(sel "$e" 'select(.kind == "Gateway") | .spec.listeners[] | select(.name == "https") | .allowedRoutes.namespaces.selector.matchExpressions[0].key')" = infrared.darkshift.io/zone ] \
      && [ "$(sel "$e" 'select(.kind == "Gateway") | .spec.listeners[] | select(.name == "infrared-https") | .allowedRoutes.namespaces.selector.matchLabels["kubernetes.io/metadata.name"]')" = "$want_ins" ] \
      && ok "$variant: Gateway edge serves *.$domain${ihost:+ and $ihost}, plain HTTP for any name, and ListenerSets from its own namespace" || bad "$variant: Gateway edge listeners are wrong"
    # external-dns's target (ADR 0090): the tunnel's, beside the nodes' own
    # ports with publish; on no other Gateway.
    # Under both prefixes: external-dns v0.24.0 reads only the stable one by
    # default, older releases only the alpha one.
    target="$(sel "$e" 'select(.kind == "Gateway") | .metadata.annotations["external-dns.alpha.kubernetes.io/target"] // ""')"
    stable="$(sel "$e" 'select(.kind == "Gateway") | .metadata.annotations["external-dns.kubernetes.io/target"] // ""')"
    if [ "$beside" = true ] && [ "$publish" = true ]; then
      [ "$target" = "$tunnel_id.cfargotunnel.com" ] && [ "$stable" = "$target" ] \
        && ok "$variant: the Gateway edge names the tunnel, $target, as external-dns's target under both prefixes" \
        || bad "$variant: the Gateway edge's external-dns target is '$target' (alpha) and '$stable' (stable), want $tunnel_id.cfargotunnel.com under both"
    else
      [ -z "$target$stable" ] && ok "$variant: the Gateway edge names no external-dns target" || bad "$variant: the Gateway edge names an external-dns target, $target$stable"
    fi
    # The edge's tokens, issuers and certificates. On the one token: one
    # certificate, edge (Secret edge-tls), for *.<domain> and Infrared's name
    # unless the wildcard covers it (one label under the domain), on every
    # HTTPS listener. On the platform domain's own token (ADR 0063): edge-domain
    # (edge-domain-tls) for *.<domain> alone, from cloudflare-origin-domain on
    # a copy of that token, for the zones' listener https, and edge for
    # Infrared's name alone, on cloudflare-api-token, for infrared-https.
    covered=false label="${host%."$domain"}"
    if [ "$label" != "$host" ] && [ "${label#*.}" = "$label" ]; then covered=true; fi
    certs="$(sorted "$e" 'select(.kind == "Certificate") | .metadata.name + "=" + ((.spec.dnsNames // []) | join(",")) + "@" + .spec.issuerRef.kind + "/" + .spec.issuerRef.name + ">" + .spec.secretName')"
    refs="$(sorted "$e" 'select(.kind == "Gateway") | .spec.listeners[] | select(.tls) | .name + ">" + (.tls.certificateRefs | map(.name) | join(","))')"
    issuers="$(sorted "$e" 'select(.kind == "OriginIssuer") | .metadata.name + "<" + .spec.auth.tokenRef.name + "/" + .spec.auth.tokenRef.key')"
    tokens="$(sorted "$e" 'select(.kind == "ExternalSecret") | .metadata.name + "<" + .spec.secretStoreRef.kind + "/" + .spec.secretStoreRef.name + ":" + .spec.data[0].remoteRef.key + "/" + .spec.data[0].remoteRef.property + ">" + .spec.target.name + "/" + .spec.data[0].secretKey')"
    store_copy="ClusterSecretStore/infrared-platform:infrared-platform-tokens"
    # Infrared's own name on the certificate and its listener, unless the
    # private sign-in keeps it off the edge (ADR 0090).
    host_ref=""
    [ -n "$ihost" ] && host_ref="infrared-https>edge-tls"
    if [ "$inside" = true ]; then
      # Behind the tunnel (ADR 0064): one certificate, edge, from the cluster's
      # own authority edge-ca, on every HTTPS listener; no OriginIssuer, and
      # the one copy is the tunnel's credentials. The domain's own token, when
      # the Installation names one, is not read. With the edge private (ADR
      # 0100) the same, and no copy at all.
      names="*.$domain"
      [ "$covered" = true ] || [ -z "$ihost" ] || names="$names,$ihost"
      want_certs="edge-ca=@Issuer/edge-self-signed>edge-ca edge=$names@Issuer/edge-ca>edge-tls"
      want_refs="https>edge-tls $host_ref"
      want_issuers=""
      if [ "$tunnel" = true ]; then
        want_tokens="cloudflared-credentials<$store_copy/${tunnel_key:-cloudflare-tunnel-credentials}>cloudflared-credentials/credentials.json"
        what="one certificate for $names from the cluster's own authority on every HTTPS listener, no origin issuer, the tunnel's credentials the one copy"
      else
        want_tokens=""
        what="with the edge private one certificate for $names from the cluster's own authority on every HTTPS listener, no origin issuer, no copy of any token"
      fi
    elif [ "$split" = true ]; then
      # With the private sign-in, no certificate edge: Infrared's name was its one name.
      want_certs="edge-domain=*.$domain@OriginIssuer/cloudflare-origin-domain>edge-domain-tls"
      [ -n "$ihost" ] && want_certs="$want_certs edge=$ihost@OriginIssuer/cloudflare-origin>edge-tls"
      want_refs="https>edge-domain-tls $host_ref"
      want_issuers="cloudflare-origin-domain<cloudflare-domain-api-token/api-token cloudflare-origin<cloudflare-api-token/api-token"
      want_tokens="cloudflare-api-token<$store_copy/cloudflare-api-token>cloudflare-api-token/api-token cloudflare-domain-api-token<$store_copy/$token_key>cloudflare-domain-api-token/api-token"
      what="the zones' certificate edge-domain for *.$domain on the domain's own token${ihost:+, and edge for $ihost alone on cloudflare-api-token}"
    else
      names="*.$domain"
      [ "$covered" = true ] || [ -z "$ihost" ] || names="$names,$ihost"
      want_certs="edge=$names@OriginIssuer/cloudflare-origin>edge-tls"
      want_refs="https>edge-tls $host_ref"
      want_issuers="cloudflare-origin<cloudflare-api-token/api-token"
      want_tokens="cloudflare-api-token<$store_copy/cloudflare-api-token>cloudflare-api-token/api-token"
      what="one origin certificate for $names on every HTTPS listener, one issuer, one token"
    fi
    # Beside the nodes' own ports (ADR 0090), the tunnel's credentials are a
    # second copy, beside the tokens.
    [ "$beside" = true ] && want_tokens="$want_tokens cloudflared-credentials<$store_copy/${tunnel_key:-cloudflare-tunnel-credentials}>cloudflared-credentials/credentials.json" \
      && what="$what; cloudflared's credentials beside them"
    want_certs="$(words "$want_certs")" want_refs="$(words "$want_refs")"
    want_issuers="$(words "$want_issuers")" want_tokens="$(words "$want_tokens")"
    [ "$certs" = "$want_certs" ] && [ "$refs" = "$want_refs" ] && [ "$issuers" = "$want_issuers" ] && [ "$tokens" = "$want_tokens" ] \
      && ok "$variant: $what" \
      || bad "$variant: the edge's certificates, listeners, issuers or tokens are wrong: '$certs' '$refs' '$issuers' '$tokens'; want '$want_certs' '$want_refs' '$want_issuers' '$want_tokens'"
    if [ "$inside" = true ]; then
      # The authority: self-signed, ten years, renewed on one key, so what it
      # signed before a renewal verifies after it; the CA Issuer on its Secret.
      [ "$(sorted "$e" 'select(.kind == "Issuer" and .metadata.name != "letsencrypt-http") | .metadata.name + ":" + (.spec | keys | join(",")) + "<" + (.spec.ca.secretName // "")')" \
          = "$(words "edge-ca:ca<edge-ca edge-self-signed:selfSigned<")" ] \
        && [ "$(sel "$e" 'select(.kind == "Certificate" and .metadata.name == "edge-ca") | (.spec.isCA | tostring) + " " + .spec.privateKey.rotationPolicy + " " + .spec.duration')" \
          = "true Never 87600h0m0s" ] \
        && ok "$variant: the edge's authority edge-ca, self-signed, ten years on one key, with the CA Issuer edge-ca on its Secret" \
        || bad "$variant: the edge's certificate authority is wrong"
    fi
    # The token's copy, the issuer and the certificate, each in a wave of its
    # own, before the Envoy fleet and the Gateway that need them.
    # One wave for every object of a kind: a second token, issuer or
    # certificate takes the first one's.
    if [ "$tunnel" = true ]; then
      # Behind the tunnel: the credentials' copy, the self-signed issuer, the
      # authority, its issuer and the certificate, each in a wave of its own,
      # before the Envoy fleet and the Gateway; cloudflared after them, its
      # config and disruption budget beside it; and with custom hostnames Let's
      # Encrypt's issuer after cloudflared, which never waits for it.
      wave() { sel "$e" "select(.kind == \"$1\" and .metadata.name == \"$2\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] // \"0\""; }
      order="$(wave ExternalSecret cloudflared-credentials) $(wave Issuer edge-self-signed) $(wave Certificate edge-ca) $(wave Issuer edge-ca)"
      order="$order $(wave Certificate edge) $(wave EnvoyProxy edge) $(wave GatewayClass edge) $(wave Gateway edge) $(wave Deployment cloudflared)"
      want_n=9 acme=""
      if [ "$custom" = true ]; then order="$order $(wave Issuer letsencrypt-http)" want_n=10 acme=" < letsencrypt-http"; fi
      awk -v n="$want_n" '{ for (i = 2; i <= NF; i++) if ($i + 0 <= $(i - 1) + 0) exit 1; exit NF != n }' <<<"$order" \
        && [ "$(wave ConfigMap cloudflared) $(wave PodDisruptionBudget cloudflared)" = "$(wave Deployment cloudflared) $(wave Deployment cloudflared)" ] \
        && ok "$variant: behind the tunnel the credentials, the authority, its issuer and the certificate come before the Gateway, cloudflared after it (waves $order)" \
        || bad "$variant: the tunnel's waves are not credentials < self-signed issuer < authority < its issuer < certificate < EnvoyProxy < GatewayClass < Gateway < cloudflared$acme: $order"
    elif [ "$edge_private" = true ]; then
      # With the edge private (ADR 0100): the self-signed issuer, the authority,
      # its issuer and the certificate, each in a wave of its own, before the
      # Envoy fleet and the Gateway; nothing after them.
      wave() { sel "$e" "select(.kind == \"$1\" and .metadata.name == \"$2\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] // \"0\""; }
      order="$(wave Issuer edge-self-signed) $(wave Certificate edge-ca) $(wave Issuer edge-ca) $(wave Certificate edge)"
      order="$order $(wave EnvoyProxy edge) $(wave GatewayClass edge) $(wave Gateway edge)"
      awk '{ for (i = 2; i <= NF; i++) if ($i + 0 <= $(i - 1) + 0) exit 1; exit NF != 7 }' <<<"$order" \
        && ok "$variant: with the edge private the authority, its issuer and the certificate come before the Gateway (waves $order)" \
        || bad "$variant: the private edge's waves are not self-signed issuer < authority < its issuer < certificate < EnvoyProxy < GatewayClass < Gateway: $order"
    else
    order="$(for k in ExternalSecret OriginIssuer Certificate EnvoyProxy GatewayClass Gateway; do
        sel "$e" "select(.kind == \"$k\" and .metadata.name != \"cloudflared-credentials\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] // \"0\"" | sort -u; done | tr '\n' ' ')"
    awk '{ for (i = 2; i <= NF; i++) if ($i + 0 <= $(i - 1) + 0) exit 1; exit NF != 6 }' <<<"$order" \
      && ok "$variant: the edge applies its token, issuer and certificate before the Gateway (waves $order)" \
      || bad "$variant: the edge's waves are not token < issuer < certificate < EnvoyProxy < GatewayClass < Gateway: $order"
    if [ "$beside" = true ]; then
      # Beside the nodes' own ports (ADR 0090): cloudflared's credentials
      # before the edge's token, cloudflared after the Gateway and, with
      # custom hostnames, after Let's Encrypt's issuer, which keeps its wave
      # alone; its config and disruption budget beside it.
      wave() { sel "$e" "select(.kind == \"$1\" and .metadata.name == \"$2\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] // \"0\""; }
      order="$(wave ExternalSecret cloudflared-credentials) $(wave ExternalSecret cloudflare-api-token) $(wave Gateway edge)"
      want_n=4 acme=""
      if [ "$custom" = true ]; then order="$order $(wave Issuer letsencrypt-http)" want_n=5 acme=" < letsencrypt-http"; fi
      order="$order $(wave Deployment cloudflared)"
      awk -v n="$want_n" '{ for (i = 2; i <= NF; i++) if ($i + 0 <= $(i - 1) + 0) exit 1; exit NF != n }' <<<"$order" \
        && [ "$(wave ConfigMap cloudflared) $(wave PodDisruptionBudget cloudflared)" = "$(wave Deployment cloudflared) $(wave Deployment cloudflared)" ] \
        && ok "$variant: beside the nodes' ports cloudflared's credentials come first and cloudflared last (waves $order)" \
        || bad "$variant: beside the nodes' ports the waves are not credentials < token < Gateway$acme < cloudflared: $order"
    fi
    fi
    # Custom hostnames: Let's Encrypt over HTTP-01 on http-any, through cert-manager's Gateway API support.
    cm="$reg/components/cert-manager.yaml"
    if [ "$custom" = true ]; then
      [ "$(sel "$e" 'select(.kind == "Issuer" and .metadata.name == "letsencrypt-http") | .metadata.name + " " + .spec.acme.email + " " + .spec.acme.server')" \
          = "letsencrypt-http alerts@example.com https://acme-v02.api.letsencrypt.org/directory" ] \
        && [ "$(line "$e" 'select(.kind == "Issuer" and .metadata.name == "letsencrypt-http") | .spec.acme.solvers[0].http01.gatewayHTTPRoute.parentRefs[] | .kind + "/" + .namespace + "/" + .name + "/" + .sectionName')" \
          = "Gateway/envoy-gateway-system/edge/http-any" ] \
        && [ "$(sel "$cm" '.spec.source.helm.valuesObject.config.enableGatewayAPI')" = true ] \
        && [ "$(sel "$cm" '.spec.source.helm.valuesObject.config.apiVersion + " " + .spec.source.helm.valuesObject.config.kind')" \
          = "controller.config.cert-manager.io/v1alpha1 ControllerConfiguration" ] \
        && ok "$variant: custom hostnames' origin certificates from Let's Encrypt over HTTP-01 on http-any" || bad "$variant: the custom hostnames' issuer is wrong"
    else
      [ -z "$(sel "$e" 'select(.kind == "Issuer" and .metadata.name == "letsencrypt-http") | .metadata.name')" ] && [ "$(sel "$cm" '.spec.source.helm.valuesObject.config // "none"')" = none ] \
        && ok "$variant: no custom hostnames, no Let's Encrypt issuer" || bad "$variant: a Let's Encrypt issuer without custom hostnames"
    fi
    # Without Infrared's name on the edge (ADR 0090): no parent infrared-http
    # and no route infrared.
    want_parents="http infrared-http http-any" want_route="infrared $ihost infrared:80" route_said="Infrared's route"
    [ -n "$ihost" ] || want_parents="http http-any" want_route="" route_said="no route for Infrared, whose name the edge keeps off"
    [ "$(line "$e" 'select(.metadata.name == "https-redirect") | .spec.parentRefs[].sectionName')" = "$want_parents" ] \
      && [ "$(line "$e" 'select(.metadata.name == "edge-name") | .spec.parentRefs[].sectionName + " " + .spec.hostnames[0] + " " + .spec.rules[0].filters[0].requestRedirect.scheme')" = "http edge.$domain https" ] \
      && [ "$(sel "$e" 'select(.metadata.name == "https-redirect") | .spec.rules[0].filters[0].requestRedirect.scheme')" = https ] \
      && [ "$(line "$e" 'select(.kind == "HTTPRoute" and .metadata.name == "infrared") | .metadata.namespace + " " + .spec.hostnames[0] + " " + .spec.rules[0].backendRefs[0].name + ":" + (.spec.rules[0].backendRefs[0].port | tostring)')" = "$want_route" ] \
      && ok "$variant: the redirect from port 80, the edge's own name edge.$domain, and $route_said" \
      || bad "$variant: the edge's routes are wrong"
    # The edge's proof (workspace TODO 473, F4; ADR 0066 D2): with
    # EdgeProofSecret, the infrared route's first rule takes the API's paths,
    # the ones the UI's nginx sends to the API and nothing else, through the
    # filter infrared-edge-proof, in wave -1 and pruned last, which stamps the
    # header from the Secret's key credential over any copy; no filter removes
    # it (a route's own removal runs after the injection); the rest goes to
    # the UI as before; the ClientTrafficPolicy edge strips a client's copy
    # before routing; and the edge waits for the filter's CRD. Without it,
    # none of them.
    proof_route="$(one_doc "$e" HTTPRoute infrared)"
    proof_filter="$(one_doc "$e" HTTPRouteFilter infrared-edge-proof)"
    proof_policy="$(one_doc "$e" ClientTrafficPolicy edge)"
    proof_waits="$(sel "$e" 'select(.kind == "Job" and .metadata.name == "edge-wait") | .spec.template.spec.containers[0].env[] | select(.name == "WAIT_CRDS") | .value')"
    if [ -n "$proof" ]; then
      [ "$(of "$proof_route" '.spec.rules[] | (([.matches[].path | .type + ":" + .value] | join(",")) + ">"
          + ([(.filters // [])[] | .type + ":" + (.extensionRef.group // "") + "/" + (.extensionRef.kind // "") + "/" + (.extensionRef.name // "")] | join(","))
          + ">" + ([.backendRefs[] | .group + "/" + .kind + "/" + .name + ":" + (.port | tostring) + "*" + (.weight | tostring)] | join(",")))' | tr '\n' ' ' | sed 's/ $//')" \
          = "PathPrefix:/api,Exact:/.well-known/oauth-authorization-server/api/v1/oidc,Exact:/.well-known/openid-configuration/api/v1/oidc>ExtensionRef:gateway.envoyproxy.io/HTTPRouteFilter/infrared-edge-proof>/Service/infrared:80*1 PathPrefix:/>>/Service/infrared:80*1" ] \
        && [ "$(of "$proof_route" '[.spec.rules[] | (.filters // [])[] | select(.type == "RequestHeaderModifier") | (.requestHeaderModifier.remove // [])[] | downcase | select(. == "x-infrared-edge-proof")] | length')" = 0 ] \
        && [ "$(of "$proof_filter" '.metadata.namespace + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"] + " " + .metadata.annotations["argocd.argoproj.io/sync-options"]
          + " " + .spec.credentialInjection.header + " " + (.spec.credentialInjection.overwrite | tostring)
          + " " + (.spec.credentialInjection.credential.valueRef | .group + "/" + .kind + "/" + .name + "/" + (.namespace // "-"))
          + " " + (.spec | keys | join(",")) + " " + (.spec.credentialInjection | keys | join(","))')" \
          = "infrared -1 PruneLast=true X-Infrared-Edge-Proof true /Secret/$proof/- credentialInjection credential,header,overwrite" ] \
        && grep -qw -- httproutefilters.gateway.envoyproxy.io <<<"$proof_waits" \
        && ok "$variant: the edge stamps its proof from $proof on the API's paths alone, and waits for the filter's kind" \
        || bad "$variant: the edge's proof is wrong: the route's rules, the filter infrared-edge-proof or the wait"
    else
      [ -z "$proof_filter" ] && { [ -z "$ihost" ] || [ "$(of "$proof_route" '.spec.rules | length')" = 1 ]; } \
        && ! grep -qw -- httproutefilters.gateway.envoyproxy.io <<<"$proof_waits" \
        && ok "$variant: no edge proof: no filter, one rule for Infrared" \
        || bad "$variant: without EdgeProofSecret the edge has a filter, a second rule or their wait"
    fi
    # The headers only Infrared sets on a visit: on every gateway edge the one
    # ClientTrafficPolicy, for the Gateway as a whole, in its wave 0, drops a
    # client's X-Infrared-Checked, and with the proof its X-Infrared-Edge-Proof,
    # before routing, and holds nothing else; the edge waits for its CRD.
    [ "$(of "$proof_policy" '.metadata.namespace + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"]
        + " " + ([.spec.targetRefs[] | .group + "/" + .kind + "/" + .name + "/" + (.sectionName // "-")] | join(","))
        + " " + (.spec | keys | join(",")) + " " + (.spec.headers | keys | join(",")) + " " + (.spec.headers.earlyRequestHeaders | keys | join(","))
        + " " + (.spec.headers.earlyRequestHeaders.remove | join(","))')" \
        = "envoy-gateway-system 0 gateway.networking.k8s.io/Gateway/edge/- headers,targetRefs earlyRequestHeaders remove X-Infrared-Checked${proof:+,X-Infrared-Edge-Proof}" ] \
      && [ "$(sel "$e" 'select(.kind == "ClientTrafficPolicy") | .metadata.name')" = edge ] \
      && grep -qw -- clienttrafficpolicies.gateway.envoyproxy.io <<<"$proof_waits" \
      && ok "$variant: the edge drops a client's own X-Infrared-Checked${proof:+ and X-Infrared-Edge-Proof} before routing" \
      || bad "$variant: the ClientTrafficPolicy edge, or the wait for its kind, is wrong"
    # How often one visitor may ask (VisitorLimit): the Gateway's policy with the
    # zones' figure, Infrared's own listener with its own, each beside the
    # request timeout, and Envoy counting before the sign-in check. Without
    # it, the Gateway's policy holds the timeout alone and there is no other.
    limits_got="$(jq -cS '{edge: (map(select(.kind == "BackendTrafficPolicy")) | map({key: .metadata.name, value: .spec}) | from_entries),
        order: (map(select(.kind == "EnvoyProxy"))[0].spec.filterOrder)}' <<<"$(yq -o json -I0 '.' "$e" | jq -cs 'map(select(. != null))')")"
    limits_want="$(jq -ncS --argjson limit "$limit" --arg ihost "$ihost" '
      def target(l): {group: "gateway.networking.k8s.io", kind: "Gateway", name: "edge"} + (if l == "" then {} else {sectionName: l} end);
      def policy(l; n): {targetRefs: [target(l)], timeout: {http: {requestTimeout: "0s"}}} + (if $limit == null then {} else {
        rateLimit: {local: {rules: [{
          clientSelectors: [{headers: ([{name: $limit.Header, type: "Distinct", invert: false}]
            + (if ($limit.Spare // "") == "" then [] else [{name: $limit.Header, type: "RegularExpression", value: $limit.Spare, invert: true}] end))}],
          limit: {requests: n, unit: "Minute"}, shadowMode: ($limit.Count // false), xRateLimitHeaders: "Off"}]}},
        responseOverride: [{
          match: {statusCodes: [{type: "Value", value: 429}], responseHeaders: [
            {name: "content-type", value: {type: "Exact", value: "text/plain"}},
            {name: "content-length", value: {type: "Exact", value: "18"}}]},
          response: {contentType: "text/plain; charset=utf-8", header: {set: [{name: "Retry-After", value: "60"}]},
            body: {type: "Inline", inline: "Too many requests. Try again in a minute."}}}]} end);
      {edge: ({edge: policy(""; $limit.Zones)}
          + (if $limit == null or $ihost == "" then {} else {"edge-infrared": policy("infrared-https"; $limit.Infrared)} end)),
        order: (if $limit == null then null else [{name: "envoy.filters.http.local_ratelimit", before: "envoy.filters.http.ext_authz"}] end)}')"
    limit_said="no limit on how often a visitor may ask"
    [ "$limit" = null ] || limit_said="one visitor may make $(jq -r '.Zones' <<<"$limit") requests a minute to a zone${ihost:+ and $(jq -r '.Infrared' <<<"$limit") to Infrared}, counted before the sign-in check"
    [ "$limits_got" = "$limits_want" ] \
      && ok "$variant: $limit_said" \
      || bad "$variant: the edge's BackendTrafficPolicies or Envoy's order of filters are $limits_got, want $limits_want"
    if [ "$tunnel" = true ]; then
      check_cloudflared "$e" "$variant" "$tunnel_id" "${tunnel_key:-cloudflare-tunnel-credentials}" "$ihost" "$domain" "$tunnel_hosts"
      # The wait: the CRDs the edge uses behind a tunnel, never the origin issuer's.
      waits="$(sel "$e" 'select(.kind == "Job" and .metadata.name == "edge-wait") | .spec.template.spec.containers[0].env[] | select(.name == "WAIT_CRDS") | .value')"
      grep -qw -- issuers.cert-manager.io <<<"$waits" && ! grep -q originissuers <<<"$waits" \
        && ok "$variant: behind the tunnel the edge waits for cert-manager's Issuer CRD, not the origin issuer's" \
        || bad "$variant: behind the tunnel the edge waits for '$waits'"
    elif [ "$edge_private" = true ]; then
      # With the edge private (ADR 0100): no cloudflared, and the tunnel's wait,
      # which asks for cert-manager's Issuer CRD, never the origin issuer's.
      waits="$(sel "$e" 'select(.kind == "Job" and .metadata.name == "edge-wait") | .spec.template.spec.containers[0].env[] | select(.name == "WAIT_CRDS") | .value')"
      [ -z "$(sel "$e" 'select(.metadata.name == "cloudflared" or .metadata.name == "cloudflared-credentials") | .kind')" ] \
        && [ "$(sel "$out/components/edge/kustomization.yaml" '.resources | contains(["tunnel.yaml"])')" = false ] \
        && grep -qw -- issuers.cert-manager.io <<<"$waits" && ! grep -q originissuers <<<"$waits" \
        && ok "$variant: with the edge private no cloudflared, and the edge waits for cert-manager's Issuer CRD, not the origin issuer's" \
        || bad "$variant: with the edge private cloudflared is there, or the edge waits for '$waits'"
    else
    # Beside the nodes' own ports (ADR 0090): cloudflared beside the edge.
    [ "$beside" = true ] && check_cloudflared "$e" "$variant" "$tunnel_id" "${tunnel_key:-cloudflare-tunnel-credentials}" "$ihost" "$domain" "$tunnel_hosts" beside
    # external-dns publishes the edge's labelled route only, as this cluster's owner.
    label="$(sel "$dns" '.spec.sources[0].helm.valuesObject.labelFilter')"
    [ "$(sel "$e" "select(.metadata.name == \"https-redirect\") | .metadata.labels[\"${label%%=*}\"]")" = "${label#*=}" ] \
      && [ "$(sel "$e" "select(.metadata.name == \"edge-name\") | .metadata.labels[\"${label%%=*}\"]")" = "${label#*=}" ] \
      && [ "$(sel "$dns" '.spec.sources[0].helm.valuesObject.txtOwnerId')" = "$cluster" ] \
      && [ "$(sel "$dns" '.spec.sources[0].helm.valuesObject.policy')" = sync ] \
      && [ "$(sel "$dns" '.spec.sources[0].helm.valuesObject.gatewayNamespace')" = "$(sel "$e" 'select(.kind == "Gateway") | .metadata.namespace')" ] \
      && [ "$(line "$dns" '.spec.sources[0].helm.valuesObject.extraArgs[]')" = "--gateway-name=$(sel "$e" 'select(.kind == "Gateway") | .metadata.name') --cloudflare-proxied --txt-wildcard-replacement=wildcard" ] \
      && [ "$(sel "$dns" '.spec.sources[0].helm.valuesObject.domainFilters // [] | length')" = 0 ] \
      && ok "$variant: external-dns publishes the edge's names, proxied, as owner $cluster" || bad "$variant: external-dns is not wired to the edge"
    # external-dns-domain (ADR 0063): on the platform domain's own token, the
    # same chart, version, values and sync as external-dns but for its release
    # name, its token's Secret and its second source; in the namespace
    # external-dns, which the store already admits (checked below), with no
    # object of the same name as external-dns's; its token copied from the key
    # the Installation names, at wave -1, after a wait for the store.
    dnsd="$reg/components/external-dns-domain.yaml" xd="$work/$variant-built/external-dns-domain.yaml"
    if [ "$split" = true ]; then
      same='{"chart": (.spec.sources[0] | del(.helm.releaseName) | del(.helm.valuesObject.env)), "sync": .spec.syncPolicy, "project": .spec.project, "server": .spec.destination.server}'
      [ "$(sel "$dnsd" '.metadata.name + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"] + " " + .metadata.labels["infrared.darkshift.io/layer"] + " " + .spec.destination.namespace + " " + .spec.sources[0].helm.releaseName + " " + .spec.sources[1].path')" \
          = "external-dns-domain 12 edge external-dns external-dns-domain components/external-dns-domain" ] \
        && [ "$(yq -o json -I0 "$same" "$dnsd")" = "$(yq -o json -I0 "$same" "$dns")" ] \
        && [ "$(sel "$dnsd" '.spec.sources[0].helm.valuesObject.env | length')" = 1 ] \
        && [ "$(sel "$dnsd" '.spec.sources[0].helm.valuesObject.env[] | select(.name == "CF_API_TOKEN") | .valueFrom.secretKeyRef.name + "/" + .valueFrom.secretKeyRef.key')" \
          = "$(sel "$xd" 'select(.kind == "ExternalSecret") | .spec.target.name + "/" + .spec.data[0].secretKey')" ] \
        && [ "$(sel "$xd" 'select(.kind == "ExternalSecret") | .metadata.name + " " + .metadata.namespace + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"] + " " + .spec.secretStoreRef.kind + "/" + .spec.secretStoreRef.name + " " + .spec.data[0].remoteRef.key + "/" + .spec.data[0].remoteRef.property')" \
          = "cloudflare-domain-api-token external-dns -1 ClusterSecretStore/infrared-platform infrared-platform-tokens/$token_key" ] \
        && [ -z "$(comm -12 <(sel "$xd" '.kind + "/" + .metadata.name' | grep -v '^/$' | sort) <(sel "$x" '.kind + "/" + .metadata.name' | grep -v '^/$' | sort))" ] \
        && [ -z "$(sel "$xd" 'select(.metadata.namespace != null and .metadata.namespace != "external-dns") | .kind')" ] \
        && ok "$variant: external-dns-domain publishes the platform domain's names on its own token ($token_key), beside external-dns in its namespace" \
        || bad "$variant: external-dns-domain is not external-dns on the platform domain's own token"
    else
      left="$(for f in "$dnsd" $(find "$out/components/external-dns-domain" -name '*.yaml'); do holds_objects "$f" && echo "$f"; done || true)"
      [ -z "$left" ] && [ ! -e "$xd" ] && ok "$variant: one Cloudflare token for every name, no external-dns-domain" \
        || bad "$variant: external-dns-domain rendered without the platform domain's own token: $left"
    fi
    fi
    # The platform's tokens: one store, one Secret, two namespaces, or behind
    # a tunnel or with the edge private one, the edge's; with Substrate and a
    # pull secret, that Secret too, for Substrate's namespaces.
    want_ns="external-dns envoy-gateway-system${backup:+ stores}"
    [ "$inside" = true ] && want_ns="envoy-gateway-system${backup:+ stores}"
    want_names="infrared-platform-tokens:get"
    if [ "$substrate" = true ] && [ -n "$pull_secret" ]; then
      want_ns="$want_ns podcertificate-controller-system ate-system ate-workers"
      want_names="$want_names $pull_secret:get"
    fi
    # The code index's record and credential, and its pull secret, for the
    # namespace code-index.
    [ "$code_index" = true ] && want_ns="$want_ns code-index"
    if [ "$ci_pull" = true ]; then
      grep -qw -- "$pull_secret:get" <<<"$want_names" || want_names="$want_names $pull_secret:get"
    fi
    [ "$(line "$t" 'select(.kind == "ClusterSecretStore") | .spec.conditions[].namespaces[]')" = "$want_ns" ] \
      && [ "$(sel "$t" 'select(.kind == "ClusterSecretStore") | .spec.provider.kubernetes.remoteNamespace')" = infrared ] \
      && [ "$(line "$t" 'select(.kind == "Role") | .rules[] | .resourceNames[] + ":" + (.verbs | join(","))')" = "$want_names" ] \
      && ok "$variant: ClusterSecretStore infrared-platform reads only $want_names, for $want_ns" || bad "$variant: ClusterSecretStore infrared-platform is wrong"
    if [ "$inside" = false ]; then
    for es in "$x:external-dns" "$e:envoy-gateway-system"; do
      f="${es%%:*}" ns="${es#*:}"
      [ "$(line "$f" "select(.kind == \"ExternalSecret\" and .metadata.namespace == \"$ns\" and .metadata.name == \"cloudflare-api-token\") | .spec.secretStoreRef.kind + \"/\" + .spec.secretStoreRef.name + \" \" + .spec.data[0].remoteRef.key + \"/\" + .spec.data[0].remoteRef.property")" \
          = "ClusterSecretStore/infrared-platform infrared-platform-tokens/cloudflare-api-token" ] \
        && ok "$variant: $ns gets the Cloudflare token from infrared-platform" || bad "$variant: no Cloudflare token for $ns"
    done
    [ "$(sel "$dns" '.spec.sources[0].helm.valuesObject.env[] | select(.name == "CF_API_TOKEN") | .valueFrom.secretKeyRef.name + "/" + .valueFrom.secretKeyRef.key')" \
        = "$(sel "$x" 'select(.kind == "ExternalSecret") | .spec.target.name + "/" + .spec.data[0].secretKey')" ] \
      && [ "$(sel "$e" 'select(.kind == "OriginIssuer" and .metadata.name == "cloudflare-origin") | .spec.auth.tokenRef.name + "/" + .spec.auth.tokenRef.key')" \
        = "$(sel "$e" 'select(.kind == "ExternalSecret" and .metadata.name == "cloudflare-api-token") | .spec.target.name + "/" + .spec.data[0].secretKey')" ] \
      && ok "$variant: external-dns and the origin issuer read the Secrets the ExternalSecrets write" || bad "$variant: a token is read from a Secret nothing writes"
    fi
    # The infrared Application keeps the operator's images and a SHA as a string.
    app="$reg/components/infrared.yaml"
    want="$(yq -p json -r '.ImageRegistry' "$data_file")"
    for c in operator api ui mcp runner agent; do want="$want $(yq -p json -r ".Images.$c.tag + \"@\" + .Images.$c.digest" "$data_file")"; done
    got="$(sel "$app" '.spec.sources[0].helm.valuesObject.image.registry')"
    for c in operator api ui mcp runner agent; do got="$got $(sel "$app" ".spec.sources[0].helm.valuesObject.$c.image.tag + \"@\" + .spec.sources[0].helm.valuesObject.$c.image.digest")"; done
    [ "$got" = "$want" ] && ok "$variant: infrared Application pins every image of ghcr.io/demo-org by digest" || bad "$variant: infrared Application images: $got, want $want"
    [ "$(sel "$app" '.spec.sources[0].helm.valuesObject.gitops.templateVersion | tag')" = '!!str' ] \
      && [ "$(sel "$app" '.spec.sources[0].helm.valuesObject.gitops.templateVersion')" = "$(yq -p json -r '.templateVersion' "$data_file")" ] \
      && ok "$variant: a commit SHA renders as a string" || bad "$variant: the template version SHA is not a YAML string"
  else
    if [ -n "$backup" ] || { [ "$substrate" = true ] && [ -n "$pull_secret" ]; } || [ "$code_index" = true ]; then
      # The platform's tokens, for the backups alone, for Substrate's pull
      # secret, or for the code index's record, credential and pull secret.
      edge_files="$(grep -v platform-tokens <<<"$edge_files")"
      t="$work/$variant-built/platform-tokens.yaml"
      want_ns="${backup:+stores}"
      want_names="infrared-platform-tokens:get"
      if [ "$substrate" = true ] && [ -n "$pull_secret" ]; then
        want_ns="${want_ns:+$want_ns }podcertificate-controller-system ate-system ate-workers"
        want_names="$want_names $pull_secret:get"
      fi
      [ "$code_index" = true ] && want_ns="${want_ns:+$want_ns }code-index"
      if [ "$ci_pull" = true ]; then
        grep -qw -- "$pull_secret:get" <<<"$want_names" || want_names="$want_names $pull_secret:get"
      fi
      [ "$(sel "$reg/components/platform-tokens.yaml" '.metadata.name')" = platform-tokens ] \
        && [ "$(line "$t" 'select(.kind == "ClusterSecretStore") | .spec.conditions[].namespaces[]')" = "$want_ns" ] \
        && [ "$(line "$t" 'select(.kind == "Role") | .rules[] | .resourceNames[] + ":" + (.verbs | join(","))')" = "$want_names" ] \
        && ok "$variant: ClusterSecretStore infrared-platform reads $want_names, for $want_ns alone" \
        || bad "$variant: the platform's tokens are not there for the backups, a pull secret or the code index"
    fi
    left="$(for f in $edge_files; do holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: the edge is not a Gateway, no edge objects" || bad "$variant: edge objects rendered without Edge gateway: $left"
    if [ -z "$image_registry" ]; then
      [ -z "$(sel "$reg/components/infrared.yaml" '.spec.sources[0].helm.valuesObject | (.image, .operator, .api, .ui, .runner, .mcp.image) | select(. != null) | key')" ] \
        || bad "$variant: image values rendered without the operator's image registry"
    fi
  fi

  # The stores: all of them with Stores, none of them without.
  store_files="$(printf '%s\n' "$reg/components/cloudnative-pg.yaml" "$reg/components/postgres.yaml" "$reg/components/seaweedfs.yaml"
    find "$out/components/postgres" "$out/components/seaweedfs" -name '*.yaml')"
  if [ "$stores" = true ]; then
    for a in cloudnative-pg:16:cnpg-system postgres:17:stores seaweedfs:18:stores; do
      IFS=: read -r name wave ns <<<"$a"
      f="$reg/components/$name.yaml"
      [ "$(sel "$f" '.metadata.name')" = "$name" ] && [ "$(sel "$f" '.metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "$wave" ] \
        && [ "$(sel "$f" '.spec.project')" = platform ] && [ "$(sel "$f" '.spec.destination.namespace')" = "$ns" ] \
        && [ -z "$(sel "$f" '.metadata.finalizers[]?')" ] \
        && ok "$variant: $name Application (wave $wave, no finalizer: removing it leaves the data)" || bad "$variant: $name Application missing or wrong"
    done
    [ "$(sel "$reg/components/cloudnative-pg.yaml" '.spec.sources[0].chart + " " + .spec.sources[0].targetRevision')" = "cloudnative-pg 0.29.2" ] \
      && sel "$reg/components/cloudnative-pg.yaml" '.spec.sources[0].helm.valuesObject.image.tag' | grep -qE '^1\.30\.3@sha256:[0-9a-f]{64}$' \
      && ok "$variant: CloudNativePG 1.30.3 (chart 0.29.2), by digest" || bad "$variant: CloudNativePG is not chart 0.29.2 with 1.30.3 by digest"
    p="$work/$variant-built/postgres.yaml"
    c='select(.kind == "Cluster" and .metadata.name == "postgres")'
    class="$(sel "$p" "$c | .spec.storage.storageClass // \"\"")"
    want_class=""
    [ "$cloud" = linode ] && want_class=linode-block-storage-retain
    [ "$(sel "$p" "$c | .spec.instances")" = 1 ] && [ "$(sel "$p" "$c | .spec.storage.size")" = 20Gi ] \
      && [ -z "$(sel "$p" "$c | .spec.walStorage // \"\"")" ] && [ "$class" = "$want_class" ] \
      && sel "$p" "$c | .spec.imageName" | grep -qE '@sha256:[0-9a-f]{64}$' \
      && ok "$variant: one Postgres instance on one 20Gi volume of class '${class:-the default}', image by digest" \
      || bad "$variant: the Postgres Cluster is not one instance on one 20Gi volume of class '${want_class:-the default}' (got '$class')"
    # A role and a database for each consumer, and only these consumers; with
    # Agent Substrate also substrate_v1, its 1.0's: two NOLOGIN roles, a login
    # in each that inherits nothing, the database and its schema the owner's.
    want_roles="seaweedfs:true:::postgres-seaweedfs substrate:true:::postgres-substrate"
    want_dbs="seaweedfs:seaweedfs: substrate:substrate:"
    want_pg_secrets="postgres-seaweedfs postgres-substrate"
    want_pg_loop="seaweedfs substrate"
    if [ "$substrate" = true ]; then
      want_roles="$want_roles substrate_v1_owner:false::: substrate_v1_owner_user:true:false:substrate_v1_owner:postgres-substrate-v1-owner-user"
      want_roles="$want_roles substrate_v1_readwrite:false::: substrate_v1_readwrite_user:true:false:substrate_v1_readwrite:postgres-substrate-v1-readwrite-user"
      want_dbs="$want_dbs substrate_v1:substrate_v1_owner:substrate=substrate_v1_owner"
      want_pg_secrets="$want_pg_secrets postgres-substrate-v1-owner-user postgres-substrate-v1-readwrite-user"
      want_pg_loop="$want_pg_loop substrate_v1_owner_user substrate_v1_readwrite_user"
    fi
    [ "$(line "$p" 'select(.kind == "DatabaseRole") | .spec.name + ":" + (.spec.login | tostring) + ":" + (.spec.inherit | tostring) + ":" + ((.spec.inRoles // []) | join(",")) + ":" + (.spec.passwordSecret.name // "")')" \
        = "$want_roles" ] \
      && [ "$(line "$p" 'select(.kind == "Database") | .spec.name + ":" + .spec.owner + ":" + ((.spec.schemas // []) | map(.name + "=" + .owner) | join(","))')" = "$want_dbs" ] \
      && [ "$(line "$p" 'select(.kind == "Role") | .rules[0].resourceNames[]')" = "$want_pg_secrets" ] \
      && grep -qF "for role in $want_pg_loop; do" <<<"$(sel "$p" 'select(.kind == "Job" and .metadata.name == "postgres-prepare") | .spec.template.spec.containers[0].command[2]')" \
      && ok "$variant: a role and a database each for seaweedfs and substrate$([ "$substrate" = true ] && echo ", and substrate_v1's roles, logins, database and schema"), their Secrets made once" \
      || bad "$variant: the consumers' roles, databases or Secrets are wrong"
    # SeaweedFS across the nodes, every file on two of them, on the nodes' own
    # disks, its filer metadata in the platform's Postgres.
    f="$reg/components/seaweedfs.yaml"
    v='.spec.sources[] | select(.chart == "seaweedfs") | .helm.valuesObject'
    sw="$work/$variant-built/seaweedfs.yaml"
    [ "$(sel "$f" '.spec.sources[] | select(.chart == "seaweedfs") | .targetRevision')" = 4.48.0 ] \
      && sel "$f" "$v | .image.tag" | grep -qE '^4\.48@sha256:[0-9a-f]{64}$' \
      && [ "$(sel "$f" "$v | .global.seaweedfs.enableReplication")/$(sel "$f" "$v | .global.seaweedfs.replicationPlacement")" = true/001 ] \
      && [ "$(sel "$f" "$v | (.master.replicas, .volume.replicas, .filer.replicas, .s3.replicas) | tostring" | tr '\n' ' ')" = "3 3 2 2 " ] \
      && { if [ "$cloud" = gcp ]; then
             [ "$(sel "$f" "$v | (.master.data.type, .volume.dataDirs[].type, .filer.data.type) " | tr '\n' ' ')" = "persistentVolumeClaim persistentVolumeClaim emptyDir " ] \
               && [ "$(sel "$f" "$v | (.master.data.size, .volume.dataDirs[0].size, .volume.resizeHook.enabled) | tostring" | tr '\n' ' ')" = "2Gi 20Gi false " ] \
               && [ -z "$(sel "$f" "$v | (.master.data.hostPathPrefix, .volume.dataDirs[0].hostPathPrefix) // \"\"" | tr -d '\n')" ]
           else
             [ "$(sel "$f" "$v | (.master.data.type, .volume.dataDirs[].type, .filer.data.type) " | tr '\n' ' ')" = "hostPath hostPath emptyDir " ]
           fi; } \
      && grep -q 'volume.fix.replication -apply' <<<"$(sel "$f" "$v | .master.config")" \
      && [ "$(sel "$f" "$v | .s3.affinity" | yq -r '.podAntiAffinity.requiredDuringSchedulingIgnoredDuringExecution[0].topologyKey')" = kubernetes.io/hostname ] \
      && ok "$variant: SeaweedFS 4.48: 3 masters, 3 volume servers on $([ "$cloud" = gcp ] && echo "persistent disks" || echo "the nodes' disks"), 2 filers, 2 S3 gateways, every file on two servers" \
      || bad "$variant: SeaweedFS is not spread over the nodes with every file on two of them"
    # The masters' schedule (workspace TODO 1055): copies that are missing are
    # made first, then the servers evened out, under one lock. And the alert on
    # a short disk speaks before SeaweedFS itself stops taking files.
    schedule="$(sel "$f" "$v | .master.config" | grep -E '^ *(lock|unlock|volume\..*|s3\..*)$' | sed 's/^ *//')"
    low="$(jq -r '.spec.groups[0].rules[] | select(.alert == "InfraredStoresDiskLow") | .expr | capture(" < 0\\.(?<p>[0-9]{2})$").p' <<<"$vmrule_json")"
    [ "$(awk '{print $1}' <<<"$schedule" | tr '\n' ' ')" = "lock volume.deleteEmpty volume.fix.replication s3.clean.uploads volume.balance unlock " ] \
      && grep -qx 'volume.balance -byDiskUsage -volumesPerExec=10 -ioBytePerSecond=50000000 -apply' <<<"$schedule" \
      && [ "${low:-0}" -gt "$(sel "$f" "$v | .volume.minFreeSpacePercent")" ] \
      && [ "$(jq -r '[.spec.groups[0].rules[] | select(.alert | test("^InfraredStores")) | .for + ":" + .labels.infrared_investigate] | join(" ")' <<<"$vmrule_json")" = "10m:false 12h:false" ] \
      && ok "$variant: the masters' leader evens out the volume servers after it has made missing copies again; an alert says so when one is under $low% free, before the $(sel "$f" "$v | .volume.minFreeSpacePercent")% at which it takes no more" \
      || bad "$variant: the masters' schedule is not the five commands under one lock, or the alerts on the servers' disks are wrong: $(tr '\n' ';' <<<"$schedule") low=$low"
    [ "$(sel "$f" "$v | .filer.extraEnvironmentVars | .WEED_LEVELDB2_ENABLED + \" \" + .WEED_POSTGRES2_ENABLED + \" \" + .WEED_POSTGRES2_HOSTNAME + \" \" + .WEED_POSTGRES2_DATABASE")" \
        = "false true postgres-rw.stores.svc seaweedfs" ] \
      && [ "$(sel "$f" "$v | .filer.secretExtraEnvironmentVars[].secretKeyRef.name" | sort -u)" = postgres-seaweedfs ] \
      && [ -z "$(sel "$f" "$v | .filer.extraEnvironmentVars.WEED_POSTGRES2_CONNECTION_MAX_OPEN // \"\"")" ] \
      && ok "$variant: the filers keep their metadata in the platform's Postgres, as seaweedfs" \
      || bad "$variant: the filers' store is not the platform's Postgres"
    # The volume servers keep 1.5Gi between what Go holds (GOMEMLIMIT) and their
    # limit. At a 3Gi limit they were OOMKilled three times after the caps
    # (infrared-cp-google, 2026-11-29, 12-09, 12-15), each leaving volumes that
    # load read-only.
    [ "$(sel "$f" "$v | [.volume.resources.limits.memory, .volume.extraEnvironmentVars.GOMEMLIMIT] | join(\" \")")" = "4Gi 2560MiB" ] \
      && ok "$variant: the volume servers' limit is 4Gi, 1.5Gi above their Go heap's 2560MiB" \
      || bad "$variant: the volume servers' memory limit is not 4Gi over a GOMEMLIMIT of 2560MiB"
    # The buckets, and an S3 identity for each that reaches it alone, with keys
    # the PreSync hook makes and the gateway reads from the environment.
    ids="$(sel "$sw" 'select(.kind == "Secret" and .metadata.name == "seaweedfs-s3-identities") | .stringData.seaweedfs_s3_config')"
    # With Agent Substrate, ate-snapshots has a second identity, its 1.0's.
    v1_id="" v1_secret=""
    [ "$substrate" = true ] && v1_id="ate-snapshots-v1:ate-snapshots " v1_secret="seaweedfs-s3-ate-snapshots-v1 "
    want_ids="ate-snapshots:ate-snapshots ${v1_id}registry:registry ${backup:+backup:ate-snapshots,registry }"
    want_secrets="seaweedfs-s3-ate-snapshots ${v1_secret}${backup:+seaweedfs-s3-backup }seaweedfs-s3-registry "
    # The same with backups on: they go straight outside, so no bucket or
    # identity of their own.
    want_buckets="ate-snapshots registry "
    if [ "$restoring" = true ]; then
      # A restore writes every bucket back as the identity restore.
      want_ids="${want_ids}restore:ate-snapshots,registry "
      want_secrets="$(printf '%s\n' $want_secrets seaweedfs-s3-restore | sort | tr '\n' ' ')"
    fi
    [ "$(sel "$f" "$v | .s3.createBuckets[].name" | tr '\n' ' ')" = "$want_buckets" ] \
      && [ "$(yq -p json -r '.identities[] | .name + ":" + (.actions | map(sub(".*:", "")) | unique | join(","))' <<<"$ids" | tr '\n' ' ')" = "$want_ids" ] \
      && [ -z "$(yq -p json -r '.identities[].actions[] | select(test(":") | not)' <<<"$ids")" ] \
      && [ "$(yq -p json -r '.identities[].credentials[] | .accessKey + " " + .secretKey' <<<"$ids" | grep -cvE '^\$\{[A-Z0-9_]+\} \$\{[A-Z0-9_]+\}$' || true)" = 0 ] \
      && [ "$(yq -p json -r '.identities[].credentials[] | .accessKey + " " + .secretKey' <<<"$ids" | tr -d '${}' | tr ' ' '\n' | sort | tr '\n' ' ')" \
          = "$(sel "$f" "$v | .s3.extraEnvironmentVars | del(.GOMEMLIMIT) | keys | .[]" | sort | tr '\n' ' ')" ] \
      && [ "$(sel "$f" "$v | .s3.extraEnvironmentVars | del(.GOMEMLIMIT) | .[].secretKeyRef.name" | sort -u | tr '\n' ' ')" = "$want_secrets" ] \
      && [ "$(sel "$f" "$v | [.s3.extraEnvironmentVars.GOMEMLIMIT, .volume.extraEnvironmentVars.GOMEMLIMIT] + .s3.extraArgs + .volume.extraArgs | .[]" | tr '\n' ' ')" \
          = "1600MiB 2560MiB -concurrentUploadLimitMB=256 -concurrentUploadLimitMB=256 -concurrentDownloadLimitMB=256 " ] \
      && [ "$(sel "$sw" 'select(.kind == "Role" and .metadata.name == "seaweedfs-prepare") | .rules[0].resourceNames[]' | sort | tr '\n' ' ')" = "$want_secrets" ] \
      && ok "$variant: buckets ${want_buckets% }, each with an identity that reaches it alone, no key in the repo" \
      || bad "$variant: SeaweedFS's buckets or S3 identities are wrong"
    cn="$reg/components/cloudnative-pg.yaml"
    if [ -n "$backup" ] && [ "$archive_on" != true ]; then
      # No WAL archive (.PostgresArchive.Enabled false, the default): nothing of
      # the Barman Cloud plugin, its certificates, the ObjectStore, the
      # ScheduledBackup or Postgres's copy of the keys, and the Cluster has no
      # plugin; the dump in each backup is what a restore reads.
      [ -z "$(sel "$cn" '.spec.sources[] | select(.chart == "plugin-barman-cloud") | .chart')" ] \
        && ! holds_objects "$out/components/cloudnative-pg/certificates.yaml" && ! holds_objects "$out/components/cloudnative-pg/wait.yaml" \
        && [ -z "$(sel "$p" 'select(.kind == "ObjectStore" or .kind == "ScheduledBackup" or .kind == "ExternalSecret") | .kind')" ] \
        && [ -z "$(sel "$p" "$c | .spec.plugins // \"\"")" ] \
        && ! grep -q 'barman' "$out/components/postgres/prepare.yaml" \
        && ok "$variant: no WAL archive by default: no Barman plugin, certificates, ObjectStore, ScheduledBackup or key copy for Postgres" \
        || bad "$variant: the WAL archive renders without .PostgresArchive.Enabled"
    fi
    if [ -n "$backup" ]; then
      if [ "$archive_on" = true ]; then
      # Postgres: every WAL segment and a daily base backup to the outside
      # bucket, kept seven days, through CloudNativePG's Barman Cloud plugin.
      [ "$(sel "$cn" '.spec.sources[] | select(.chart == "plugin-barman-cloud") | .targetRevision')" = 0.8.1 ] \
        && [ "$(sel "$cn" '.spec.sources[] | select(.chart == "plugin-barman-cloud") | .helm.valuesObject | (.image.tag, .sidecarImage.tag)' | grep -cE '^v0\.15\.1@sha256:[0-9a-f]{64}$')" = 2 ] \
        && [ "$(sel "$cn" '.spec.sources[] | select(.chart == "plugin-barman-cloud") | .helm.valuesObject.certificate | .createIssuer or .createServerCertificate or .createClientCertificate')" = false ] \
        && [ "$(line "$work/$variant-built/cloudnative-pg.yaml" 'select(.kind == "Certificate") | .spec.secretName' | tr ' ' '\n' | sort | tr '\n' ' ')" = "barman-cloud-client-tls barman-cloud-server-tls " ] \
        && ok "$variant: the Barman Cloud plugin 0.15.1 (chart 0.8.1) by digest, its certificates in waves of their own" \
        || bad "$variant: the Barman Cloud plugin or its certificates are wrong"
      os='select(.kind == "ObjectStore" and .metadata.name == "backup")'
      sb='select(.kind == "ScheduledBackup")'
      [ "$(sel "$p" "$os | .spec.configuration.destinationPath")" = "s3://$backup/${prefix:-$cluster}/postgres" ] \
        && [ "$(sel "$p" "$os | .spec.configuration.endpointURL // \"\"")" = "$endpoint" ] \
        && [ "$(sel "$p" "$os | .spec.retentionPolicy")" = "${pg_retention:-7d}" ] \
        && [ -z "$(sel "$p" "$os | .spec.configuration.serverName // \"\"")" ] \
        && [ "$(sel "$p" "$os | .spec.configuration.s3Credentials | (.accessKeyId.name, .secretAccessKey.name)" | sort -u)" = postgres-backup ] \
        && [ "$(sel "$p" "$c | .spec.plugins[] | .name + \" \" + (.isWALArchiver | tostring) + \" \" + .parameters.barmanObjectName")" = "barman-cloud.cloudnative-pg.io true backup" ] \
        && [ "$(sel "$p" "$c | .spec.plugins[0].parameters.serverName // \"\"")" = "$pg_server" ] \
        && [ "$(sel "$p" "$sb | .spec.schedule + \" \" + (.spec.immediate | tostring) + \" \" + .spec.method + \" \" + .spec.pluginConfiguration.name")" = "${pg_schedule:-0 0 3 * * *} true plugin barman-cloud.cloudnative-pg.io" ] \
        && ok "$variant: Postgres's WAL continuously and a base backup (${pg_schedule:-0 0 3 * * *}) to s3://$backup/${prefix:-$cluster}/postgres/${pg_server:-postgres}, kept ${pg_retention:-7d}" \
        || bad "$variant: Postgres's backups are wrong"
      fi
      # The buckets: copied every hour, what a copy replaces kept seven days.
      cj='select(.kind == "CronJob" and .metadata.name == "seaweedfs-backup")'
      env() { sel "$sw" "$cj | .spec.jobTemplate.spec.template.spec.containers[0].env[] | select(.name == \"$1\") | (.value // .valueFrom.secretKeyRef.name)"; }
      script="$(sel "$sw" "$cj | .spec.jobTemplate.spec.template.spec.containers[0].command[2]")"
      backup_reads="Read:ate-snapshots List:ate-snapshots Read:registry List:registry"
      mirror_days="${mirror_retention:-7d}"
      pod='.spec.jobTemplate.spec.template.spec'
      if [ "$provider" = gcs ]; then
        # Google Cloud Storage: rclone's own backend as the ServiceAccount
        # seaweedfs-backup, rendered beside the CronJob, which the cluster
        # grants the bucket's role through Workload Identity; no key, no
        # endpoint, no provider or region of the S3 backend.
        dst_ok() {
          [ "$(env RCLONE_CONFIG_DST_TYPE)" = "google cloud storage" ] \
            && [ "$(env RCLONE_CONFIG_DST_ENV_AUTH) $(env RCLONE_CONFIG_DST_BUCKET_POLICY_ONLY) $(env RCLONE_CONFIG_DST_NO_CHECK_BUCKET)" = "true true true" ] \
            && [ -z "$(env RCLONE_CONFIG_DST_ACCESS_KEY_ID)$(env RCLONE_CONFIG_DST_SECRET_ACCESS_KEY)$(env RCLONE_CONFIG_DST_ENDPOINT)$(env RCLONE_CONFIG_DST_PROVIDER)$(env RCLONE_CONFIG_DST_REGION)" ] \
            && [ "$(sel "$sw" "$cj | $pod.serviceAccountName")" = seaweedfs-backup ] \
            && [ "$(sel "$sw" 'select(.kind == "ServiceAccount" and .metadata.name == "seaweedfs-backup") | .metadata.namespace + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "stores -2" ]
        }
        dst_words="written as the ServiceAccount seaweedfs-backup to Google Cloud Storage, no key"
      else
        dst_ok() {
          [ "$(env RCLONE_CONFIG_DST_TYPE) $(env RCLONE_CONFIG_DST_ACCESS_KEY_ID)" = "s3 seaweedfs-backup" ] && [ "$(env RCLONE_CONFIG_DST_ENDPOINT)" = "$endpoint" ] \
            && [ -z "$(sel "$sw" "$cj | $pod.serviceAccountName // \"\"")" ] \
            && [ -z "$(sel "$sw" 'select(.kind == "ServiceAccount" and .metadata.name == "seaweedfs-backup") | .kind')" ]
        }
        dst_words="written with the platform's backup keys"
      fi
      [ "$(sel "$sw" "$cj | .spec.schedule")" = "${mirror_schedule:-17 * * * *}" ] \
        && sel "$sw" "$cj | $pod.containers[0].image" | grep -qE '^docker\.io/rclone/rclone:1\.76\.1@sha256:[0-9a-f]{64}$' \
        && [ "$(env DESTINATION)" = "dst:$backup/${prefix:-$cluster}/seaweedfs" ] && [ "$(env BUCKETS)" = "${want_buckets% }" ] \
        && [ "$(env RCLONE_CONFIG_SRC_ACCESS_KEY_ID)" = seaweedfs-s3-backup ] && dst_ok \
        && grep -q -- '--backup-dir "$DESTINATION/archive/$run/$bucket"' <<<"$script" && grep -q "${mirror_days%d} \\* 24 \\* 3600" <<<"$script" \
        && [ "$(yq -p json -r '.identities[] | select(.name == "backup") | .actions | join(" ")' <<<"$ids")" = "$backup_reads" ] \
        && ok "$variant: ${want_buckets% } copied (${mirror_schedule:-17 * * * *}) to $backup/${prefix:-$cluster}/seaweedfs, replaced objects kept $mirror_days, read as the identity backup, $dst_words" \
        || bad "$variant: the buckets' hourly copy is wrong"
      # The run's mark: with backups on it names the newest complete backup
      # under <prefix>/backups/ (BACKUPS), found before any bucket is copied
      # (a run against a fake bucket, below, proves which one); without,
      # today's mark.
      # shellcheck disable=SC2016 # the script's own words, matched as they render
      if [ "$copies_on" = true ]; then
        found="$(grep -n 'backup="$stamp"' <<<"$script" | cut -d: -f1)" copied="$(grep -n 'for bucket in $BUCKETS' <<<"$script" | cut -d: -f1)"
        [ "$(env BACKUPS)" = "dst:$backup/${prefix:-$cluster}/backups" ] \
          && grep -qF "printf '{\"run\": \"%s\", \"finished\": \"%s\", \"buckets\": \"%s\", \"backup\": \"%s\"}\\n'" <<<"$script" \
          && [ -n "$found" ] && [ -n "$copied" ] && [ "$found" -lt "$copied" ] \
          && ok "$variant: each run's mark names the newest complete backup in $backup/${prefix:-$cluster}/backups, looked for before any bucket is copied" \
          || bad "$variant: the mirror's mark does not name the newest backup before the run copies"
      else
        [ -z "$(env BACKUPS)" ] && ! grep -q '"backup"' <<<"$script" \
          && grep -qF "printf '{\"run\": \"%s\", \"finished\": \"%s\", \"buckets\": \"%s\"}\\n'" <<<"$script" \
          && ok "$variant: no recipient, no backups: the mark is today's" \
          || bad "$variant: the mirror's mark names a backup without recipients"
      fi
      # During a restore, and only then, a run copies nothing until the
      # restore marks buckets for its point: the new, empty buckets would
      # otherwise empty the copy outside, which the restore reads.
      if [ "$restoring" = true ]; then
        grep -qF "if [ \"\$(cat /restore-stores/point 2>/dev/null)\" != \"$restoring_point\" ] || [ ! -s /restore-stores/buckets ]; then" <<<"$script" \
          && [ "$(grep -c 'exit 1' <<<"$script")" = 1 ] \
          && [ "$(sel "$sw" "$cj | .spec.jobTemplate.spec.template.spec.volumes[] | select(.name == \"restore-stores\") | .configMap.name + \" \" + (.configMap.optional | tostring)")" = "restore-stores true" ] \
          && [ "$(sel "$sw" "$cj | .spec.jobTemplate.spec.template.spec.containers[0].volumeMounts[] | select(.name == \"restore-stores\") | .mountPath + \" \" + (.readOnly | tostring)")" = "/restore-stores true" ] \
          && ok "$variant: during the restore from $restoring_point the mirror copies nothing until the buckets are back" \
          || bad "$variant: the mirror does not wait for the restore's buckets"
      else
        ! grep -q restore-stores <<<"$(sel "$sw" "$cj")" \
          && ok "$variant: no restore, so the mirror waits for nothing" || bad "$variant: the mirror reads the restore's markers without a restore"
      fi
      # The mirror, and with the archive Postgres, copy the platform's backup
      # keys, and nothing else, from the store.
      pg_keys=""
      [ "$archive_on" != true ] || pg_keys="backup-access-key-id backup-secret-access-key "
      if [ "$provider" = gcs ]; then
        [ -z "$pg_keys" ] && [ -z "$(sel "$work/$variant-built/postgres.yaml" 'select(.kind == "ExternalSecret") | .kind')" ] \
          && [ -z "$(sel "$sw" 'select(.kind == "ExternalSecret") | .kind')" ] \
          && ok "$variant: no backup key is copied anywhere: Google Cloud Storage is written by the cluster's own identities" \
          || bad "$variant: a backup key is copied for Google Cloud Storage"
      else
        [ "$(sel "$work/$variant-built/postgres.yaml" 'select(.kind == "ExternalSecret") | .spec.data[].remoteRef.property' | tr '\n' ' ')" = "$pg_keys" ] \
          && [ "$(sel "$sw" 'select(.kind == "ExternalSecret") | .spec.data[].remoteRef.property' | tr '\n' ' ')" = "backup-access-key-id backup-secret-access-key " ] \
          && ok "$variant: the backup keys come from infrared-platform-tokens${pg_keys:+, for the WAL archive too}" || bad "$variant: the backup keys are copied wrong"
      fi
    else
      [ -z "$(sel "$cn" '.spec.sources[] | select(.chart == "plugin-barman-cloud") | .chart')" ] \
        && [ -z "$(sel "$p" 'select(.kind == "ObjectStore" or .kind == "ScheduledBackup" or .kind == "ExternalSecret") | .kind')" ] \
        && [ -z "$(sel "$p" "$c | .spec.plugins // \"\"")" ] \
        && [ -z "$(sel "$sw" 'select(.kind == "CronJob" or .kind == "ExternalSecret") | .kind')" ] \
        && ok "$variant: no backups without a backup bucket" || bad "$variant: backup objects rendered without a backup bucket"
    fi
  else
    left="$(for f in $store_files; do holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: no stores, no stores objects" || bad "$variant: stores objects rendered without Stores: $left"
  fi
  # The registry inside the cluster: all of it with Registry and Stores, none of
  # it without.
  zot_files="$(printf '%s\n' "$reg/components/zot.yaml" "$reg/components/stores-credentials.yaml"
    find "$out/components/zot" "$out/components/stores-credentials" -name '*.yaml')"
  # With the copies the store renders without the registry too (below).
  [ "$copies_on" = true ] && zot_files="$(printf '%s\n' "$reg/components/zot.yaml"; find "$out/components/zot" -name '*.yaml')"
  if [ "$stores" = true ] && [ -n "$zot_addr" ]; then
    for a in stores-credentials:19:stores zot:20:registry; do
      IFS=: read -r name wave ns <<<"$a"
      f="$reg/components/$name.yaml"
      [ "$(sel "$f" '.metadata.name')" = "$name" ] && [ "$(sel "$f" '.metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "$wave" ] \
        && [ "$(sel "$f" '.spec.project')" = platform ] && [ "$(sel "$f" '.spec.destination.namespace')" = "$ns" ] \
        && ok "$variant: $name Application (wave $wave)" || bad "$variant: $name Application missing or wrong"
    done
    # The store over stores: the registry's S3 keys alone, for registry alone;
    # with Substrate, its 1.0's S3 keys and its two Postgres logins too, for
    # ate-system (never the keys and role from before 1.0); with backups, the
    # Postgres role substrate, for the Infrared namespace. The namespace stores
    # is the stores' own Applications'.
    c="$work/$variant-built/stores-credentials.yaml"
    want_ns=registry want_names=seaweedfs-s3-registry
    if [ "$substrate" = true ]; then
      want_ns="registry ate-system"
      want_names="seaweedfs-s3-registry,seaweedfs-s3-ate-snapshots-v1,postgres-substrate-v1-owner-user,postgres-substrate-v1-readwrite-user"
    fi
    if [ "$copies_on" = true ]; then
      want_ns="$want_ns infrared"
      want_names="$want_names,postgres-substrate"
    fi
    [ -z "$(sel "$reg/components/stores-credentials.yaml" '.spec.syncPolicy.syncOptions[] | select(. == "CreateNamespace=true")')" ] \
      && [ "$(line "$c" 'select(.kind == "ClusterSecretStore" and .metadata.name == "infrared-stores") | .spec.conditions[].namespaces[]')" = "$want_ns" ] \
      && [ "$(sel "$c" 'select(.kind == "ClusterSecretStore") | .spec.provider.kubernetes.remoteNamespace')" = stores ] \
      && [ "$(line "$c" 'select(.kind == "Role") | .metadata.namespace + " " + (.rules[] | (.resourceNames | join(",")) + ":" + (.verbs | join(",")))')" = "stores $want_names:get" ] \
      && ok "$variant: ClusterSecretStore infrared-stores reads only stores/{$want_names}, for $want_ns" \
      || bad "$variant: ClusterSecretStore infrared-stores is wrong"
    # Zot: chart and image by digest, one replica replaced and never rolled,
    # its Service a ClusterIP at the registry's address.
    f="$reg/components/zot.yaml"
    zv='.spec.sources[] | select(.chart == "zot") | .helm.valuesObject'
    [ "$(sel "$f" '.spec.sources[] | select(.chart == "zot") | .repoURL + " " + .targetRevision + " " + (.helm.skipTests | tostring)')" \
        = "https://zotregistry.dev/helm-charts 0.1.125 true" ] \
      && [ "$(sel "$f" '.spec.sources[0].path')" = components/zot ] \
      && [ "$(sel "$f" "$zv | .image.repository")" = ghcr.io/project-zot/zot ] \
      && sel "$f" "$zv | .image.tag" | grep -qE '^v2\.1\.24@sha256:[0-9a-f]{64}$' \
      && [ "$(sel "$f" "$zv | (.replicaCount | tostring) + \" \" + .strategy.type")" = "1 Recreate" ] \
      && [ "$(sel "$f" "$zv | .service | .type + \" \" + .clusterIP + \":\" + (.port | tostring)")" = "ClusterIP $zot_addr" ] \
      && [ "$(sel "$f" '.spec.syncPolicy.managedNamespaceMetadata.labels["pod-security.kubernetes.io/enforce"]')" = restricted ] \
      && ok "$variant: Zot v2.1.24 (chart 0.1.125) by digest, one replica replaced, its Service a ClusterIP at $zot_addr" \
      || bad "$variant: Zot's chart, image, replicas or Service are wrong"
    # Its config and users are the operator's Secrets, mounted and never
    # rendered; its S3 keys come from the store; it runs as nobody's root.
    leaked="$(find "$out" "$work/$variant-built" -name '*.yaml' -exec yq -N -r \
      'select(.kind == "Secret" and (.metadata.name == "zot-config" or .metadata.name == "zot-auth")) | .metadata.name' {} + 2>/dev/null || true)"
    [ "$(sel "$f" "$zv | (.mountConfig | tostring) + \" \" + (.mountSecret | tostring)")" = "false false" ] \
      && [ "$(line "$f" "$zv | .externalSecrets[] | .secretName + \":\" + .mountPath")" = "zot-config:/etc/zot zot-auth:/etc/zot-auth" ] \
      && [ "$(line "$f" "$zv | .env[] | .name + \":\" + .valueFrom.secretKeyRef.name + \"/\" + .valueFrom.secretKeyRef.key")" \
          = "AWS_ACCESS_KEY_ID:zot-s3/AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY:zot-s3/AWS_SECRET_ACCESS_KEY" ] \
      && [ "$(sel "$f" "$zv | (.podSecurityContext.runAsNonRoot | tostring) + \" \" + (.securityContext.readOnlyRootFilesystem | tostring) + \" \" + (.securityContext.allowPrivilegeEscalation | tostring)")" = "true true false" ] \
      && [ -z "$leaked" ] \
      && ok "$variant: Zot mounts the operator's zot-config and zot-auth, which nothing here renders, reads zot-s3, not as root" \
      || bad "$variant: Zot's config, users, keys or security context are wrong${leaked:+ (renders the Secrets $leaked)}"
    # zot-base: the config the operator completes, Zot v2.1.24's keys, no key in it.
    z="$work/$variant-built/zot.yaml"
    base="$(sel "$z" 'select(.kind == "ConfigMap" and .metadata.name == "zot-base") | .data["config.json"]')"
    # yq reads a key in ["..."], and a string after ==, as a glob: the rules are
    # matched by an anchored regular expression instead.
    zb() { yq -p json -o json -I0 "$1" <<<"$base" 2>/dev/null || true; }
    [ -n "$base" ] && yq -p json -e 'true' <<<"$base" >/dev/null 2>&1 \
      && [ "$(zb '.http.compat')" = '["docker2s2"]' ] \
      && [ "$(zb '[.http.address, .http.port, .http.auth.htpasswd.path, .http.auth.apikey]')" = '["0.0.0.0","5000","/etc/zot-auth/htpasswd",true]' ] \
      && [ "$(zb '.storage | [.dedupe, .gc, .storageDriver.name, .storageDriver.bucket, .storageDriver.regionendpoint, .storageDriver.forcepathstyle]')" \
          = '[false,true,"s3","registry","http://seaweedfs-s3.stores.svc:8333",true]' ] \
      && [ "$(zb '[.. | select(tag == "!!map") | keys[] | select(test("(?i)accesskey|secretkey|password|token"))] | length')" = 0 ] \
      && [ "$(zb '.http.accessControl.repositories | keys')" = '["**","platform/**"]' ] \
      && [ "$(zb '.http.accessControl.repositories | to_entries | .[] | select(.key | test("^[*]{2}$")) | .value')" \
          = '{"anonymousPolicy":["read"],"defaultPolicy":["read"]}' ] \
      && [ "$(zb '.http.accessControl.repositories | to_entries | .[] | select(.key | test("^platform/[*]{2}$")) | .value')" \
          = '{"anonymousPolicy":["read"],"defaultPolicy":["read"],"policies":[{"users":["platform"],"actions":["read","create","update","delete"]}]}' ] \
      && [ "$(zb '.http.accessControl.adminPolicy')" = '{"users":["infrared"],"actions":["read","delete"]}' ] \
      && ok "$variant: zot-base: S3 in the bucket registry with no key in it, docker2s2, htpasswd and API keys, anyone reads, platform writes platform/, infrared deletes" \
      || bad "$variant: zot-base's config.json is wrong"
    # Its HTTP timeouts: 15 minutes, not Zot's one, which cuts a large cache
    # layer off when builds pull at once. Zot reads them only when it starts,
    # so the pod annotation names them and a change to them rolls the pod.
    timeouts="$(zb '"read " + .http.readTimeout + " write " + .http.writeTimeout')"
    [ "$timeouts" = '"read 15m write 15m"' ] \
      && [ "\"$(sel "$f" "$zv | .podAnnotations[\"infrared.darkshift.io/http-timeouts\"]")\"" = "$timeouts" ] \
      && ok "$variant: Zot gives each request and response 15 minutes, and its pod annotation names both timeouts" \
      || bad "$variant: Zot's HTTP timeouts, or the pod annotation that names them, are wrong (zot-base reads $timeouts)"
    # Order: zot-base, then the S3 keys, then the wait for the operator's
    # Secrets (a Sync hook: they come from zot-base), then Zot; before all of
    # it, a PreSync wait for the store and SeaweedFS's S3 gateway.
    w() { sel "$z" "select(.kind == \"$1\" and .metadata.name == \"$2\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"]"; }
    j_env() { sel "$z" "select(.kind == \"Job\" and .metadata.name == \"$1\") | .spec.template.spec.containers[0].env[] | select(.name == \"$2\") | .value"; }
    [ "$(w ConfigMap zot-base) $(w ExternalSecret zot-s3) $(w Job zot-config-wait)" = "-3 -2 -1" ] \
      && [ "$(sel "$z" 'select(.kind == "Job" and .metadata.name == "zot-config-wait") | .metadata.annotations["argocd.argoproj.io/hook"]')" = Sync ] \
      && [ "$(j_env zot-config-wait WAIT_SECRETS)" = "registry/zot-config registry/zot-auth registry/zot-s3" ] \
      && [ "$(sel "$z" 'select(.kind == "Job" and .metadata.name == "zot-wait") | .metadata.annotations["argocd.argoproj.io/hook"]')" = PreSync ] \
      && [ "$(j_env zot-wait WAIT_STORES) $(j_env zot-wait WAIT_SERVICES)" = "infrared-stores stores/seaweedfs-s3" ] \
      && [ "$(line "$z" 'select(.kind == "ExternalSecret") | .spec.secretStoreRef.name + " " + .spec.target.name + " " + (.spec.data | map(.remoteRef.key + "/" + .remoteRef.property) | join(","))')" \
          = "infrared-stores zot-s3 seaweedfs-s3-registry/AWS_ACCESS_KEY_ID,seaweedfs-s3-registry/AWS_SECRET_ACCESS_KEY" ] \
      && ok "$variant: Zot starts after zot-base (-3), its S3 keys (-2) and the operator's zot-config and zot-auth (Sync hook, -1)" \
      || bad "$variant: the order before Zot is wrong"
  else
    left="$(for f in $zot_files; do holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: no registry inside the cluster, no objects of it" || bad "$variant: registry objects rendered without Registry and Stores: $left"
  fi

  # The backups' Postgres role: with backups on, the store infrared-stores
  # admits the Infrared namespace for postgres-substrate, and one
  # ExternalSecret copies it there under its own name, after the store, for
  # the operator's backup Job to dump Substrate's records as the role
  # substrate; without, nothing of it. The staging copies' keys are gone.
  [ ! -e "$out/components/stores-credentials/copies.yaml" ] && ! grep -rqE 'objects-copy|gitea-dump|infrared-objects' "$out" \
    && ok "$variant: no staging bucket, identity or key of the copies" \
    || bad "$variant: the staging copies' buckets, identities or keys are still rendered"
  if [ "$copies_on" = true ]; then
    c="$work/$variant-built/stores-credentials.yaml"
    sc="$reg/components/stores-credentials.yaml"
    xs() { line "$c" "select(.kind == \"ExternalSecret\" and .metadata.name == \"$1\") | .metadata.namespace + \" \" + .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] + \" \" + .spec.secretStoreRef.name + \" \" + .spec.target.name + \" \" + (.spec.data | map(.secretKey + \"=\" + .remoteRef.key + \"/\" + .remoteRef.property) | join(\",\"))"; }
    [ "$(sel "$sc" '.metadata.name + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"] + " " + .metadata.labels["infrared.darkshift.io/layer"]')" = "stores-credentials 19 secrets" ] \
      && [ "$(sel "$c" 'select(.kind == "ClusterSecretStore") | .metadata.annotations["argocd.argoproj.io/sync-wave"]')" = 1 ] \
      && grep -qw infrared <<<"$(line "$c" 'select(.kind == "ClusterSecretStore") | .spec.conditions[].namespaces[]')" \
      && grep -qw postgres-substrate <<<"$(line "$c" 'select(.kind == "Role") | .rules[].resourceNames[]')" \
      && [ "$(line "$c" 'select(.kind == "ExternalSecret" and .metadata.namespace == "infrared") | .metadata.name')" = postgres-substrate ] \
      && [ "$(xs postgres-substrate | grep '^infrared ')" = "infrared 2 infrared-stores postgres-substrate username=postgres-substrate/username,password=postgres-substrate/password" ] \
      && ok "$variant: the Postgres role substrate reaches infrared (postgres-substrate) through infrared-stores, after the store, for the backup's dump" \
      || bad "$variant: the backup's Postgres role is not copied into infrared as it should be"
    if [ -z "$zot_addr" ]; then
      # Without the registry the store admits infrared alone, for that role alone.
      [ "$(line "$c" 'select(.kind == "ClusterSecretStore") | .spec.conditions[].namespaces[]')" = infrared ] \
        && [ "$(line "$c" 'select(.kind == "Role") | .rules[].resourceNames[]')" = "postgres-substrate" ] \
        && ok "$variant: without the registry the store hands out the backup's Postgres role alone, to infrared alone" \
        || bad "$variant: without the registry the store hands out more than the backup's Postgres role"
    fi
  else
    ! holds_objects "$out/components/stores-credentials/backup.yaml" \
      && ok "$variant: no recipient (or no stores or backup bucket), no backups' Postgres role" \
      || bad "$variant: the backups' Postgres role is copied without backups"
  fi

  # A restore: with the stores, a backup bucket and a restore point, and only
  # then. Postgres starts empty, as on any install (the Infrared chart's
  # restore Job brings the backup's dumps back and marks postgres); the
  # stores-restore Application's one Job waits for that mark, then copies the
  # buckets back without overwriting and marks buckets; SeaweedFS waits for
  # postgres, Zot and Substrate for the buckets.
  restore_files="$(printf '%s\n' "$reg/components/stores-restore.yaml" "$out/components/seaweedfs/restore-wait.yaml" \
      "$out/components/zot/restore-wait.yaml" "$out/components/substrate/restore-wait.yaml"
    find "$out/components/stores-restore" -name '*.yaml')"
  if [ "$restoring" = true ]; then
    p="$work/$variant-built/postgres.yaml"
    c='select(.kind == "Cluster" and .metadata.name == "postgres")'
    [ "$(sel "$p" "$c | .spec.bootstrap | keys | join(\",\")")" = initdb ] && [ "$(sel "$p" "$c | .spec.bootstrap.initdb.database")" = seaweedfs ] \
      && [ -z "$(sel "$p" "$c | .spec.externalClusters // \"\"")" ] \
      && ok "$variant: a restore starts Postgres empty, with initdb, and recovers no archive" || bad "$variant: a restore's Postgres does not start empty"
    a="$reg/components/stores-restore.yaml"
    [ "$(sel "$a" '.metadata.name + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"] + " " + .metadata.labels["infrared.darkshift.io/layer"] + " " + .spec.project + " " + .spec.destination.namespace + " " + .spec.source.path')" \
        = "stores-restore 18 backups platform stores components/stores-restore" ] \
      && [ -z "$(sel "$a" '.metadata.finalizers[]?')" ] && [ -z "$(sel "$a" '.spec.syncPolicy.syncOptions[] | select(. == "CreateNamespace=true")')" ] \
      && ok "$variant: stores-restore Application (wave 18, layer backups, no finalizer, never makes stores)" \
      || bad "$variant: stores-restore Application missing or wrong"
    r="$work/$variant-built/stores-restore.yaml"
    job() { sel "$r" "select(.kind == \"Job\" and .metadata.name == \"$1\") | $2"; }
    jenv() { job "$1" ".spec.template.spec.$2[] | .env[] | select(.name == \"$3\") | (.value // .valueFrom.secretKeyRef.name)"; }
    wait_sh="$(job stores-restore '.spec.template.spec.initContainers[0].command[2]')"
    copy_sh="$(job stores-restore '.spec.template.spec.initContainers[1].command[2]')"
    # The copy outside: the S3 backend with the platform's backup key, or on
    # Google Cloud Storage rclone's own backend as the Job's ServiceAccount.
    if [ "$provider" = gcs ]; then
      outside_ok() {
        [ "$(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_TYPE)" = "google cloud storage" ] \
          && [ "$(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_ENV_AUTH) $(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_BUCKET_POLICY_ONLY) $(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_NO_CHECK_BUCKET)" = "true true true" ] \
          && [ -z "$(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_ACCESS_KEY_ID)$(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_SECRET_ACCESS_KEY)$(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_ENDPOINT)$(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_PROVIDER)" ]
      }
      outside_words="from Google Cloud Storage as the ServiceAccount stores-restore"
    else
      outside_ok() { [ "$(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_TYPE) $(jenv stores-restore initContainers RCLONE_CONFIG_OUTSIDE_ACCESS_KEY_ID)" = "s3 seaweedfs-backup" ]; }
      outside_words="with the platform's backup key"
    fi
    # shellcheck disable=SC2016 # the wait's own words, matched as they render
    [ "$(sel "$r" 'select(.kind == "Job" and .metadata.annotations["argocd.argoproj.io/hook"] == null) | .metadata.name' | tr '\n' ' ')" = "stores-restore " ] \
      && [ "$(job stores-restore '.metadata.annotations["argocd.argoproj.io/sync-wave"]')" = 0 ] \
      && [ -z "$(sel "$r" 'select(.kind == "Job" and .metadata.annotations["argocd.argoproj.io/hook"] == null) | .spec.ttlSecondsAfterFinished // ""')" ] \
      && [ "$(job stores-restore '.spec.template.spec.initContainers[].name' | tr '\n' ' ')" = "wait copy " ] \
      && [ "$(jenv stores-restore initContainers POINT) $(jenv stores-restore initContainers MARKER)" = "$restoring_point postgres" ] \
      && grep -qF 'jsonpath='"'"'{.data.point}'"'"' 2>/dev/null)" = "$POINT" ]' <<<"$wait_sh" \
      && grep -qF 'jsonpath="{.data.$MARKER}" 2>/dev/null)" ]' <<<"$wait_sh" && grep -q '^ *until marked; do$' <<<"$wait_sh" \
      && ! grep -q 'psql\|DROP OWNED' <<<"$wait_sh" \
      && grep -q -- '--ignore-existing' <<<"$copy_sh" && ! grep -qE 'rclone (sync|move|delete|purge)' <<<"$copy_sh" \
      && grep -qF 'if ! listed="$(rclone lsf --max-depth 1 "$SOURCE/$bucket")"; then' <<<"$copy_sh" && ! grep -q '2>/dev/null' <<<"$copy_sh" \
      && [ "$(jenv stores-restore initContainers BUCKETS)" = "${want_buckets% }" ] \
      && [ "$(jenv stores-restore initContainers SOURCE)" = "outside:$backup/${prefix:-$cluster}/seaweedfs/current" ] \
      && outside_ok && [ "$(jenv stores-restore initContainers RCLONE_CONFIG_SEAWEEDFS_ACCESS_KEY_ID)" = seaweedfs-s3-restore ] \
      && [ "$(jenv stores-restore containers POINT) $(jenv stores-restore containers MARKER)" = "$restoring_point buckets" ] \
      && [ "$(line "$r" 'select(.kind == "Role" and .metadata.name == "stores-restore") | .rules[] | (.resourceNames // [] | join(",")) + ":" + (.verbs | join(","))')" = ":create restore-stores:get,patch" ] \
      && [ "$(sel "$r" 'select(.kind == "Job" and .metadata.name == "stores-restore-wait") | .metadata.annotations["argocd.argoproj.io/hook"] + " " + (.spec.template.spec.containers[0].env[] | select(.name == "WAIT_SERVICES") | .value)')" = "PreSync stores/postgres-rw" ] \
      && ok "$variant: one Job, no index reset: it waits for the mark postgres, then copies every bucket back $outside_words without overwriting, a failed listing failing it, and marks buckets in stores/restore-stores for $restoring_point" \
      || bad "$variant: the stores' restore Job is wrong"
    # The waits: SeaweedFS for Postgres's records (the mark postgres), Zot and
    # Substrate for the buckets, each a PreSync hook reading that one ConfigMap
    # through a Role in stores.
    waits_want="seaweedfs:postgres" waits_got=""
    [ -n "$zot_addr" ] && waits_want="$waits_want zot:buckets"
    [ "$substrate" = true ] && waits_want="$waits_want substrate:buckets"
    for comp in seaweedfs zot substrate; do
      b="$work/$variant-built/$comp.yaml"
      [ -f "$b" ] || continue
      j='select(.kind == "Job" and .metadata.name == "'"$comp"'-restore-wait")'
      [ -n "$(sel "$b" "$j | .metadata.name")" ] || continue
      if [ "$(sel "$b" "$j | .metadata.annotations[\"argocd.argoproj.io/hook\"] + \" \" + .metadata.annotations[\"argocd.argoproj.io/sync-wave\"]")" = "PreSync -9" ] \
          && [ "$(sel "$b" "$j | .spec.template.spec.containers[0].env[] | select(.name == \"POINT\") | .value")" = "$restoring_point" ] \
          && [ "$(line "$b" "select(.kind == \"Role\" and .metadata.name == \"restore-wait-$comp\") | .metadata.namespace + \" \" + (.rules[] | (.resourceNames | join(\",\")) + \":\" + (.verbs | join(\",\")))")" = "stores restore-stores:get" ]; then
        waits_got="$waits_got $comp:$(sel "$b" "$j | .spec.template.spec.containers[0].env[] | select(.name == \"MARKER\") | .value")"
      fi
    done
    [ "${waits_got# }" = "$waits_want" ] \
      && ok "$variant: SeaweedFS waits for Postgres's records, and Zot and Substrate, where they run, for the buckets (${waits_got# })" \
      || bad "$variant: the restore's waits are '${waits_got# }', want '$waits_want'"
  else
    left="$(for f in $restore_files; do [ -f "$f" ] && holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: no restore, no object of one" || bad "$variant: restore objects rendered without a restore: $left"
  fi

  # Agent Substrate 1.0: all of it with Stores, Registry and SubstrateCapable,
  # none of it without.
  sub_files="$(for a in substrate-crds substrate-podcert substrate substrate-actors; do
      echo "$reg/components/$a.yaml"; find "$out/components/$a" -name '*.yaml'; done)"
  if [ "$substrate" = true ]; then
    sb="$work/$variant-built"
    sc="$sb/substrate-crds.yaml" sp="$sb/substrate-podcert.yaml" s="$sb/substrate.yaml" sa="$sb/substrate-actors.yaml"
    # Four Applications, waves 20 to 23, each labelled for the agent runtime
    # layer and each making its namespace; the CRDs' carries no finalizer, so
    # removing it leaves them, and labels no namespace (substrate does).
    for a in substrate-crds:20:ate-system:- substrate-podcert:21:podcertificate-controller-system:baseline \
        substrate:22:ate-system:privileged substrate-actors:23:ate-workers:privileged; do
      IFS=: read -r name wave ns pss <<<"$a"
      f="$reg/components/$name.yaml"
      fin="$(sel "$f" '.metadata.finalizers[]?')"
      created="$(sel "$f" '.spec.syncPolicy.syncOptions[] | select(. == "CreateNamespace=true")')"
      [ "$(sel "$f" '.metadata.name')" = "$name" ] && [ "$(sel "$f" '.metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "$wave" ] \
        && [ "$(sel "$f" '.metadata.labels["infrared.darkshift.io/layer"]')" = agent-runtime ] \
        && [ "$(sel "$f" '.spec.project')" = platform ] && [ "$(sel "$f" '.spec.destination.namespace')" = "$ns" ] \
        && [ "$(sel "$f" '.spec.source.path')" = "components/$name" ] && [ -n "$created" ] \
        && if [ "$pss" = - ]; then [ -z "$fin" ] && [ -z "$(sel "$f" '.spec.syncPolicy.managedNamespaceMetadata // ""')" ]; else [ "$fin" = resources-finalizer.argocd.argoproj.io ] \
          && [ "$(sel "$f" '.spec.syncPolicy.managedNamespaceMetadata.labels["pod-security.kubernetes.io/enforce"]')" = "$pss" ]; fi \
        && ok "$variant: $name Application (wave $wave, layer agent-runtime, namespace $ns$([ "$pss" = - ] && echo ", unlabelled, no finalizer" || echo ", Pod Security $pss"))" \
        || bad "$variant: $name Application missing or wrong"
    done
    layered="$(for f in "$reg"/components/*.yaml; do sel "$f" 'select(.metadata.labels["infrared.darkshift.io/layer"] == "agent-runtime") | .metadata.name'; done | sort | tr '\n' ' ')"
    [ "$layered" = "substrate substrate-actors substrate-crds substrate-podcert " ] \
      && ok "$variant: only Substrate's four Applications carry infrared.darkshift.io/layer: agent-runtime" \
      || bad "$variant: infrared.darkshift.io/layer: agent-runtime is on $layered"
    # The CRDs at ate.dev/v1 alone, the admission policy on SandboxConfigs at
    # v1, and the hook that retires the v1alpha1 CRDs: forward only, its RBAC
    # read CRDs and delete these three by name.
    [ "$(line "$sc" '.kind + "/" + .metadata.name' | tr ' ' '\n' | LC_ALL=C sort | tr '\n' ' ')" \
        = "ClusterRole/infrared-substrate-crds-retire ClusterRoleBinding/infrared-substrate-crds-retire CustomResourceDefinition/sandboxconfigs.ate.dev CustomResourceDefinition/workerpools.ate.dev Job/substrate-crds-retire ServiceAccount/substrate-crds-retire ValidatingAdmissionPolicy/sandboxconfig-assets ValidatingAdmissionPolicyBinding/sandboxconfig-assets " ] \
      && [ "$(line "$sc" 'select(.kind == "CustomResourceDefinition") | .metadata.name + ":" + ([.spec.versions[].name] | join(","))')" \
        = "sandboxconfigs.ate.dev:v1 workerpools.ate.dev:v1" ] \
      && [ "$(line "$sc" 'select(.kind == "ValidatingAdmissionPolicy") | .spec.matchConstraints.resourceRules[].apiVersions[]')" = v1 ] \
      && ok "$variant: substrate-crds holds the two CRDs at ate.dev/v1 alone, the SandboxConfig admission policy, and the hook that retires their v1alpha1" \
      || bad "$variant: substrate-crds holds the wrong objects"
    retire_sh="$(sel "$sc" 'select(.kind == "Job" and .metadata.name == "substrate-crds-retire") | .spec.template.spec.containers[0].command[2]')"
    jenv() { sel "$1" "select(.kind == \"$2\" and .metadata.name == \"$3\") | (.spec.template.spec // .spec.jobTemplate.spec.template.spec).containers[0].env[] | select(.name == \"$4\") | (.value // (.valueFrom.secretKeyRef.name + \"/\" + .valueFrom.secretKeyRef.key))"; }
    [ "$(sel "$sc" 'select(.kind == "Job") | .metadata.annotations["argocd.argoproj.io/hook"] + " " + .metadata.annotations["argocd.argoproj.io/sync-wave"] + " " + .metadata.namespace')" = "PreSync -9 ate-system" ] \
      && [ "$(line "$sc" 'select(.kind == "ClusterRole") | .rules[] | ((.resourceNames // ["*"]) | join(",")) + ":" + (.verbs | join(","))')" \
        = "*:get workerpools.ate.dev,sandboxconfigs.ate.dev,csidriverconfigs.ate.dev:delete" ] \
      && [ "$(jenv "$sc" Job substrate-crds-retire CRDS):$(jenv "$sc" Job substrate-crds-retire SERVED)" = "workerpools.ate.dev sandboxconfigs.ate.dev csidriverconfigs.ate.dev:v1" ] \
      && grep -qF '*" $SERVED "*)' <<<"$retire_sh" && grep -qF 'kubectl delete crd "$crd" --wait=false' <<<"$retire_sh" \
      && [ "$(grep -c 'kubectl delete' <<<"$retire_sh")" = 1 ] \
      && ok "$variant: a PreSync hook deletes only a Substrate CRD that does not serve ate.dev/v1, and waits for it to go" \
      || bad "$variant: the hook that retires the v1alpha1 CRDs is wrong"
    # Every image by digest; Substrate's own are upstream's release pins (by
    # the same tags and digests from .SubstrateRegistry), the hooks' tools
    # upstream's. Nothing is left to ko.
    pins="$(jq -r '.images[].ref' "$substrate_pins" | sed "s#^ghcr.io/agent-substrate/substrate/#$sub_reg/#" | sort -u)"
    images="$(for b in "$sc" "$sp" "$s" "$sa"; do
        sel "$b" '(.spec.template.spec // .spec.jobTemplate.spec.template.spec // {}) | ((.initContainers // []) + (.containers // []))[] | .image'
      done | sort -u)"
    unpinned="$(grep -vE '@sha256:[0-9a-f]{64}$' <<<"$images" || true)"
    strays="$(grep -E '^(ghcr.io/agent-substrate/substrate|'"$sub_reg"')/' <<<"$images" | grep -vxF "$pins" || true)"
    used="$(grep -E '^'"$sub_reg"'/' <<<"$images" | sed -E "s#^$sub_reg/([^:@]+).*#\\1#" | LC_ALL=C sort -u | tr '\n' ' ')"
    [ -z "$unpinned" ] && [ -z "$strays" ] \
      && [ "$used" = "ate-idp-server ateapi atecontroller atelet atenet envoy-dataplane objectstore-plugin podcertcontroller " ] \
      && [ -z "$(grep -rl 'ko://' "$out"/components/substrate* || true)" ] \
      && [ "$(jq -r '.substrate.tag + " " + .tag + " " + .registry' "$substrate_pins")" = "v1.1.0 v1.1.0 ghcr.io/agent-substrate/substrate" ] \
      && ok "$variant: every Substrate image by digest, upstream's v1.1.0 from scripts/substrate-images.json ($(wc -w <<<"$used" | tr -d ' ') of them), on $sub_reg" \
      || bad "$variant: Substrate's images: unpinned '$unpinned', not the pins '$strays', used '$used'"
    # From another registry, none of Substrate's images is left on ghcr.
    if [ -n "$sub_registry" ]; then
      [ -z "$(grep -lF 'ghcr.io/agent-substrate/substrate/' "$sc" "$sp" "$s" "$sa" || true)" ] \
        && ok "$variant: no Substrate image left on ghcr: all on $sub_registry" \
        || bad "$variant: a Substrate image is still pulled from ghcr, not $sub_registry"
    fi
    # Upstream's base less its GKE-only PodMonitoring.
    [ -z "$(grep -rlE '^kind: PodMonitoring|^apiVersion: monitoring.googleapis.com' "$out" "$sb" 2>/dev/null || true)" ] \
      && ok "$variant: no PodMonitoring (GKE Managed Prometheus)" || bad "$variant: a PodMonitoring is rendered"
    # Snapshots in SeaweedFS for the objectstore-plugin sidecars of the API and
    # atelet, never on the API or atelet themselves (both refuse to start so);
    # atelet's args upstream's with localhost images from the registry inside
    # the cluster, and GKE's image credential provider on GKE alone.
    ds='select(.kind == "DaemonSet" and .metadata.name == "atelet")'
    api='select(.kind == "Deployment" and .metadata.name == "ate-api-server")'
    s3env() { sel "$s" "$1 | .spec.template.spec.$2[] | select(.name == \"$3\") | .env[]? | select(.name | test(\"^(ATE_STORAGE_BACKEND|AWS_)\")) | .name + \"=\" + (.value // (.valueFrom.secretKeyRef.name + \"/\" + .valueFrom.secretKeyRef.key))" | sort | tr '\n' ' '; }
    want_env="$(printf '%s\n' ATE_STORAGE_BACKEND=s3 AWS_REGION=us-east-1 AWS_ENDPOINT_URL=http://seaweedfs-s3.stores.svc:8333 AWS_S3_USE_PATH_STYLE=true \
      AWS_ACCESS_KEY_ID=ate-s3-credentials-v1/AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY=ate-s3-credentials-v1/AWS_SECRET_ACCESS_KEY | sort | tr '\n' ' ')"
    args="$(line "$s" "$ds | .spec.template.spec.containers[0].args[]")"
    want_args="--localhost-registry-replacement=$zot_addr --grpc-server-cred-bundle=/run/podidentity.podcert.ate.dev/credential-bundle.pem"
    want_args="$want_args --client-ca-certs=/run/podidentity.podcert.ate.dev/trust-bundle.pem --ateapi-ca-file=/run/servicedns.podcert.ate.dev/trust-bundle.pem"
    want_args="$want_args --drain-delay=0s --drain-timeout=5m --objectstore-plugin-socket=/run/objectstore-plugin/node.sock"
    want_args="$want_args --image-cache-dir=/var/lib/ate/image-cache-v1"
    want_paths="/dev /var/lib/ate /var/lib/atelet /var/lib/kubelet/device-plugins /var/lib/kubelet/plugins"
    if [ "$cloud" = gcp ]; then
      want_args="--image-credential-provider-config=/run/image-credential-provider/config.yaml --image-credential-provider-bin-dir=/run/image-credential-provider/bin $want_args"
      want_paths="$want_paths /etc/srv/kubernetes/cri_auth_config.yaml /home/kubernetes/bin"
    fi
    [ "$(s3env "$ds" initContainers objectstore-plugin)" = "$want_env" ] && [ "$(s3env "$api" initContainers objectstore-plugin)" = "$want_env" ] \
      && [ -z "$(s3env "$ds" containers atelet)" ] && [ -z "$(s3env "$api" containers ate-api-server)" ] \
      && [ "$args" = "$want_args" ] \
      && [ "$(sorted "$s" "$ds | .spec.template.spec.volumes[] | select(.hostPath) | .hostPath.path")" = "$(words "$want_paths")" ] \
      && ok "$variant: the sidecars keep snapshots in ate-snapshots as ate-snapshots-v1; atelet pulls localhost images from $zot_addr$([ "$cloud" = gcp ] && echo ", and others as GKE's node")" \
      || bad "$variant: the snapshots' or atelet's image settings are wrong (atelet: $args)"
    # No version label at 1.0: atelet is one DaemonSet on every node, and no
    # CronJob labels nodes.
    [ "$(sel "$s" 'select(.kind == "DaemonSet") | .metadata.name')" = atelet ] \
      && [ -z "$(sel "$s" "$ds | .spec.template.spec.nodeSelector[\"ate.dev/substrate-version\"] // \"\"")" ] \
      && ! grep -rq 'ate.dev/substrate-version' "$out"/components/substrate* \
      && [ -z "$(sel "$s" 'select(.kind == "CronJob") | .metadata.name')" ] \
      && ok "$variant: one atelet DaemonSet on every node, no version label and no CronJob labelling nodes" \
      || bad "$variant: a version label, a suffixed atelet or the node-labels CronJob is still rendered"
    # Records on the platform's Postgres as the two v1 logins, snapshots as the
    # S3 identity ate-snapshots-v1, both copied through infrared-stores; the
    # API's settings as ate-setup writes them; nothing copied of what Substrate
    # before 1.0 used.
    es() { sel "$s" "select(.kind == \"ExternalSecret\" and .metadata.name == \"$1\") | .spec.secretStoreRef.name + \" \" + ([.spec.data[]? | .secretKey + \"=\" + .remoteRef.key + \"/\" + .remoteRef.property] | join(\",\"))"; }
    dsn='select(.kind == "ExternalSecret" and .metadata.name == "ate-api-server-secret-envvars") | .spec.target.template.data'
    [ "$(es ate-s3-credentials-v1)" = "infrared-stores AWS_ACCESS_KEY_ID=seaweedfs-s3-ate-snapshots-v1/AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY=seaweedfs-s3-ate-snapshots-v1/AWS_SECRET_ACCESS_KEY" ] \
      && [ "$(es ate-api-server-secret-envvars)" = "infrared-stores owner=postgres-substrate-v1-owner-user/password,readwrite=postgres-substrate-v1-readwrite-user/password" ] \
      && [ "$(sel "$s" "$dsn | .ATE_API_POSTGRES_OWNER_CONNECTION_STRING")" = 'postgresql://substrate_v1_owner_user:{{ .owner }}@postgres-rw.stores.svc:5432/substrate_v1?sslmode=require' ] \
      && [ "$(sel "$s" "$dsn | .ATE_API_POSTGRES_READ_WRITE_CONNECTION_STRING")" = 'postgresql://substrate_v1_readwrite_user:{{ .readwrite }}@postgres-rw.stores.svc:5432/substrate_v1?sslmode=require' ] \
      && [ "$(sel "$s" "$dsn | keys | join(\" \")")" = "ATE_API_POSTGRES_OWNER_CONNECTION_STRING ATE_API_POSTGRES_READ_WRITE_CONNECTION_STRING ATE_API_POSTGRES_SCHEMA" ] \
      && [ "$(sel "$s" "$dsn | .ATE_API_POSTGRES_SCHEMA")" = substrate ] \
      && [ "$(sel "$s" 'select(.kind == "ConfigMap" and .metadata.name == "ate-api-server-envvars") | .data | to_entries | map(.key + "=" + .value) | join(" ")')" \
        = "ATE_API_ACTOR_JWT_ISSUER=https://idp.ate-system.svc ATE_API_POSTGRES_OWNER_ROLE=substrate_v1_owner ATE_API_POSTGRES_READ_WRITE_ROLE=substrate_v1_readwrite ATE_API_SNAPSHOT_LOCATION=s3://ate-snapshots/v1 ATE_API_SNAPSHOT_TRANSFER_SERVICE_ACCOUNT=" ] \
      && [ "$(sel "$s" 'select(.kind == "ConfigMap" and .metadata.name == "ate-api-config") | .data["apiconfig.textproto"]')" = $'logging: {\n  level: "info"\n}' ] \
      && [ "$(line "$s" 'select(.kind == "ConfigMap" and (.metadata.name | test("^ate-(api-config|api-server-envvars|otel-config)$"))) | .metadata.name + ":" + .metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "ate-api-config:-1 ate-api-server-envvars:-1 ate-otel-config:-1" ] \
      && [ -z "$(sel "$s" 'select(.kind == "ExternalSecret" and .metadata.name == "ate-s3-credentials") | .metadata.name')" ] \
      && ! grep -qxE 'postgres-substrate|seaweedfs-s3-ate-snapshots' <<<"$(sel "$s" 'select(.kind == "ExternalSecret") | .spec.data[]?.remoteRef.key')" \
      && ok "$variant: Substrate 1.0's records in substrate_v1 as its two logins, its snapshots at s3://ate-snapshots/v1 as ate-snapshots-v1, through infrared-stores" \
      || bad "$variant: Substrate's Postgres or S3 credentials, or the API's settings, are wrong"
    # The callers: the API's one bootstrap owner and the router's one client are
    # Infrared's operator; the identity provider is the issuer the API mints as.
    arg() { sel "$s" "select(.kind == \"Deployment\" and .metadata.name == \"$1\") | .spec.template.spec.containers[0].args[] | select(test(\"^$2=\"))"; }
    [ "$(arg ate-api-server --authz-bootstrap-owners)" = "--authz-bootstrap-owners=system:serviceaccount:infrared:infrared-operator" ] \
      && [ "$(arg atenet-router --ingress-allowed-spiffe-ids)" = "--ingress-allowed-spiffe-ids=spiffe://cluster.local/ns/infrared/sa/infrared-operator" ] \
      && [ "$(arg ate-idp-server --issuer)" = "--issuer=https://idp.ate-system.svc" ] \
      && [ "$(sel "$s" 'select(.kind == "Deployment" and .metadata.name == "atenet-router") | .spec.template.spec.containers[] | select(.name == "envoy") | .livenessProbe | .httpGet.path + " " + .httpGet.port + " " + (.periodSeconds * .failureThreshold | tostring)')" = "/ready envoy-metrics 120" ] \
      && [ "$(arg ate-api-server --snapshot-location)" = "--snapshot-location=@env" ] \
      && [ -z "$(sel "$s" 'select(.kind == "Deployment") | .spec.template.spec.containers[].args[]? | select(test("^--preview"))')" ] \
      && ok "$variant: the API's one bootstrap owner and the router's one client are Infrared's operator; the identity provider serves the API's issuer; the router's Envoy restarts after two minutes unready; no preview gate" \
      || bad "$variant: the API's owner, the router's allowlist or the identity provider's issuer is wrong"
    # The -v1 pools on the API, the identity provider and the egress gateway;
    # the egress CA under upstream's name; no pod certificate with
    # userAnnotations (the bundled Postgres's logins, never read here); the
    # egress gateway with no credential provider, and none deployed.
    vol() { sel "$s" "select(.kind == \"Deployment\" and .metadata.name == \"$1\") | .spec.template.spec.volumes[] | select(.name == \"$2\") | (.secret.secretName // .projected.sources[0].secret.name)"; }
    [ "$(vol ate-api-server actor-id-jwt-pool) $(vol ate-api-server actor-id-ca-pool) $(vol ate-idp-server actor-id-jwt-pool)" = "actor-id-jwt-pool-v1 actor-id-ca-pool-v1 actor-id-jwt-pool-v1" ] \
      && [ "$(vol atenet-egress actor-id-ca-certs) $(vol atenet-egress ca-state)" = "actor-id-ca-certs-v1 egress-mitm-ca-pool" ] \
      && [ -z "$(sel "$s" "$api | .spec.template.spec.volumes[] | select(.name == \"postgres\") | .name")" ] \
      && [ -z "$(sel "$s" "$api | .spec.template.spec.containers[0].volumeMounts[] | select(.mountPath == \"/run/postgres.podcert.ate.dev\") | .name")" ] \
      && ! grep -q userAnnotations "$s" \
      && [ -z "$(sel "$s" 'select(.kind == "Deployment" and .metadata.name == "atenet-egress") | .spec.template.spec.containers[].args[]? | select(test("^--credential-provider"))')" ] \
      && [ -z "$(sel "$s" 'select(.metadata.name | test("credential-provider")) | .kind')" ] \
      && ! grep -q '#ATE_EGRESS_INJECT_FLAGS' "$out/components/substrate/atenet-egress.yaml" \
      && ok "$variant: the API, the identity provider and the egress gateway use the -v1 pools and egress-mitm-ca-pool; no userAnnotations; no credential provider" \
      || bad "$variant: the pools, the API's volumes or the egress gateway's credential provider are wrong"
    # The egress gateway never dials loopback, link-local or the clouds'
    # metadata servers, by name or by address, even for a policy's "*"
    # (upstream's settings since v1.0.1, workspace TODO 1403): every use of Envoy's
    # name cache carries the refusal. And the pod names its settings' checksum,
    # so a change to them restarts it.
    egress_cm='select(.kind == "ConfigMap" and .metadata.name == "atenet-egress") | .data'
    egress_sum="$(yq -N -o json -I0 "$egress_cm" "$s" | jq -cS . | sha256)"
    egress_refused="$(sel "$s" "$egress_cm | .[\"envoy.yaml\"]" | yq -N -r 'explode(.) | .. | select(tag == "!!map" and has("dns_cache_config"))
      | .dns_cache_config | (.resolved_address_filter.ranges // []) | map(.address_prefix + "/" + (.prefix_len | tostring)) | join(" ")' | sort | uniq -c | sed 's/^ *//')"
    [ "$egress_refused" = "8 0.0.0.0/8 127.0.0.0/8 169.254.0.0/16 ::/128 ::1/128 fe80::/10 ::ffff:0.0.0.0/104 ::ffff:127.0.0.0/104 ::ffff:169.254.0.0/112 64:ff9b::0.0.0.0/104 64:ff9b::127.0.0.0/104 64:ff9b::169.254.0.0/112 fd20:ce::254/128 fd20:ce::252/128 fd00:ec2::254/128 fd00:ec2::23/128" ] \
      && ok "$variant: the egress gateway dials no loopback, link-local or metadata address, on each of its 8 ways out" \
      || bad "$variant: a way out of the egress gateway can dial the metadata server (uses, refused ranges): $egress_refused"
    [ "$(sel "$s" 'select(.kind == "Deployment" and .metadata.name == "atenet-egress") | .spec.template.metadata.annotations["infrared.darkshift.io/egress-settings"]')" = "$egress_sum" ] \
      && ok "$variant: the egress gateway's pod names its settings' checksum, so new settings restart it" \
      || bad "$variant: the egress gateway would keep its old settings: set infrared.darkshift.io/egress-settings to $egress_sum in components/substrate/kustomization.yaml.tmpl"
    # gVisor: a new sandbox starts on 20261207.3 (workspace TODO 1403), by
    # checksum; no earlier version can be used.
    [ "$(sel "$s" 'select(.kind == "SandboxConfig" and .metadata.name == "gvisor-default") | .spec | .defaultVersion as $d | .versions[] | select(.name == $d)
        | .assets | to_entries[] | .key + " " + (.value.gvisor.url | split("/") | .[5]) + " " + .value.gvisor.sha256[0:12]')" \
        = "amd64 20261207.3 726ecf696617"$'\n'"arm64 20261207.3 b5eb766639df" ] \
      && [ "$(line "$s" 'select(.kind == "SandboxConfig" and .metadata.name == "gvisor-default") | .spec.versions[] | .name + "=" + .state')" = "v6=Disabled v7=Disabled v9=Enabled" ] \
      && ok "$variant: gVisor 20261207.3, and every earlier version disabled" \
      || bad "$variant: gvisor-default does not start new sandboxes on the fixed gVisor alone"
    # The pull secret: copied to each namespace that pulls, and on every pod.
    if [ -n "$pull_secret" ]; then
      copies="$(for b in "$sp" "$s" "$sa"; do sel "$b" "select(.kind == \"ExternalSecret\" and .metadata.name == \"$pull_secret\") | .metadata.namespace + \":\" + .spec.secretStoreRef.name + \":\" + .spec.dataFrom[0].extract.key + \":\" + .spec.target.template.type"; done | sort | tr '\n' ' ')"
      want_ns="ate-system ate-workers podcertificate-controller-system"
      want_copies="$(for n in $want_ns; do echo "$n:infrared-platform:$pull_secret:kubernetes.io/dockerconfigjson"; done | tr '\n' ' ')"
      nopull="$(for b in "$sp" "$s"; do sel "$b" "select(.kind == \"Deployment\" or .kind == \"DaemonSet\") | select((.spec.template.spec.imagePullSecrets // []) | map(.name) | contains([\"$pull_secret\"]) | not) | .metadata.name"; done)"
      [ "$copies" = "$want_copies" ] && [ -z "$nopull" ] \
        && ok "$variant: $pull_secret copied to Substrate's namespaces ($want_ns) through infrared-platform, and every Substrate pod pulls with it" \
        || bad "$variant: Substrate's pull secret is not everywhere it pulls (copies: $copies; without it: $nopull)"
    else
      [ -z "$(for b in "$sp" "$s" "$sa"; do sel "$b" 'select(.kind == "ExternalSecret" and .spec.secretStoreRef.name == "infrared-platform") | .metadata.name'; done)" ] \
        && [ -z "$(for b in "$sp" "$s" "$sa"; do sel "$b" '(.spec.template.spec // {}).imagePullSecrets[]?.name, .imagePullSecrets[]?.name'; done)" ] \
        && ok "$variant: the install names no pull secret: none copied, none used" || bad "$variant: a pull secret is used though the install names none"
    fi
    # The fence: only Infrared's operator, Substrate itself and the platform's
    # jobs reach the API; only the operator and the jobs reach the router, on
    # its two TLS ports.
    op='{"namespaceSelector": {"matchLabels": {"kubernetes.io/metadata.name": "infrared"}}, "podSelector": {"matchLabels": {"app.kubernetes.io/name": "infrared", "app.kubernetes.io/component": "operator"}}}'
    client='{"podSelector": {"matchLabels": {"infrared.darkshift.io/substrate-client": "true"}}}'
    metrics='{"from": [{"namespaceSelector": {"matchLabels": {"kubernetes.io/metadata.name": "monitoring"}}}], "ports": [{"protocol": "TCP", "port": 9090}]}'
    want_api="{\"podSelector\": {\"matchLabels\": {\"app\": \"ate-api-server\"}}, \"policyTypes\": [\"Ingress\"], \"ingress\": [{\"from\": [$op, {\"podSelector\": {\"matchExpressions\": [{\"key\": \"app\", \"operator\": \"In\", \"values\": [\"atelet\", \"atenet-router\", \"atenet-egress\", \"ate-controller\"]}]}}, $client], \"ports\": [{\"protocol\": \"TCP\", \"port\": 443}]}, $metrics]}"
    want_router="{\"podSelector\": {\"matchLabels\": {\"app\": \"atenet-router\"}}, \"policyTypes\": [\"Ingress\"], \"ingress\": [{\"from\": [$op, $client], \"ports\": [{\"protocol\": \"TCP\", \"port\": 8443}, {\"protocol\": \"TCP\", \"port\": 8444}]}, $metrics]}"
    np() { sel "$s" "select(.kind == \"NetworkPolicy\" and .metadata.name == \"$1\") | .spec" | yq -p yaml -o json -I0 'sort_keys(..)'; }
    [ "$(np ate-api-server)" = "$(yq -p json -o json -I0 'sort_keys(..)' <<<"$want_api")" ] \
      && [ "$(np atenet-router)" = "$(yq -p json -o json -I0 'sort_keys(..)' <<<"$want_router")" ] \
      && [ "$(line "$s" 'select(.kind == "NetworkPolicy" and .metadata.name != "infrared-fence") | .metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "-3 -3" ] \
      && [ "$(sel "$s" 'select(.kind == "Service" and .metadata.name == "atenet-router") | .spec.ports[] | .name + ":" + (.port | tostring) + ">" + (.targetPort | tostring)' | tr '\n' ' ')" = "https:443>8443 connect-tls:8444>8444 " ] \
      && ok "$variant: NetworkPolicies admit only Infrared's operator, Substrate and the platform's jobs to the API, and only the operator and the jobs to the router's TLS ports" \
      || bad "$variant: Substrate's NetworkPolicies are wrong"
    # What Substrate's installer does by hand, in hooks, each safe to run again:
    # the CAs and pools made once, the waits, the grants.
    hook() { sel "$1" "select(.kind == \"Job\" and .metadata.name == \"$2\") | .metadata.annotations[\"argocd.argoproj.io/hook\"] + \" \" + .metadata.annotations[\"argocd.argoproj.io/sync-wave\"]"; }
    openssl="$(for b in "$sp" "$s"; do sel "$b" 'select(.kind == "Job") | .spec.template.spec.initContainers[]? | select(.name == "generate") | .image'; done | sort -u)"
    gen_sh="$(sel "$s" 'select(.kind == "Job" and .metadata.name == "substrate-prepare") | .spec.template.spec.initContainers[0].command[2]')"
    prep_sh="$(sel "$s" 'select(.kind == "Job" and .metadata.name == "substrate-prepare") | .spec.template.spec.containers[0].command[2]')"
    grants_sh="$(sel "$s" 'select(.kind == "Job" and .metadata.name == "substrate-grants") | .spec.template.spec.containers[0].command[2]')"
    grants_sql_ok=true
    # shellcheck disable=SC2016 # the hook's own words, matched as they render
    for stmt in 'SET ROLE $OWNER;' 'REVOKE CREATE ON SCHEMA public FROM PUBLIC;' 'REVOKE ALL ON SCHEMA $SCHEMA FROM PUBLIC;' \
        'GRANT USAGE ON SCHEMA $SCHEMA TO $READWRITE;' \
        'ALTER DEFAULT PRIVILEGES FOR ROLE $OWNER IN SCHEMA $SCHEMA GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO $READWRITE;' \
        'ALTER DEFAULT PRIVILEGES FOR ROLE $OWNER IN SCHEMA $SCHEMA GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO $READWRITE;' \
        'ALTER DEFAULT PRIVILEGES FOR ROLE $OWNER IN SCHEMA $SCHEMA GRANT EXECUTE ON ROUTINES TO $READWRITE;' \
        'ALTER DEFAULT PRIVILEGES FOR ROLE $OWNER IN SCHEMA $SCHEMA GRANT USAGE ON TYPES TO $READWRITE;'; do
      grep -qxF "$stmt" <<<"$grants_sh" || grants_sql_ok=false
    done
    [ "$(hook "$sp" substrate-podcert-prepare)" = "PreSync -9" ] && [ "$(hook "$s" substrate-prepare)" = "PreSync -9" ] \
      && [ "$(hook "$s" substrate-grants)" = "Sync -1" ] && [ "$(hook "$sa" substrate-actors-wait)" = "PreSync -9" ] \
      && grep -qE '^docker\.io/alpine/openssl:[0-9.]+@sha256:[0-9a-f]{64}$' <<<"$openssl" \
      && [ "$(line "$sp" 'select(.kind == "Role" and .metadata.name == "substrate-podcert-prepare") | .rules[0].resourceNames[]')" = "service-dns-ca-pool pod-identity-ca-pool postgres-ca-pool" ] \
      && [ "$(line "$s" 'select(.kind == "Role" and .metadata.name == "substrate-prepare") | .rules[0].resourceNames[]')" = "actor-id-jwt-pool-v1 actor-id-ca-pool-v1 actor-id-ca-certs-v1 egress-mitm-ca-pool" ] \
      && grep -qF 'ca actor-id-ca-pool-v1' <<<"$gen_sh" && grep -qF 'ca egress-mitm-ca-pool' <<<"$gen_sh" \
      && [ "$(grep -c -- '-algorithm EC -pkeyopt ec_paramgen_curve:P-256 -pkeyopt ec_param_enc:named_curve' <<<"$gen_sh")" = 2 ] \
      && ! grep -q 'ed25519' <<<"$gen_sh" && ! grep -q 'actorIdentityJWTProvider' <<<"$prep_sh" \
      && ! grep -q 'kubectl label' <<<"$prep_sh" \
      && [ "$(jenv "$s" Job substrate-prepare WAIT_CRDS)" = "workerpools.ate.dev@v1 sandboxconfigs.ate.dev@v1 externalsecrets.external-secrets.io" ] \
      && [ "$(jenv "$s" Job substrate-prepare WAIT_SERVICES)" = "stores/postgres-rw stores/seaweedfs-s3" ] \
      && [ "$(jenv "$s" Job substrate-prepare WAIT_BUNDLES)" = "servicedns.podcert.ate.dev:identity:primary-bundle podidentity.podcert.ate.dev:identity:primary-bundle postgres.podcert.ate.dev:identity:primary-bundle" ] \
      && [ "$(jenv "$s" Job substrate-grants DSN)" = "ate-api-server-secret-envvars/ATE_API_POSTGRES_OWNER_CONNECTION_STRING" ] \
      && [ "$(jenv "$s" Job substrate-grants OWNER) $(jenv "$s" Job substrate-grants READWRITE) $(jenv "$s" Job substrate-grants SCHEMA)" = "substrate_v1_owner substrate_v1_readwrite substrate" ] \
      && [ "$(sel "$s" 'select(.kind == "Job" and .metadata.name == "substrate-grants") | .spec.template.spec.containers[0].image')" \
        = "$(sel "$sb/postgres.yaml" 'select(.kind == "Cluster" and .metadata.name == "postgres") | .spec.imageName')" ] \
      && [ "$(sel "$s" 'select(.kind == "Job" and .metadata.name == "substrate-grants") | .spec.template.spec.automountServiceAccountToken')" = false ] \
      && [ "$grants_sql_ok" = true ] \
      && [ "$(jenv "$sa" Job substrate-actors-wait WAIT_SERVICES)" = "ate-system/api ate-system/atenet-router registry/zot" ] \
      && grep -qw 'workerpools.ate.dev@v1' <<<"$(jenv "$sa" Job substrate-actors-wait WAIT_CRDS)" \
      && ok "$variant: the CAs and pools made once before their consumers (PreSync), the P-256 ones as upstream makes them, the grants after the DSNs and before the API (Sync -1), each after its waits" \
      || bad "$variant: Substrate's hooks are wrong"
    # No test actors at 1.0, whatever substrate-test-actors says: no
    # ActorTemplate, no copy of their images, nothing in registry; and no
    # WorkerPool but the agents', with runner.actors (AgentPool).
    [ -z "$(sel "$sa" 'select(.kind == "WorkerPool" and .metadata.name != "agents") | .metadata.name')" ] \
      && [ -z "$(for b in "$s" "$sa"; do sel "$b" 'select((.kind == "ConfigMap" and .metadata.name == "substrate-actor-templates") or (.kind == "Job" and (.metadata.name == "substrate-images" or .metadata.name == "substrate-templates"))) | .metadata.name'; done)" ] \
      && [ -z "$(sel "$sa" 'select(.metadata.namespace == "registry") | .kind')" ] \
      && [ -z "$(sel "$sa" 'select(.kind == "ServiceAccount" and .metadata.name == "default") | .metadata.name')" ] \
      && [ ! -e "$out/components/substrate-actors/images.yaml" ] && [ ! -e "$out/components/substrate-actors/templates.yaml" ] \
      && ok "$variant: no test actors at Substrate 1.0$([ "$test_actors" = true ] || echo ", substrate-test-actors or not"): no ActorTemplate, no copy of images, nothing in registry, no WorkerPool but the agents'" \
      || bad "$variant: a WorkerPool other than the agents' or something of Substrate's test actors still renders"
    # The agents' WorkerPool (runner.actors): with AgentPool, gVisor workers of
    # upstream's ateworker-gvisor, by the digest scripts/substrate-images.json
    # pins, from the install's Substrate registry, labelled for the operator's
    # templates, on the pool's nodes with its tolerations and sizes, pulling
    # with the install's pull secret through a ServiceAccount of their own; and
    # atelet tolerating the pool's taints too. Without it, no pool and no
    # change to atelet.
    pool='select(.kind == "WorkerPool" and .metadata.name == "agents")'
    atelet_tol="$(line "$s" 'select(.kind == "DaemonSet" and .metadata.name == "atelet") | .spec.template.spec.tolerations[] | (.key // "*") + "=" + (.value // "") + ":" + (.effect // "")')"
    if [ -z "$agent_pool" ]; then
      [ -z "$(sel "$sa" "$pool | .metadata.name")" ] && ! holds_objects "$out/components/substrate-actors/workers.yaml" \
        && [ "$atelet_tol" = "ate.dev/sandboxClass=:NoSchedule cloud.google.com/compute-class=:NoSchedule" ] \
        && ok "$variant: no agents' WorkerPool without runner.actors, and atelet tolerates upstream's taints alone" \
        || bad "$variant: an agents' WorkerPool, or atelet's tolerations, without runner.actors"
    else
      worker_ref="$(jq -r '.images["ateworker-gvisor"].ref' "$substrate_pins")"
      want_image="${sub_registry:-ghcr.io/agent-substrate/substrate}/${worker_ref#ghcr.io/agent-substrate/substrate/}"
      [ "$(line "$sa" "$pool | (.metadata.namespace, .metadata.labels[\"infrared.darkshift.io/worker-pool\"], .spec.replicas, .spec.workerImage, .spec.sandboxClasses[].name)")" \
          = "ate-workers agents $(jq -r .Workers <<<"$agent_pool") $want_image gvisor" ] \
        && [ "$(line "$sa" "$pool | .spec.template | ((.nodeSelector | to_entries[] | .key + \"=\" + .value), (.tolerations[] | .key + \"=\" + .value + \":\" + .effect + \" \" + .operator))")" \
          = "darkshift.io/pool=ci darkshift.io/pool=ci:NoSchedule Equal" ] \
        && [ "$(line "$sa" "$pool | .spec.template.resources | (.limits.cpu, .limits.memory, .requests.cpu, .requests.memory)")" = "2500m 9Gi 625m 2304Mi" ] \
        && [ "$(line "$sa" "$pool | .spec.template.serviceAccountName")" = agents-worker ] \
        && [ "$(line "$sa" 'select(.kind == "ServiceAccount" and .metadata.name == "agents-worker") | .metadata.namespace + " " + .imagePullSecrets[0].name')" = "ate-workers $pull_secret" ] \
        && [ "$atelet_tol" = "ate.dev/sandboxClass=:NoSchedule cloud.google.com/compute-class=:NoSchedule darkshift.io/pool=ci:NoSchedule" ] \
        && ok "$variant: the WorkerPool agents: $(jq -r .Workers <<<"$agent_pool") gVisor workers of $want_image on the pool's nodes, pulling as agents-worker, and atelet tolerating the pool's taint" \
        || bad "$variant: the agents' WorkerPool or atelet's tolerations are wrong"
      # Elastic (MaxWorkers): the Application leaves the pool's replicas to
      # the operator, ignored and kept on a sync, and no worker pod is the
      # cluster autoscaler's to evict. Fixed: neither, as before.
      app="$reg/components/substrate-actors.yaml"
      ignored="$(line "$app" '.spec.ignoreDifferences[]? | .group + "/" + .kind + " " + .namespace + "/" + .name + " " + (.jsonPointers | join(","))')"
      respects="$(line "$app" '.spec.syncPolicy.syncOptions[] | select(. == "RespectIgnoreDifferences=true")')"
      evict="$(line "$sa" "$pool | .spec.template.annotations[\"cluster-autoscaler.kubernetes.io/safe-to-evict\"] // \"\"")"
      if [ "$(jq -r '.MaxWorkers // 0' <<<"$agent_pool")" -gt 0 ]; then
        [ "$ignored" = "ate.dev/WorkerPool ate-workers/agents /spec/replicas" ] && [ "$respects" = "RespectIgnoreDifferences=true" ] \
          && [ "$evict" = false ] \
          && ok "$variant: the WorkerPool agents elastic: its replicas the operator's (ignored, kept on a sync), from $(jq -r .Workers <<<"$agent_pool") until it sizes them, and its workers not the autoscaler's to evict" \
          || bad "$variant: the elastic agents' WorkerPool: ignoreDifferences '$ignored', '$respects', safe-to-evict '$evict'"
      else
        [ -z "$ignored" ] && [ -z "$respects" ] && [ -z "$evict" ] \
          && ok "$variant: the WorkerPool agents fixed: its replicas Argo CD's, as before" \
          || bad "$variant: a fixed agents' WorkerPool with an elastic one's ignoreDifferences '$ignored', '$respects' or safe-to-evict '$evict'"
      fi
    fi
  else
    left="$(for f in $sub_files; do holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: Substrate is off, no objects of it" || bad "$variant: Substrate objects rendered without Stores, Registry and SubstrateCapable: $left"
  fi

  # Infrared's code index: all of it with the image registry and its pin, none
  # of it without.
  ci_files="$(printf '%s\n' "$reg/components/code-index.yaml"; find "$out/components/code-index" -name '*.yaml')"
  if [ "$code_index" = true ]; then
    a="$reg/components/code-index.yaml" b="$work/$variant-built/code-index.yaml"
    d='select(.kind == "Deployment" and .metadata.name == "code-index")'
    want_image="$image_registry/infrared-codeindex${pin_tag:+:$pin_tag}${pin_digest:+@$pin_digest}"
    [ "$(sel "$a" '[.metadata.name, .metadata.annotations["argocd.argoproj.io/sync-wave"], .metadata.labels["infrared.darkshift.io/layer"],
          .spec.project, .spec.source.path, .spec.destination.namespace,
          .spec.syncPolicy.managedNamespaceMetadata.labels["pod-security.kubernetes.io/enforce"]] | join(" ")')" \
        = "code-index 41 infrared platform components/code-index code-index restricted" ] \
      && yq -N -e '.spec.syncPolicy.syncOptions[] | select(. == "CreateNamespace=true")' "$a" >/dev/null \
      && ok "$variant: code-index Application (wave 41, layer infrared, namespace code-index, Pod Security restricted)" \
      || bad "$variant: the code-index Application is wrong"
    [ "$(line "$b" "$d | (.spec.replicas, .spec.strategy.type, (.spec.template.spec.containers[].name))")" = "1 Recreate code zoekt" ] \
      && [ "$(sel "$b" "$d | .spec.template.spec.containers[].image" | grep -v '^$' | sort -u)" = "$want_image" ] \
      && [ "$(line "$b" "$d | .spec.template.spec | (.securityContext.runAsNonRoot, .securityContext.seccompProfile.type, .automountServiceAccountToken)")" = "true RuntimeDefault false" ] \
      && [ "$(sel "$b" "$d | .spec.template.spec.containers[] | [.securityContext.readOnlyRootFilesystem, .securityContext.allowPrivilegeEscalation, .securityContext.capabilities.drop[0], (.resources.limits.memory != null)] | join(\" \")" | grep -v '^$' | sort -u)" = "true false ALL true" ] \
      && [ "$(line "$b" "$d | .spec.template.spec.volumes[] | select(.name == \"cache\") | .emptyDir.sizeLimit")" = 40Gi ] \
      && [ "$(line "$b" "$d | .spec.template.spec.volumes[] | select(.name == \"settings\" or .name == \"sources\") | (.configMap.name // .secret.secretName) + \":\" + ((.configMap.optional // .secret.optional) | tostring)")" = "code-index-settings:true code-index-sources:true" ] \
      && [ "$(line "$b" "$d | .spec.template.spec.volumes[] | select(.name == \"credentials\") | ((.projected.defaultMode | tostring), (.projected.sources[].secret | .name + \":\" + (.optional | tostring) + \":\" + ([.items[]? | .key + \">\" + .path] | join(\",\"))))")" \
        = "256 code-index-credentials:true: code-index-git-credentials:true:git-host>git-host,git-username>git-username,git-password>git-password,git-mirrors>git-mirrors" ] \
      && [ "$(sel "$b" "$d | .spec.template.spec.containers[] | select(.name == \"code\") | .readinessProbe.httpGet.path + \" \" + (.ports[0].containerPort | tostring)")" = "/readyz 8080" ] \
      && [ "$(line "$b" "$d | .spec.template.spec.containers[] | select(.name == \"zoekt\") | .args[]")" = "zoekt-webserver -index /cache/index -listen 127.0.0.1:6070" ] \
      && ok "$variant: the code index runs one replica, not root, read-only, from $want_image, its cache on an emptyDir, Zoekt on the pod's loopback" \
      || bad "$variant: the code index's Deployment is wrong"
    [ "$(line "$b" 'select(.kind == "Service" and .metadata.name == "code-index") | (.spec.type, (.spec.ports[] | (.port | tostring) + ">" + .targetPort), .spec.selector["app.kubernetes.io/name"])')" = "ClusterIP 8080>http code-index" ] \
      && [ "$(line "$b" 'select(.kind == "NetworkPolicy" and .metadata.name == "code-index") | (.spec.policyTypes[], (.spec.ingress | length | tostring),
          (.spec.ingress[0].from[] | (.namespaceSelector.matchLabels["kubernetes.io/metadata.name"]) + " " + (.podSelector.matchLabels | to_entries | map(.key + "=" + .value) | join(","))),
          (.spec.ingress[0].ports[] | .port | tostring))')" \
        = "Ingress 1 infrared app.kubernetes.io/component=api,app.kubernetes.io/name=infrared 8080" ] \
      && ok "$variant: Service code-index on 8080, which only infrared-api's pods reach" \
      || bad "$variant: the code index's Service or NetworkPolicy is wrong"
    # Its record and its GitHub App: copied from the install's
    # infrared-platform-tokens, key for key, into the two Secrets the pod
    # mounts, in wave -1 after a wait for the store.
    es() { line "$b" "select(.kind == \"ExternalSecret\" and .metadata.name == \"$1\") | (.metadata.namespace, .metadata.annotations[\"argocd.argoproj.io/sync-wave\"],
        .spec.secretStoreRef.kind + \"/\" + .spec.secretStoreRef.name, .spec.target.name, .spec.target.creationPolicy,
        (.spec.data[] | .secretKey + \"<\" + .remoteRef.key + \"/\" + .remoteRef.property))"; }
    [ "$(es code-index-settings)" = "code-index -1 ClusterSecretStore/infrared-platform code-index-settings Owner knowledge-url<infrared-platform-tokens/code-index-knowledge-url knowledge-ref<infrared-platform-tokens/code-index-knowledge-ref" ] \
      && [ "$(es code-index-credentials)" = "code-index -1 ClusterSecretStore/infrared-platform code-index-credentials Owner github-app-id<infrared-platform-tokens/code-index-github-app-id github-app-installation-id<infrared-platform-tokens/code-index-github-app-installation-id github-app-private-key<infrared-platform-tokens/code-index-github-app-private-key" ] \
      && [ "$(line "$b" "$d | .spec.template.spec.containers[] | select(.name == \"code\") | [(.env[] | select(.name == \"CODEINDEX_SETTINGS\" or .name == \"CODEINDEX_CREDENTIALS\" or .name == \"CODEINDEX_SOURCES\") | .value), (.volumeMounts[] | select(.name == \"settings\" or .name == \"credentials\" or .name == \"sources\") | .mountPath)] | join(\" \")")" \
        = "/etc/code-index/settings /etc/code-index/credentials /etc/code-index/sources /etc/code-index/settings /etc/code-index/credentials /etc/code-index/sources" ] \
      && [ "$(sel "$b" 'select(.kind == "Job" and .metadata.name == "code-index-wait") | .metadata.annotations["argocd.argoproj.io/hook"] + " " + (.spec.template.spec.containers[0].env[] | select(.name == "WAIT_STORES") | .value)')" = "PreSync infrared-platform" ] \
      && ok "$variant: the code index's record and GitHub App copied from infrared-platform-tokens into code-index-settings and code-index-credentials, after a wait for the store; the install's own code-index-git-credentials and the ConfigMap code-index-sources mounted beside them, optional" \
      || bad "$variant: the code index's record, credential or sources are not copied from the install's Secret, or not mounted where it reads them"
    if [ "$ci_pull" = true ]; then
      [ "$(sel "$b" "select(.kind == \"ExternalSecret\" and .metadata.name == \"$pull_secret\") | .metadata.namespace + \" \" + .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] + \" \" + .spec.secretStoreRef.name + \" \" + .spec.dataFrom[0].extract.key + \" \" + .spec.target.template.type")" \
          = "code-index -1 infrared-platform $pull_secret kubernetes.io/dockerconfigjson" ] \
        && [ "$(sel "$b" "$d | .spec.template.spec.imagePullSecrets[].name")" = "$pull_secret" ] \
        && ok "$variant: the code index pulls with $pull_secret, copied through infrared-platform" \
        || bad "$variant: the code index's pull secret is not copied, or not used"
    else
      [ "$(sel "$b" 'select(.kind == "ExternalSecret") | .metadata.name' | grep -v '^$' | sort | tr '\n' ' ' | sed 's/ $//')" = "code-index-credentials code-index-settings" ] \
        && [ -z "$(sel "$b" "$d | .spec.template.spec.imagePullSecrets // \"\"")" ] \
        && ok "$variant: no pull secret named, so none copied" || bad "$variant: a pull secret copied or used without a pull secret named"
    fi
  else
    left="$(for f in $ci_files; do holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: the code index is off, no objects of it" || bad "$variant: code-index objects rendered without its image and registry: $left"
  fi

  # Valkey, Infrared's API's shared cache (ADR 0122): all of it with Valkey,
  # none of it without.
  vk_files="$(printf '%s\n' "$reg/components/valkey.yaml"; find "$out/components/valkey" -name '*.yaml')"
  if [ "$valkey" = true ]; then
    a="$reg/components/valkey.yaml" b="$work/$variant-built/valkey.yaml"
    d='select(.kind == "Deployment" and .metadata.name == "valkey")'
    [ "$(sel "$a" '[.metadata.name, .metadata.annotations["argocd.argoproj.io/sync-wave"], .metadata.labels["infrared.darkshift.io/layer"],
          .spec.project, .spec.source.path, .spec.destination.namespace,
          .spec.syncPolicy.managedNamespaceMetadata.labels["pod-security.kubernetes.io/enforce"], .metadata.finalizers[0]] | join(" ")')" \
        = "valkey 41 infrared platform components/valkey infrared-cache restricted resources-finalizer.argocd.argoproj.io" ] \
      && yq -N -e '.spec.syncPolicy.syncOptions[] | select(. == "CreateNamespace=true")' "$a" >/dev/null \
      && ok "$variant: valkey Application (wave 41, layer infrared, namespace infrared-cache, Pod Security restricted, its resources removed with it)" \
      || bad "$variant: the valkey Application is wrong"
    # One replica, by digest, not root, read-only, nothing on a disk, bounded,
    # and its password from the Secret's mount alone: never an argument or the
    # environment.
    vk_script="$(sel "$b" "$d | .spec.template.spec.containers[0].command[2]")"
    [ "$(line "$b" "$d | (.spec.replicas, .spec.strategy.type, (.spec.template.spec.containers[].name))")" = "1 Recreate valkey" ] \
      && [[ "$(sel "$b" "$d | .spec.template.spec.containers[0].image")" =~ ^docker\.io/valkey/valkey:9\.2\.2-alpine@sha256:[0-9a-f]{64}$ ]] \
      && [ "$(line "$b" "$d | .spec.template.spec | (.securityContext.runAsNonRoot, .securityContext.runAsUser, .securityContext.seccompProfile.type, .automountServiceAccountToken, .enableServiceLinks)")" \
        = "true 999 RuntimeDefault false false" ] \
      && [ "$(line "$b" "$d | .spec.template.spec.containers[0] | (.securityContext.readOnlyRootFilesystem, .securityContext.allowPrivilegeEscalation, (.securityContext.capabilities.drop | join(\",\")), .resources.requests.cpu, .resources.requests.memory, .resources.limits.memory)")" \
        = "true false ALL 50m 320Mi 384Mi" ] \
      && [ "$(line "$b" "$d | .spec.template.spec.containers[0].volumeMounts[] | .mountPath + \":\" + ((.readOnly // false) | tostring)")" = "/run/valkey:false /etc/valkey/auth:true" ] \
      && [ "$(line "$b" "$d | .spec.template.spec.volumes[] | .name + \":\" + (.emptyDir.medium // .secret.secretName)")" = "run:Memory auth:valkey-auth" ] \
      && [ -z "$(sel "$b" "$d | .spec.template.spec.containers[0] | ((.env // []), (.envFrom // []), (.args // [])) | .[]")" ] \
      && grep -qxF "exec valkey-server /run/valkey/auth.conf \\" <<<"$vk_script" \
      && grep -qxF "  --save '' \\" <<<"$vk_script" && grep -qxF "  --appendonly no \\" <<<"$vk_script" \
      && grep -qxF "  --maxmemory 256mb \\" <<<"$vk_script" && grep -qxF '  --maxmemory-policy allkeys-lru' <<<"$vk_script" \
      && ! grep -q -- '--requirepass' <<<"$vk_script" \
      && ok "$variant: Valkey 9.2.2 by digest, one replica replaced not rolled, not root on a read-only filesystem, no snapshot and no append-only file, 256 MB of keys evicted least recently used first, its password from a mount alone" \
      || bad "$variant: Valkey's Deployment is wrong"
    [ "$(line "$b" 'select(.kind == "Service" and .metadata.name == "valkey") | (.metadata.namespace, .spec.type, (.spec.ports[] | (.port | tostring) + ">" + .targetPort), .spec.selector["app.kubernetes.io/name"])')" \
        = "infrared-cache ClusterIP 6379>valkey valkey" ] \
      && [ "$(line "$b" 'select(.kind == "NetworkPolicy" and .metadata.name == "valkey") | ((.spec.podSelector | length | tostring), .spec.policyTypes[], (.spec.ingress | length | tostring),
          (.spec.ingress[0].from[] | (.namespaceSelector.matchLabels["kubernetes.io/metadata.name"]) + " " + (.podSelector.matchLabels | to_entries | map(.key + "=" + .value) | join(","))),
          (.spec.ingress[0].ports[] | .protocol + "/" + (.port | tostring)))')" \
        = "0 Ingress 1 infrared app.kubernetes.io/component=api,app.kubernetes.io/part-of=infrared TCP/6379" ] \
      && [ "$(line "$b" 'select(.kind == "NetworkPolicy" and .metadata.name == "valkey-egress") | (.spec.podSelector.matchLabels["app.kubernetes.io/name"], .spec.policyTypes[], ((.spec.egress // []) | length | tostring))')" \
        = "valkey Egress 0" ] \
      && [ "$(sorted "$b" 'select(.kind == "NetworkPolicy") | .metadata.annotations["argocd.argoproj.io/sync-wave"]')" = "-1 -1" ] \
      && ok "$variant: Service valkey on 6379, which only infrared-api's pods reach, and Valkey's pod reaches nothing, both fenced before it starts" \
      || bad "$variant: Valkey's Service or its fence is wrong"
    # Its password: made once by a PreSync hook that waits for External
    # Secrets' webhook, read by the store infrared-cache alone, and copied for
    # the Infrared namespace alone, after the store.
    vk_env() { sel "$b" "select(.kind == \"Job\" and .metadata.name == \"valkey-prepare\") | .spec.template.spec.containers[0].env[] | select(.name == \"$1\") | .value"; }
    [ "$(sel "$b" 'select(.kind == "Job" and .metadata.name == "valkey-prepare") | .metadata.annotations["argocd.argoproj.io/hook"] + " " + .metadata.namespace')" = "PreSync infrared-cache" ] \
      && [ "$(vk_env SECRET)" = valkey-auth ] && [ "$(vk_env WAIT_SERVICES)" = external-secrets/external-secrets-webhook ] \
      && [ "$(line "$b" 'select(.kind == "Role" and .metadata.name == "valkey-prepare") | .rules[] | ((.resourceNames // ["any"]) | join(",")) + ":" + (.verbs | join(","))')" = "valkey-auth:get any:create" ] \
      && [ "$(line "$b" 'select(.kind == "Role" and .metadata.name == "valkey-credentials-reader") | .rules[] | (.resourceNames | join(",")) + ":" + (.verbs | join(","))')" = "valkey-auth:get" ] \
      && [ "$(line "$b" 'select(.kind == "ClusterSecretStore") | (.metadata.name, .metadata.annotations["argocd.argoproj.io/sync-wave"], .spec.conditions[].namespaces[], .spec.provider.kubernetes.remoteNamespace, .spec.provider.kubernetes.auth.serviceAccount.name)')" \
        = "infrared-cache 1 infrared infrared-cache valkey-credentials-reader" ] \
      && [ "$(line "$b" 'select(.kind == "ExternalSecret") | (.metadata.name, .metadata.namespace, .metadata.annotations["argocd.argoproj.io/sync-wave"], .spec.secretStoreRef.kind + "/" + .spec.secretStoreRef.name, .spec.target.name, .spec.target.creationPolicy, (.spec.data[] | .secretKey + "<" + .remoteRef.key + "/" + .remoteRef.property))')" \
        = "infrared-valkey infrared 2 ClusterSecretStore/infrared-cache infrared-valkey Owner password<valkey-auth/password" ] \
      && [ "$(sel "$b" "$d | .spec.template.spec.volumes[] | select(.name == \"auth\") | .secret.secretName")" = "$(vk_env SECRET)" ] \
      && ok "$variant: Valkey's password made once in valkey-auth by a PreSync hook that waits for External Secrets' webhook, and copied through infrared-cache to infrared/infrared-valkey alone" \
      || bad "$variant: Valkey's password is not made, read or copied as it should be"
    [ -z "$(sel "$reg/components/infrared.yaml" '.spec.sources[0].helm.valuesObject.cache // ""')" ] \
      && ok "$variant: the infrared Application does not carry cache.valkey: the install's values file turns it on and off" \
      || bad "$variant: the infrared Application carries the chart's cache values"
  else
    left="$(for f in $vk_files; do holds_objects "$f" && echo "$f"; done || true)"
    [ -z "$left" ] && ok "$variant: Valkey is off, no objects of it" || bad "$variant: Valkey objects rendered without Valkey: $left"
  fi

  # Each Linode volume is a service on a limited Linode account: only the
  # Postgres Cluster and, with Forge gitea, Gitea's volume (through the infrared
  # Application's values) name Linode's volume class, so each makes one volume.
  # The Cluster is counted twice, rendered and built.
  linode_refs="$(grep -rhE '^[^#]*linode-block-storage' "$out" "$work/$variant-built" | sed 's/^ *//' | sort | uniq -c | sed 's/^ *//' || true)"
  linode_files="$(grep -rlE '^[^#]*linode-block-storage' "$out" | sed "s#^$out/##" | sort | tr '\n' ' ' | sed 's/ $//' || true)"
  want_files=() want_refs=0
  if [ "$cloud" = linode ]; then
    [ "$stores" = true ] && want_files+=(components/postgres/cluster.yaml) && want_refs=$((want_refs + 2))
    [ "$forge" = gitea ] && want_files+=("registry/clusters/$cluster/components/infrared.yaml") && want_refs=$((want_refs + 1))
  fi
  if [ "$want_refs" -gt 0 ]; then
    [ "$linode_refs" = "$want_refs storageClass: linode-block-storage-retain" ] && [ "$linode_files" = "${want_files[*]}" ] \
      && ok "$variant: only ${want_files[*]} name a Linode volume class" || bad "$variant: a Linode volume class is named elsewhere: $linode_files ($linode_refs)"
  else
    [ -z "$linode_refs" ] && ok "$variant: no Linode volume class named" || bad "$variant: a Linode volume class is named: $linode_refs"
  fi

  # Every repository a platform Application pulls from is a source of the
  # AppProject platform, and every OCI helm repository is registered with Argo CD.
  projects="$out/components/appprojects/appprojects.yaml"
  allowed="$(sel "$projects" 'select(.kind == "AppProject" and .metadata.name == "platform") | .spec.sourceRepos[]')"
  registered="$(yq -N -r 'select(.kind == "Secret" and .metadata.labels["argocd.argoproj.io/secret-type"] == "repository"
    and .stringData.enableOCI == "true") | .stringData.url' "$projects")"
  # The operator alone registers the infrared chart's repository
  # (argocd/infrared-oci-charts), with the pull secret's credential: a second
  # entry for the same URL without one could be the one Argo CD reads.
  [ -z "$(kubectl kustomize "$out/components/argocd" | yq -N -r 'select(.kind == "Secret" and .metadata.labels["argocd.argoproj.io/secret-type"] != null) | .metadata.name')" ] \
    && [ -z "$(grep -rlF -- "url: $chart_repo" "$out" || true)" ] \
    && ok "$variant: the template registers no repository of the infrared chart; the operator does" \
    || bad "$variant: the template registers the infrared chart's repository, beside the operator's"
  repos="$(for f in "$reg"/components/*.yaml; do
      holds_objects "$f" || continue
      [ "$(sel "$f" '.spec.project')" = platform ] || continue
      sel "$f" '((.spec.source // {}), (.spec.sources // [])[]) | .repoURL | select(. != null)'
    done | sort -u)"
  for r in $repos; do
    grep -qxF "$r" <<<"$allowed" || bad "$variant: AppProject platform does not allow $r"
    case "$r" in
      *://* | git@*) ;;
      *) grep -qxF "$r" <<<"$registered" || bad "$variant: OCI repository $r is not registered with Argo CD" ;;
    esac
  done
  ok "$variant: AppProject platform allows every repository its Applications use ($(wc -w <<<"$repos" | tr -d ' '))"

  # The pull secret's copies follow it every hour, or every 5 minutes when it
  # is a registry token, which the chart rewrites every 30 minutes and which
  # is good for an hour.
  if [ -n "$pull_secret" ]; then
    want_refresh=1h0m0s
    [ -n "$token_host" ] && want_refresh=5m0s
    refreshes="$(for b in "$work/$variant-built"/*.yaml; do
        sel "$b" 'select(.kind == "ExternalSecret" and .spec.target.name == "'"$pull_secret"'") | .metadata.namespace + "=" + .spec.refreshInterval'
      done | { grep -v '^$' || true; } | sort | tr '\n' ' ')"
    if [ -z "$refreshes" ]; then
      ok "$variant: no copy of the pull secret"
    elif [ -z "$(tr ' ' '\n' <<<"$refreshes" | grep -v '^$' | grep -v "=$want_refresh\$" || true)" ]; then
      ok "$variant: the pull secret's copies refresh every $want_refresh: $refreshes"
    else
      bad "$variant: the pull secret's copies refresh at $refreshes, want $want_refresh"
    fi
  fi

  # No LoadBalancer: on Linode one is a NodeBalancer, billed monthly. An
  # EnvoyProxy without a Service type gets one by default.
  lb="$(find "$out" "$work/$variant-built" -name '*.yaml' -exec yq -N -r \
    '(select(.kind == "Service" and .spec.type == "LoadBalancer") | .metadata.name),
     (select(.kind == "EnvoyProxy" and (.spec.provider.kubernetes.envoyService.type // "LoadBalancer") == "LoadBalancer") | .metadata.name)' {} + 2>/dev/null || true)"
  [ -z "$lb" ] && ok "$variant: no LoadBalancer Service" || bad "$variant: a LoadBalancer Service would be made: $lb"

  # The org's own paths: hydration overwrites whatever the template renders.
  owned="$(find "$out" \( -path '*/products/*' -o -name 'product-*' -o -name 'products-project.yaml' \) -print)"
  [ -z "$owned" ] && ok "$variant: nothing rendered into the org's own paths" || bad "$variant: renders an org-owned path: $owned"

  # Schemas.
  if kubeconform -strict -ignore-missing-schemas -summary \
      -schema-location default \
      -schema-location "$work/schemas/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
      -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
      "$reg" "$work/$variant-built"; then
    ok "$variant: kubeconform"
  else
    bad "$variant: kubeconform"
  fi
  ok "$variant: rendered and checked ($(find "$out" -type f | wc -l | tr -d ' ') files)"
done
[ "$layers_labelled" -gt 0 ] && ok "layers: $layers_labelled Applications across the variants name a layer infrared-api knows; $layers_by_name, the root and main's ten, take theirs from their names"

# --- The controllers' lane at the Kubernetes API ---------------------------------------
# One variant's, for every other renders the same: the lane, then the rule that
# sends the platform's controllers' Lease requests to it (README, "The
# controllers' lane at the Kubernetes API"). GKE refuses a rule whose lane does
# not exist yet or is Kubernetes' own.
lane="$work/k3s/components/api-priority/leases.yaml"
lane_level="$(one_doc "$lane" PriorityLevelConfiguration controllers-leader-election)"
lane_rule="$(one_doc "$lane" FlowSchema controllers-leader-election)"
lane_wave='.metadata.annotations["argocd.argoproj.io/sync-wave"]'
if [ "$(of "$lane_rule" .spec.priorityLevelConfiguration.name)" = controllers-leader-election ] \
    && [ "$(of "$lane_level" "$lane_wave")" -lt "$(of "$lane_rule" "$lane_wave")" ]; then
  ok "api-priority: the lane is our own and comes before the rule that names it"
else
  bad "api-priority: the rule names $(of "$lane_rule" .spec.priorityLevelConfiguration.name), or the lane does not come before it"
fi
[ "$(of "$lane_rule" '.spec.rules | to_json(0)' | jq -c '[length, (.[0].resourceRules | length), .[0].resourceRules[0].apiGroups, .[0].resourceRules[0].resources]')" \
    = '[1,1,["coordination.k8s.io"],["leases"]]' ] \
  && ok "api-priority: the rule takes Lease requests and nothing else" || bad "api-priority: the rule takes more than Lease requests"
lane_groups="$(of "$lane_rule" '.spec.rules[].subjects[] | .kind + " " + .group.name')"
# From the template's own files, which hold every Application, one no variant here turns on too.
lane_known="$(grep -hA6 '^  destination:' template/registry/clusters/__cluster__/components/*.yaml.tmpl \
  | sed -n 's/^    namespace: //p' | sed 's/\[\[ \.InfraredNamespace \]\]/infrared/' | sort -u)"
lane_strays=""
while read -r kind group; do
  ns="${group#system:serviceaccounts:}"
  { [ "$kind" = Group ] && [ "$ns" != "$group" ] && grep -qxF -- "$ns" <<<"$lane_known"; } || lane_strays="$lane_strays $kind/$group"
done <<<"$lane_groups"
[ -z "$lane_strays" ] \
  && ok "api-priority: the rule names $(grep -c . <<<"$lane_groups") namespaces, each one an Application deploys into, never every service account" \
  || bad "api-priority: the rule names$lane_strays, which is no namespace of the platform's"

# --- kpack is upstream's release, less one limit --------------------------------------
# One variant's, for every other builds the same: what kustomize builds is the
# vendored release with the webhook's memory limit raised, and nothing else.
kpack_objects() { yq -N -o json -I0 '.' "$1" | jq -S -c "$2" | sort; }
kpack_raised='if .kind == "Deployment" and .metadata.name == "kpack-webhook"
  then (.spec.template.spec.containers[] | select(.name == "webhook") | .resources.limits.memory) = "512Mi" else . end'
kpack_diff="$({ diff <(kpack_objects "$work/k3s/components/kpack/release.yaml" "$kpack_raised") <(kpack_objects "$work/k3s-built/kpack.yaml" .) || true; } \
  | sed -n 's/^[<>] //p' | jq -r '.kind + "/" + .metadata.name' | sort -u | tr '\n' ' ')"
[ -z "$kpack_diff" ] \
  && ok "kpack: the build is the vendored release with the webhook's memory limit at 512Mi, and nothing else changed" \
  || bad "kpack: the build is not the vendored release with the webhook's memory limit at 512Mi: $kpack_diff"

# --- Traefik renders what it rendered before ----------------------------------------
# An Installation on Traefik may carry previews settings by hand (infrared-mgmt
# does) and sit on any cloud. With Edge "" or traefik, a platform domain,
# Infrared's host, a cloud and the preflight's result must change nothing, so
# such a cluster's gitops repo hydrates to the same files when this lands. A
# backup bucket without the stores, and Gitea as the forge without a build
# registry, change only the infrared Application, which carries them (checked
# above for the gitea variant), and Gitea the builds component's README, which
# describes the org's forge and holds no objects. A registry address without
# the stores runs no registry, and changes only the infrared Application too.
# Changes are comma-separated.
infrared_app=registry/clusters/demo/components/infrared.yaml
vmks_rel=registry/clusters/demo/components/victoria-metrics-k8s-stack.yaml
argocd_rel=registry/clusters/demo/components/argocd.yaml
grafana_url=https://grafana.example.com
argocd_url=https://argocd.example.com
for v in "traefik - -edge traefik" \
    "traefik-facts - -platform-domain preprod.example.com -infrared-host infrared.example.com -cloud aws -substrate-capable" \
    "traefik-linode - -edge traefik -platform-domain $gw_domain -infrared-host $gw_host -cloud linode" \
    "backup-alone $infrared_app -backup {\"bucket\":\"$backup_bucket\",\"endpoint\":\"$backup_endpoint\"}" \
    "gitea-alone components/builds/README.md,$infrared_app -forge gitea -forge-url $gitea_url -cloud linode" \
    "registry-alone $infrared_app -registry $zot_registry" \
    "substrate-registry-alone $infrared_app -registry $zot_registry -substrate-capable" \
    "copies-alone $infrared_app -copies {\"recipients\":[\"$age_recipient\"],\"mirror\":{\"retention\":\"10d\"}}" \
    "archive-alone $infrared_app -postgres-archive {\"enabled\":true,\"retention\":\"14d\"}" \
    "retention-alone $infrared_app -registry-retention {\"keepNewest\":20,\"gcDelay\":\"30m\"}" \
    "server-name-alone - -postgres-server-name $server_name" \
    "code-index-alone - -images $ci_images" \
    "cloud-identity-gcp-alone $infrared_app -cloud-identity {\"gcpServiceAccount\":\"infrared-cloud@acme-preprod.iam.gserviceaccount.com\",\"awsWebIdentity\":true}" \
    "cloud-identity-aws-alone $infrared_app -cloud-identity {\"awsRoleArn\":\"arn:aws:iam::123456789012:role/infrared-cloud\"}" \
    "cloud-identity-ec2-alone $infrared_app -cloud-identity {\"awsHostNetwork\":true}" \
    "oidc-alone - -oidc" \
    "oidc-no-host - -oidc -grafana-url $grafana_url" \
    "oidc-no-grafana - -oidc -infrared-host infrared.example.com" \
    "grafana-url-alone - -grafana-url $grafana_url -infrared-host infrared.example.com" \
    "oidc-grafana $vmks_rel -oidc -grafana-url $grafana_url -infrared-host infrared.example.com" \
    "oidc-argocd-no-host - -oidc -argocd-url $argocd_url" \
    "argocd-url-alone - -argocd-url $argocd_url -infrared-host infrared.example.com" \
    "oidc-argocd-only $argocd_rel -oidc -argocd-url $argocd_url -infrared-host infrared.example.com" \
    "oidc-grafana-argocd $argocd_rel,$vmks_rel -oidc -grafana-url $grafana_url -argocd-url $argocd_url -infrared-host infrared.example.com"; do
  read -r variant changes extra <<<"$v"
  [ "$changes" = - ] && changes=""
  changes="${changes//,/ }"
  # shellcheck disable=SC2086
  "$work/render" -out "$work/$variant" -cluster demo -flavor k3s -build-registry "" $extra >/dev/null
  changed="$({ diff -rq "$work/k3s" "$work/$variant" || true; } | sed -E "s#^Files $work/k3s/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
  if [ "$changed" = "$changes" ]; then
    ok "$variant: renders exactly what the plain k3s render does${changes:+, but $changes}"
  else
    bad "$variant: differs from the plain k3s render in '$changed', want '$changes'"
  fi
done
[ "$(yq -r '.spec.sources[0].helm.valuesObject.backup | .bucket + " " + .endpoint' "$work/backup-alone/$infrared_app")" \
    = "$backup_bucket $backup_endpoint" ] \
  && ok "backup-alone: the infrared Application carries the bucket without the stores" \
  || bad "backup-alone: the infrared Application does not carry the backup bucket"
[ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject | [.gitea, .giteaAdmin]' "$work/gitea-alone/$infrared_app")" \
    = '[{"enabled":true,"persistence":{"storageClass":"linode-block-storage-retain"}},{"existingSecret":"infrared-gitea-admin"}]' ] \
  && ok "gitea-alone: the infrared Application turns Gitea on, on a Linode volume, with the install's admin Secret" \
  || bad "gitea-alone: the infrared Application's gitea values are wrong"

for v in 'cloud-identity-gcp-alone {"gcpServiceAccount":"infrared-cloud@acme-preprod.iam.gserviceaccount.com","aws":{"webIdentity":true}}' \
    'cloud-identity-aws-alone {"aws":{"roleARN":"arn:aws:iam::123456789012:role/infrared-cloud"}}' \
    'cloud-identity-ec2-alone {"aws":{"hostNetwork":true}}'; do
  read -r variant want <<<"$v"
  got="$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.cloudIdentity' "$work/$variant/$infrared_app")"
  [ "$got" = "$want" ] \
    && ok "$variant: the infrared Application carries cloudIdentity $want, so adoption keeps it" \
    || bad "$variant: the infrared Application's cloudIdentity is $got, want $want"
done
for bad_identity in '{}' '{"awsRoleArn":"arn:aws:iam::123456789012:role/x","awsWebIdentity":true}' '{"gcpServiceAccount":"nobody@example.com"}'; do
  if "$work/render" -out "$work/cloud-identity-refused" -cluster demo -flavor k3s -build-registry "" -cloud-identity "$bad_identity" >/dev/null 2>&1; then
    bad "cloud identity $bad_identity: rendered, want a refusal"
  else
    ok "cloud identity $bad_identity: refused"
  fi
done

# --- Valkey, Infrared's API's shared cache (ADR 0122) ----------------------------------
# Alone, on a plain k3s cluster, Valkey changes its own files and the repo's
# README and nothing else: every other file renders as without it, so its zero
# value renders what the template rendered before it existed.
valkey_alone_changes="README.md registry/clusters/demo/components/valkey.yaml components/valkey/credentials.yaml
  components/valkey/fence.yaml components/valkey/kustomization.yaml components/valkey/prepare.yaml components/valkey/valkey.yaml"
"$work/render" -out "$work/valkey-alone" -cluster demo -flavor k3s -build-registry "" -valkey >/dev/null
changed="$({ diff -rq "$work/k3s" "$work/valkey-alone" || true; } | sed -E "s#^Files $work/k3s/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$changed" = "$(words "$(tr '\n' ' ' <<<"$valkey_alone_changes")")" ] \
  && ok "valkey-alone: renders what the plain k3s render does, but $changed" \
  || bad "valkey-alone: differs from the plain k3s render in '$changed', want '$(words "$(tr '\n' ' ' <<<"$valkey_alone_changes")")'"

# --- The network fence (ADR 0066 D1) -------------------------------------------------
# With NetworkPolicies (the operator's INFRARED_NETWORK_POLICIES), every
# platform namespace a component makes gets its ingress policy, Argo CD's own
# admit no org's namespace, and the infrared Application carries the setting.
# The fenced variants are rendered here, apart from the list above, whose
# checks pin each component's objects exactly. Alone, on a plain k3s cluster,
# the flag changes only the Applications that carry a policy and the setting.
fence_alone_changes="registry/clusters/demo/components/argocd.yaml registry/clusters/demo/components/cert-manager.yaml registry/clusters/demo/components/external-secrets.yaml $infrared_app $vmks_rel"
"$work/render" -out "$work/network-policies-alone" -cluster demo -flavor k3s -build-registry "" -network-policies >/dev/null
changed="$({ diff -rq "$work/k3s" "$work/network-policies-alone" || true; } | sed -E "s#^Files $work/k3s/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$changed" = "$(words "$fence_alone_changes")" ] \
  && ok "network-policies-alone: renders what the plain k3s render does, but $changed" \
  || bad "network-policies-alone: differs from the plain k3s render in '$changed', want '$(words "$fence_alone_changes")'"

yq -p json -o json '. + {"NetworkPolicies": true}' "$work/substrate.json" >"$work/fence.json"
yq -p json -o json '. + {"NetworkPolicies": true}' "$work/telemetry.json" >"$work/fence-telemetry.json"
"$work/render" -out "$work/fence" -cluster demo-fn -flavor k3s -build-registry "$zot_registry" -data "$work/fence.json" >/dev/null
"$work/render" -out "$work/fence-telemetry" -cluster demo-ft -flavor k3s -build-registry "" -data "$work/fence-telemetry.json" >/dev/null
"$work/render" -out "$work/fence-ecr" -cluster demo-fe -flavor eks -region us-west-2 -build-registry "$ecr_registry" -network-policies >/dev/null
# Every policy of a fenced render: its components built, and the policies
# its Applications carry in their charts' extraObjects (cert-manager's and
# External Secrets' as strings their charts run through tpl).
fence_built() {
  local out="$1" dir
  mkdir -p "$out-built"
  for dir in "$out"/components/*/; do
    [ -f "$dir/kustomization.yaml" ] && holds_objects "$dir/kustomization.yaml" || continue
    kubectl kustomize "$dir" >"$out-built/$(basename "$dir").yaml" || bad "$(basename "$out"): kustomize build $dir"
  done
  for app in "$out"/registry/clusters/*/components/*.yaml; do
    yq -r '(.spec.source, .spec.sources[]) | .helm.valuesObject.extraObjects[]? | select(tag == "!!str") | "---\n" + .' "$app" >>"$out-built/extra-objects.yaml" 2>/dev/null || true
    yq '(.spec.source, .spec.sources[]) | .helm.valuesObject.extraObjects[]? | select(tag == "!!map") | split_doc' "$app" >>"$out-built/extra-objects.yaml" 2>/dev/null || true
    echo "---" >>"$out-built/extra-objects.yaml"
  done
}
# Each built file is its own stream: concatenated, one file's last object and
# the next file's first would run together.
fences() { yq -N -r 'select(.kind == "NetworkPolicy" and (.metadata.name == "infrared-fence" or .metadata.name == "infrared-edge")) | .metadata.namespace + "/" + .metadata.name' "$1-built"/*.yaml | sort | tr '\n' ' ' | sed 's/ $//'; }
fence_policy() { yq -N -o json -I0 "select(.kind == \"NetworkPolicy\" and .metadata.namespace == \"$2\" and .metadata.name == \"$3\") | .spec | sort_keys(..)" "$1-built"/*.yaml; }
for out in "$work/fence" "$work/fence-telemetry" "$work/fence-ecr"; do fence_built "$out"; done

want_fences="ate-system/infrared-fence ate-workers/infrared-fence builds/infrared-fence cert-manager/infrared-fence cnpg-system/infrared-fence envoy-gateway-system/infrared-edge envoy-gateway-system/infrared-fence external-dns/infrared-fence external-secrets/infrared-fence kpack/infrared-fence monitoring/infrared-fence origin-ca-issuer/infrared-fence podcertificate-controller-system/infrared-fence stores/infrared-fence"
[ "$(fences "$work/fence")" = "$want_fences" ] \
  && ok "fence: every platform namespace of the one install's shape has its policy" \
  || bad "fence: the policies are '$(fences "$work/fence")', want '$want_fences'"
[ -n "$(fences "$work/fence-telemetry" | tr ' ' '\n' | grep -x 'monitoring/infrared-fence')" ] \
  && ok "fence-telemetry: the telemetry vmagent's monitoring has its policy without the metrics stack" \
  || bad "fence-telemetry: monitoring has no policy without the metrics stack"
[ -n "$(fences "$work/fence-ecr" | tr ' ' '\n' | grep -x 'build-credentials/infrared-fence')" ] \
  && ok "fence-ecr: the ECR login's namespace has its policy" || bad "fence-ecr: build-credentials has no policy"

# Every infrared-fence admits the platform first: each namespace that is
# neither an org's nor a zone's.
platform_peer='[{"from":[{"namespaceSelector":{"matchExpressions":[{"key":"infrared.darkshift.io/org","operator":"DoesNotExist"},{"key":"infrared.darkshift.io/zone","operator":"DoesNotExist"}]}}]}]'
peers_ok=1
for f in $want_fences; do
  [ "${f#*/}" = infrared-fence ] && [ "${f%%/*}" != stores ] || continue
  [ "$(fence_policy "$work/fence" "${f%%/*}" infrared-fence | yq -p json -o json -I0 '[.ingress[0]]')" = "$platform_peer" ] \
    || { bad "fence: ${f%%/*}'s first rule does not admit the platform alone"; peers_ok=0; }
done
[ "$peers_ok" = 1 ] && ok "fence: every platform namespace's first rule admits the platform: no org's namespace, no zone"
# The control plane calls the webhooks on their ports from wherever it is.
webhooks_ok=1
for w in cert-manager:10250 external-secrets:10250 cnpg-system:9443 kpack:8443 envoy-gateway-system:9443; do
  [ "$(fence_policy "$work/fence" "${w%%:*}" infrared-fence | yq -p json -o json -I0 '[.ingress[] | select(has("from") | not) | .ports[].port]')" = "[${w#*:}]" ] \
    || { bad "fence: ${w%%:*}'s webhook port ${w#*:} is not open to the control plane"; webhooks_ok=0; }
done
[ "$webhooks_ok" = 1 ] && ok "fence: each webhook's port admits the control plane"
# Envoy: Cloudflare (the world, through the hostPorts) on its listeners, the
# operator on 10443 and vmagent on the metrics port; nothing else, so behind a
# tunnel only cloudflared and the operator reach it (lane B's edge proof).
want_edge='{"ingress":[{"from":[{"ipBlock":{"cidr":"0.0.0.0/0"}}],"ports":[{"port":10080,"protocol":"TCP"},{"port":10443,"protocol":"TCP"}]},{"from":[{"namespaceSelector":{"matchLabels":{"kubernetes.io/metadata.name":"infrared"}},"podSelector":{"matchLabels":{"app.kubernetes.io/component":"operator","app.kubernetes.io/part-of":"infrared"}}}],"ports":[{"port":10443,"protocol":"TCP"}]},{"from":[{"podSelector":{"matchLabels":{"app.kubernetes.io/name":"cloudflared"}}}],"ports":[{"port":10443,"protocol":"TCP"}]},{"from":[{"namespaceSelector":{"matchLabels":{"kubernetes.io/metadata.name":"monitoring"}},"podSelector":{"matchLabels":{"app.kubernetes.io/name":"vmagent"}}}],"ports":[{"port":19001,"protocol":"TCP"}]}],"podSelector":{"matchLabels":{"gateway.envoyproxy.io/owning-gateway-name":"edge","gateway.envoyproxy.io/owning-gateway-namespace":"envoy-gateway-system"}},"policyTypes":["Ingress"]}'
[ "$(fence_policy "$work/fence" envoy-gateway-system infrared-edge)" = "$(yq -p json -o json -I0 'sort_keys(..)' <<<"$want_edge")" ] \
  && ok "fence: Envoy admits Cloudflare on its listeners, cloudflared and the operator on 10443 and vmagent on its metrics, nothing else" \
  || bad "fence: Envoy's policy is $(fence_policy "$work/fence" envoy-gateway-system infrared-edge)"
# Behind a Cloudflare Tunnel (ADR 0064), on the hosted plane's shape: Envoy binds
# no node's port, so its policy drops the world's rule and admits cloudflared,
# the operator and vmagent alone; and the fence names no namespace the tunnel
# leaves out (the origin issuer's, external-dns's), which no Application makes.
yq -p json -o json '. + {"NetworkPolicies": true}' "$work/tunnel-split.json" >"$work/fence-tunnel.json"
"$work/render" -out "$work/fence-tunnel" -cluster demo-fl -flavor k3s -build-registry "" -data "$work/fence-tunnel.json" >/dev/null
fence_built "$work/fence-tunnel"
[ "$(fence_policy "$work/fence-tunnel" envoy-gateway-system infrared-edge)" = "$(yq -p json -o json -I0 'del(.ingress[0]) | sort_keys(..)' <<<"$want_edge")" ] \
  && ok "fence-tunnel: behind the tunnel Envoy admits cloudflared and the operator on 10443 and vmagent on its metrics, no one from outside the cluster" \
  || bad "fence-tunnel: behind the tunnel Envoy's policy is $(fence_policy "$work/fence-tunnel" envoy-gateway-system infrared-edge)"
left="$(fences "$work/fence-tunnel" | tr ' ' '\n' | grep -E '^(origin-ca-issuer|external-dns)/' | tr '\n' ' ' | sed 's/ $//' || true)"
[ -z "$left" ] && [ -n "$(fences "$work/fence-tunnel" | tr ' ' '\n' | grep -x 'envoy-gateway-system/infrared-fence')" ] \
  && ok "fence-tunnel: the edge's namespace has its policy, and no namespace the tunnel leaves out has one" \
  || bad "fence-tunnel: policies for namespaces the tunnel leaves out: '$left', or none for the edge's"
# With the edge private (ADR 0100), on an install conformance cluster's shape:
# Envoy's policy is the tunnel's, no one from outside the cluster, and no
# cloudflared runs to use its rule; and the fence names no namespace the
# private edge leaves out.
yq -p json -o json '. + {"NetworkPolicies": true}' "$work/edge-private-gke.json" >"$work/fence-private.json"
"$work/render" -out "$work/fence-private" -cluster demo-fv -flavor k3s -build-registry "$zot_registry" -data "$work/fence-private.json" >/dev/null
fence_built "$work/fence-private"
[ "$(fence_policy "$work/fence-private" envoy-gateway-system infrared-edge)" = "$(yq -p json -o json -I0 'del(.ingress[0]) | sort_keys(..)' <<<"$want_edge")" ] \
  && ok "fence-private: with the edge private Envoy admits the operator on 10443 and vmagent on its metrics, no one from outside the cluster" \
  || bad "fence-private: with the edge private Envoy's policy is $(fence_policy "$work/fence-private" envoy-gateway-system infrared-edge)"
left="$(fences "$work/fence-private" | tr ' ' '\n' | grep -E '^(origin-ca-issuer|external-dns)/' | tr '\n' ' ' | sed 's/ $//' || true)"
[ -z "$left" ] && [ -n "$(fences "$work/fence-private" | tr ' ' '\n' | grep -x 'envoy-gateway-system/infrared-fence')" ] \
  && ok "fence-private: the edge's namespace has its policy, and no namespace the private edge leaves out has one" \
  || bad "fence-private: policies for namespaces the private edge leaves out: '$left', or none for the edge's"
# The stores (ADR 0066 D3): Zot, Substrate, the backup and the restore,
# CloudNativePG and vmagent, by port; nothing else outside the namespace.
[ "$(fence_policy "$work/fence" stores infrared-fence | yq -p json -o json -I0 '[.ingress[] | ([.from[] | (.namespaceSelector.matchLabels["kubernetes.io/metadata.name"] // "self") + ":" + ((.podSelector.matchLabels // {}) | to_entries | map(.value) | join("+"))] | join(",")) + "@" + ([.ports[]?.port | tostring] | join(","))]')" \
    = '["self:@","registry:zot@8333","ate-system:@8333,5432","infrared:infrared-backup,infrared:restore+infrared@5432","infrared:api+infrared@8080,8888","cnpg-system:@","monitoring:vmagent@"]' ] \
  && ok "fence: the stores admit Zot, Substrate, the backup and restore, the API's Storage tab, CloudNativePG and vmagent alone" \
  || bad "fence: the stores' policy is $(fence_policy "$work/fence" stores infrared-fence)"
# Substrate's API and router keep their own two policies alone.
[ "$(fence_policy "$work/fence" ate-system infrared-fence | yq -p json -o json -I0 '.podSelector')" \
    = '{"matchExpressions":[{"key":"app","operator":"NotIn","values":["ate-api-server","atenet-router"]}]}' ] \
  && ok "fence: Substrate's API and router are left to their own policies" || bad "fence: ate-system's policy selects Substrate's API or router"
# The infrared Application carries the setting, so adoption keeps it.
[ "$(yq -r '.spec.sources[0].helm.valuesObject.tenancy.networkPolicies.enabled' "$work/fence/registry/clusters/demo-fn/components/infrared.yaml")" = true ] \
  && ok "fence: the infrared Application carries tenancy.networkPolicies.enabled" \
  || bad "fence: the infrared Application does not carry tenancy.networkPolicies.enabled"
# Argo CD's patches apply to its vendored policies: every rule that admitted
# every namespace (a namespaceSelector {}, or the server's empty rule) admits
# the platform alone after them, and none is left. jq, not yq, compares the
# objects; both sides are counted, so a check that reads nothing fails.
argocd_open='select(.kind == "NetworkPolicy") | .spec.ingress[]? | select(. == {} or ((.from // []) | any(.namespaceSelector == {})))'
argocd_peer='select(.kind == "NetworkPolicy") | .spec.ingress[]?.from[]? | select(.namespaceSelector == {matchExpressions: [{key: "infrared.darkshift.io/org", operator: "DoesNotExist"}, {key: "infrared.darkshift.io/zone", operator: "DoesNotExist"}]})'
argocd_count() { yq -N -o json -I0 . "$2" | jq -c "$1" | wc -l | tr -d ' '; }
mkdir -p "$work/fence-argocd"
cp -R "$work/fence/components/argocd" "$work/fence-argocd/base"
{ printf 'apiVersion: kustomize.config.k8s.io/v1beta1\nkind: Kustomization\nresources: [base]\npatches:\n'
  yq '.spec.source.kustomize.patches' "$work/fence/registry/clusters/demo-fn/components/argocd.yaml" | sed 's/^/  /'; } >"$work/fence-argocd/kustomization.yaml"
if kubectl kustomize "$work/fence-argocd/base" >"$work/fence-argocd-base.yaml" 2>"$work/fence-argocd.err" \
  && kubectl kustomize "$work/fence-argocd" >"$work/fence-argocd.yaml" 2>"$work/fence-argocd.err"; then
  open_before="$(argocd_count "$argocd_open" "$work/fence-argocd-base.yaml")"
  open_after="$(argocd_count "$argocd_open" "$work/fence-argocd.yaml")"
  argocd_peers="$(argocd_count "$argocd_peer" "$work/fence-argocd.yaml")"
  argocd_policies="$(argocd_count 'select(.kind == "NetworkPolicy")' "$work/fence-argocd.yaml")"
  [ "$open_before" -gt 0 ] && [ "$open_after" = 0 ] && [ "$argocd_peers" = "$open_before" ] && [ "$argocd_policies" = 6 ] \
    && ok "fence: Argo CD's $open_before rules that admitted every namespace admit the platform alone, and none of its six policies admits every namespace" \
    || bad "fence: Argo CD's policies: $open_before rules admitted every namespace before the patches, $open_after after, $argocd_peers admit the platform, $argocd_policies policies (want 6)"
else
  bad "fence: Argo CD's patches do not apply: $(head -c 300 "$work/fence-argocd.err")"
fi
for out in "$work/fence" "$work/fence-telemetry" "$work/fence-ecr" "$work/fence-tunnel" "$work/fence-private"; do
  if kubeconform -strict -ignore-missing-schemas -summary -schema-location default "$out-built" >/dev/null; then
    ok "$(basename "$out"): kubeconform"
  else
    bad "$(basename "$out"): kubeconform"
  fi
done

# --- The registry by identity and the stores' own security (ADR 0066 D3) ------------
# With RegistryPulls (the operator's INFRARED_REGISTRY_PULLS), zot-base reads for
# no one without a login: "**" grants neither anonymous nor default read, every
# signed-in user reads platform/ (kpack's builder, which each org's builds run as
# its own user), and nothing else: Agent Substrate 1.0 has no test actors, whose
# images atelet pulled with no login. With StoresSecurity
# (INFRARED_STORES_SECURITY), SeaweedFS runs under its own security. Each, without
# the stores and the registry, changes only the infrared Application, which
# carries it; with them, only what it is for.
d3_diff() { { diff -rq "$1" "$2" || true; } | sed -E "s#^Files $1/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//'; }
"$work/render" -out "$work/d3-alone" -cluster demo -flavor k3s -build-registry "" -registry-pulls -stores-security >/dev/null
[ "$(d3_diff "$work/k3s" "$work/d3-alone")" = "$infrared_app" ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/d3-alone/$infrared_app")" \
    = '{"registryPulls":{"enabled":true},"storesSecurity":{"enabled":true}}' ] \
  && ok "d3-alone: without the stores and the registry, both switches change only the infrared Application, which carries them" \
  || bad "d3-alone: differs from the plain k3s render in '$(d3_diff "$work/k3s" "$work/d3-alone")', or the infrared Application does not carry both"

# The registry: the one install's shape (Substrate), and with
# substrate-test-actors among the components left out, which changes nothing in
# zot-base at Substrate 1.0. Against the same render with the switch off, only
# zot-base, three comments and the infrared Application change.
yq -p json -o json '. + {"RegistryPulls": true}' "$work/substrate.json" >"$work/pulls.json"
yq -p json -o json '.Disabled += ["substrate-test-actors"]' "$work/pulls.json" >"$work/pulls-no-actors.json"
"$work/render" -out "$work/pulls-open" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/substrate.json" >/dev/null
"$work/render" -out "$work/pulls" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/pulls.json" >/dev/null
"$work/render" -out "$work/pulls-no-actors" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/pulls-no-actors.json" >/dev/null
want_pulls="components/builds/README.md components/builds/builder.yaml components/zot/base.yaml"
want_pulls="$want_pulls registry/clusters/demo-pl/components/infrared.yaml registry/clusters/demo-pl/components/zot.yaml"
[ "$(d3_diff "$work/pulls-open" "$work/pulls")" = "$(words "$want_pulls")" ] \
  && ok "pulls: renders what the switch off does, but $want_pulls" \
  || bad "pulls: differs from the switch off in '$(d3_diff "$work/pulls-open" "$work/pulls")', want '$want_pulls'"
zb_rules() { sel "$1/components/zot/base.yaml" 'select(.kind == "ConfigMap" and .metadata.name == "zot-base") | .data["config.json"]' | jq -c -S "$2"; }
pulls_platform='{"actions":["read","create","update","delete"],"users":["platform"]}'
pulls_closed="{\"**\":{\"anonymousPolicy\":[],\"defaultPolicy\":[]},\"platform/**\":{\"anonymousPolicy\":[],\"defaultPolicy\":[\"read\"],\"policies\":[$pulls_platform]}}"
[ "$(zb_rules "$work/pulls-no-actors" '.http.accessControl.repositories')" = "$pulls_closed" ] \
  && [ "$(d3_diff "$work/pulls" "$work/pulls-no-actors" | tr ' ' '\n' | grep -c 'components/zot/' || true)" = 0 ] \
  && ok "pulls-no-actors: zot-base reads for no one without a login, and every signed-in user reads platform/; substrate-test-actors changes nothing of Zot's" \
  || bad "pulls-no-actors: zot-base's rules are $(zb_rules "$work/pulls-no-actors" '.http.accessControl.repositories')"
[ "$(zb_rules "$work/pulls" '.http.accessControl.repositories')" = "$pulls_closed" ] \
  && [ "$(zb_rules "$work/pulls" '.http.accessControl.adminPolicy')" = '{"actions":["read","delete"],"users":["infrared"]}' ] \
  && [ "$(zb_rules "$work/pulls" '.http.auth')" = '{"apikey":true,"htpasswd":{"path":"/etc/zot-auth/htpasswd"}}' ] \
  && ok "pulls: with Substrate, no one reads without a login either: no anonymous read of platform/substrate/; infrared reads and deletes anywhere" \
  || bad "pulls: zot-base's rules are $(zb_rules "$work/pulls" '.http.accessControl')"
[ "$(yq -r '.spec.sources[0].helm.valuesObject.tenancy.registryPulls.enabled' "$work/pulls/registry/clusters/demo-pl/components/infrared.yaml")" = true ] \
  && ok "pulls: the infrared Application carries tenancy.registryPulls.enabled" \
  || bad "pulls: the infrared Application does not carry tenancy.registryPulls.enabled"
if kubectl kustomize "$work/pulls/components/zot" >"$work/pulls-zot.yaml" \
  && kubeconform -strict -ignore-missing-schemas -summary "$work/pulls-zot.yaml" >/dev/null; then
  ok "pulls: components/zot builds and passes kubeconform"
else
  bad "pulls: components/zot does not build or pass kubeconform"
fi

# The stores' own security: the one install's shape, and without cert-manager,
# where only the tokens hold. Against the same render with the switch off, only
# SeaweedFS's Application, its PreSync hook and the infrared Application change.
yq -p json -o json '. + {"StoresSecurity": true}' "$work/substrate.json" >"$work/stores-sec.json"
yq -p json -o json '.Disabled += ["cert-manager"]' "$work/stores-sec.json" >"$work/stores-sec-no-cm.json"
"$work/render" -out "$work/stores-sec" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/stores-sec.json" >/dev/null
"$work/render" -out "$work/stores-sec-no-cm" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/stores-sec-no-cm.json" >/dev/null
want_sec="components/seaweedfs/identities.yaml components/seaweedfs/prepare.yaml"
want_sec="$want_sec registry/clusters/demo-pl/components/infrared.yaml registry/clusters/demo-pl/components/seaweedfs.yaml"
[ "$(d3_diff "$work/pulls-open" "$work/stores-sec")" = "$(words "$want_sec")" ] \
  && ok "stores-sec: renders what the switch off does, but $want_sec" \
  || bad "stores-sec: differs from the switch off in '$(d3_diff "$work/pulls-open" "$work/stores-sec")', want '$want_sec'"
sw_app="$work/stores-sec/registry/clusters/demo-pl/components/seaweedfs.yaml"
sw_v='.spec.sources[] | select(.chart == "seaweedfs") | .helm.valuesObject'
sw_keys() { yq -o json -I0 "$sw_v | $2" "$1" | jq -c -S '[to_entries[] | select(.key | startswith("WEED_JWT")) | .key + "<-" + .value.secretKeyRef.name + "/" + .value.secretKeyRef.key]'; }
[ "$(yq -o json -I0 "$sw_v | .global.seaweedfs | [.enableSecurity, .securityConfig.jwtSigning]" "$sw_app")" \
    = '[true,{"volumeWrite":false,"volumeRead":false,"filerWrite":false,"filerRead":false}]' ] \
  && [ "$(sel "$sw_app" "$sw_v | .master.disableHttp")" = true ] \
  && [ "$(sw_keys "$sw_app" .master.extraEnvironmentVars)" = '["WEED_JWT_SIGNING_KEY<-seaweedfs-jwt/volume-write"]' ] \
  && [ "$(sw_keys "$sw_app" .volume.extraEnvironmentVars)" = '["WEED_JWT_SIGNING_KEY<-seaweedfs-jwt/volume-write"]' ] \
  && [ "$(sw_keys "$sw_app" .filer.secretExtraEnvironmentVars)" \
    = '["WEED_JWT_FILER_SIGNING_KEY<-seaweedfs-jwt/filer-write","WEED_JWT_FILER_SIGNING_READ_KEY<-seaweedfs-jwt/filer-read","WEED_JWT_SIGNING_KEY<-seaweedfs-jwt/volume-write"]' ] \
  && [ "$(sw_keys "$sw_app" .s3.extraEnvironmentVars)" \
    = '["WEED_JWT_FILER_SIGNING_KEY<-seaweedfs-jwt/filer-write","WEED_JWT_FILER_SIGNING_READ_KEY<-seaweedfs-jwt/filer-read"]' ] \
  && [ "$(sel "$sw_app" "$sw_v | .filer.extraEnvironmentVars.WEED_FILER_EXPOSE_DIRECTORY_METADATA_ENABLED")" = false ] \
  && [ "$(line "$sw_app" "$sw_v | .filer | [.livenessProbe.httpGet.path, .readinessProbe.httpGet.path] | .[]")" = "/healthz /readyz" ] \
  && ok "stores-sec: gRPC under mutual TLS, the chart's own keys off, each server its keys from seaweedfs-jwt, the master's HTTP off, the filer probed on /healthz and /readyz" \
  || bad "stores-sec: SeaweedFS's security values are wrong: $(yq -o json -I0 "$sw_v | [.global, .master, .volume.extraEnvironmentVars, .s3.extraEnvironmentVars]" "$sw_app")"
sw_prep="$work/stores-sec/components/seaweedfs/prepare.yaml"
prep_env() { sel "$1" "select(.kind == \"Job\" and .metadata.name == \"seaweedfs-prepare\") | .spec.template.spec.containers[0].env[] | select(.name == \"$2\") | .value"; }
[ "$(prep_env "$sw_prep" JWT_SECRET)" = seaweedfs-jwt ] \
  && [ "$(prep_env "$sw_prep" WAIT_CRDS)" = "externalsecrets.external-secrets.io certificates.cert-manager.io issuers.cert-manager.io" ] \
  && [ "$(prep_env "$sw_prep" WAIT_SERVICES)" = "stores/postgres-rw cert-manager/cert-manager-webhook" ] \
  && sel "$sw_prep" 'select(.kind == "Role" and .metadata.name == "seaweedfs-prepare") | .rules[0].resourceNames[]' | grep -qx seaweedfs-jwt \
  && [ "$(sel "$sw_prep" 'select(.kind == "Job" and .metadata.name == "seaweedfs-prepare") | .spec.template.spec.containers[0].command[2]' \
      | grep -cE '^if ! kubectl get secret "\$JWT_SECRET"|^  (volume-write|filer-write|filer-read): \$')" = 4 ] \
  && ok "stores-sec: the PreSync hook makes seaweedfs-jwt once, and waits for cert-manager's CRDs and webhook" \
  || bad "stores-sec: the PreSync hook does not make seaweedfs-jwt once, or does not wait for cert-manager"
# The buckets: the chart's bucket hook (4.48.0) mounts the security config but
# not the CA or the client certificate it names, so under mutual TLS its weed
# shell waits for the master for ever. It is left out (no createBuckets), and
# the PostSync Job seaweedfs-buckets makes the same buckets with both, in the
# image SeaweedFS runs.
bj='select(.kind == "Job" and .metadata.name == "seaweedfs-buckets")'
bj_pod="$bj | .spec.template.spec"
[ "$(sel "$sw_app" "$sw_v | .s3 | has(\"createBuckets\")")" = false ] \
  && [ "$(sel "$sw_prep" "$bj | .metadata.annotations[\"argocd.argoproj.io/hook\"]")" = PostSync ] \
  && [ "$(sel "$sw_prep" "$bj_pod | .containers[0].env[] | select(.name == \"BUCKETS\") | .value")" = "ate-snapshots registry" ] \
  && [ "$(sel "$sw_prep" "$bj_pod | .containers[0].image")" = "docker.io/chrislusf/seaweedfs:$(sel "$sw_app" "$sw_v | .image.tag")" ] \
  && [ "$(line "$sw_prep" "$bj_pod | .volumes[] | .name + \"=\" + (.configMap.name // .secret.secretName // \"emptyDir\")")" \
    = "security-config=seaweedfs-security-config ca-cert=seaweedfs-ca-cert client-cert=seaweedfs-client-cert tmp=emptyDir" ] \
  && [ "$(line "$sw_prep" "$bj_pod | .containers[0].volumeMounts[] | .mountPath")" \
    = "/etc/seaweedfs/security.toml /usr/local/share/ca-certificates/ca/ /usr/local/share/ca-certificates/client/ /tmp" ] \
  && [ "$(sel "$sw_prep" "$bj_pod | .volumes[] | select(.name == \"ca-cert\") | .secret.items[] | .key + \">\" + .path")" = "tls.crt>tls.crt" ] \
  && [ "$(sel "$sw_prep" "$bj_pod | (.automountServiceAccountToken, .securityContext.runAsNonRoot, .containers[0].securityContext.readOnlyRootFilesystem) | tostring" | tr '\n' ' ')" = "false true true " ] \
  && ok "stores-sec: the chart's bucket hook left out, and the PostSync Job seaweedfs-buckets makes ate-snapshots and registry with the CA's certificate (not its key) and the client certificate, in SeaweedFS's image" \
  || bad "stores-sec: the buckets are not made under mutual TLS: the chart's hook renders, or the Job seaweedfs-buckets is missing or lacks the certificates"
vm_app_nocm="$work/stores-sec-no-cm/registry/clusters/demo-pl/components/victoria-metrics-k8s-stack.yaml"
grep -v '^ *#' "$vm_app_nocm" >"$work/vm-nocm.yaml"
grep -q 'InfraredStoresDisksUneven' "$work/vm-nocm.yaml" && ! grep -qE 'InfraredCertificateNotRenewed|certmanager_|name: cert-manager' "$work/vm-nocm.yaml" \
  && ok "stores-sec-no-cm: without cert-manager, the metrics stack neither reads it nor alerts on its certificates" \
  || bad "stores-sec-no-cm: without cert-manager, the metrics stack still names it: $(grep -nE 'InfraredCertificateNotRenewed|certmanager_|name: cert-manager' "$work/vm-nocm.yaml" | head -3)"
sw_app_nocm="$work/stores-sec-no-cm/registry/clusters/demo-pl/components/seaweedfs.yaml"
[ "$(sel "$sw_app_nocm" "$sw_v | .global.seaweedfs.enableSecurity")" = null ] \
  && [ "$(sw_keys "$sw_app_nocm" .s3.extraEnvironmentVars)" = "$(sw_keys "$sw_app" .s3.extraEnvironmentVars)" ] \
  && [ "$(prep_env "$work/stores-sec-no-cm/components/seaweedfs/prepare.yaml" WAIT_SERVICES)" = stores/postgres-rw ] \
  && [ "$(prep_env "$work/stores-sec-no-cm/components/seaweedfs/prepare.yaml" WAIT_CRDS)" = externalsecrets.external-secrets.io ] \
  && [ "$(sel "$sw_app_nocm" "$sw_v | .s3.createBuckets[].name" | tr '\n' ' ')" = "ate-snapshots registry " ] \
  && [ -z "$(sel "$work/stores-sec-no-cm/components/seaweedfs/prepare.yaml" "$bj | .metadata.name")" ] \
  && ok "stores-sec-no-cm: without cert-manager, the tokens alone, no wait for it, and the chart's bucket hook as before" \
  || bad "stores-sec-no-cm: without cert-manager, SeaweedFS still asks for mutual TLS, the hook waits for cert-manager, or the buckets are not the chart's hook's"
if kubectl kustomize "$work/stores-sec/components/seaweedfs" >"$work/stores-sec-seaweedfs.yaml" \
  && kubeconform -strict -ignore-missing-schemas -summary "$work/stores-sec-seaweedfs.yaml" >/dev/null; then
  ok "stores-sec: components/seaweedfs builds and passes kubeconform"
else
  bad "stores-sec: components/seaweedfs does not build or pass kubeconform"
fi
# SeaweedFS's chart itself, with these values: the chart makes its keys with
# lookup and randAlphaNum, new at every render under Argo CD, so two renders
# must be the same and its security config must hold no key, only the gRPC
# certificates' paths. Skipped (and said) when the chart can't be fetched.
sw_version="$(yq -r '.spec.sources[] | select(.chart == "seaweedfs") | .targetRevision' "$sw_app")"
yq "$sw_v" "$sw_app" >"$work/sw-values.yaml"
if helm pull seaweedfs --repo https://seaweedfs.github.io/seaweedfs/helm --version "$sw_version" --untar -d "$work/sw-chart" >/dev/null 2>&1; then
  if helm template seaweedfs "$work/sw-chart/seaweedfs" -n stores -f "$work/sw-values.yaml" >"$work/sw1.yaml" 2>"$work/sw.err" \
    && helm template seaweedfs "$work/sw-chart/seaweedfs" -n stores -f "$work/sw-values.yaml" >"$work/sw2.yaml" 2>>"$work/sw.err"; then
    sw_toml="$(sel "$work/sw1.yaml" 'select(.kind == "ConfigMap" and .metadata.name == "seaweedfs-security-config") | .data["security.toml"]')"
    sw_env() { line "$work/sw1.yaml" "select(.metadata.name == \"seaweedfs-$1\" and (.kind == \"StatefulSet\" or .kind == \"Deployment\"))
      | .spec.template.spec.containers[0].env[] | select(.name | test(\"^WEED_JWT\")) | .name + \"<-\" + .valueFrom.secretKeyRef.key"; }
    cmp -s "$work/sw1.yaml" "$work/sw2.yaml" \
      && grep -qx '\[grpc\]' <<<"$sw_toml" && ! grep -q '^\[jwt' <<<"$sw_toml" && ! grep -qi 'key = "[^/]' <<<"$sw_toml" \
      && [ "$(line "$work/sw1.yaml" 'select(.kind == "Certificate") | .metadata.name' | tr ' ' '\n' | grep -cE '^seaweedfs-(ca|master|volume|filer|client)-cert$')" = 5 ] \
      && [ "$(sw_env master)" = "WEED_JWT_SIGNING_KEY<-volume-write" ] && [ "$(sw_env volume)" = "WEED_JWT_SIGNING_KEY<-volume-write" ] \
      && [ "$(sw_env filer | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')" \
        = "WEED_JWT_FILER_SIGNING_KEY<-filer-write WEED_JWT_FILER_SIGNING_READ_KEY<-filer-read WEED_JWT_SIGNING_KEY<-volume-write" ] \
      && [ "$(sw_env s3 | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')" = "WEED_JWT_FILER_SIGNING_KEY<-filer-write WEED_JWT_FILER_SIGNING_READ_KEY<-filer-read" ] \
      && sel "$work/sw1.yaml" 'select(.kind == "StatefulSet" and .metadata.name == "seaweedfs-master") | .spec.template.spec.containers[0].command[2]' | grep -q -- '-disableHttp' \
      && [ "$(line "$work/sw1.yaml" 'select(.kind == "StatefulSet" and .metadata.name == "seaweedfs-filer") | .spec.template.spec.containers[0] | [.livenessProbe.httpGet.path, .readinessProbe.httpGet.path] | .[]')" = "/healthz /readyz" ] \
      && ok "stores-sec: SeaweedFS $sw_version renders the same twice, its security config the gRPC certificates' paths and no key, each server's keys by environment, the master without HTTP" \
      || bad "stores-sec: SeaweedFS $sw_version's render is wrong (two renders differ, a key in its security config, or a server without its keys)"
    # weed shell, in the Job seaweedfs-buckets, reads [grpc] ca and [grpc.client]
    # cert and key: each under a directory the Job mounts from the Secret the
    # chart's Certificate writes.
    sw_paths="$(awk '/^\[/ { section = $0 } /^(ca|cert|key) *=/ && (section == "[grpc]" || section == "[grpc.client]") { gsub(/"/, "", $3); print $3 }' <<<"$sw_toml" | tr '\n' ' ')"
    sw_secret() { sel "$work/sw1.yaml" "select(.kind == \"Certificate\" and .metadata.name == \"seaweedfs-$1-cert\") | .spec.secretName"; }
    [ "$sw_paths" = "/usr/local/share/ca-certificates/ca/tls.crt /usr/local/share/ca-certificates/client/tls.crt /usr/local/share/ca-certificates/client/tls.key " ] \
      && [ "$(sw_secret ca) $(sw_secret client)" = "seaweedfs-ca-cert seaweedfs-client-cert" ] \
      && [ -z "$(sel "$work/sw1.yaml" 'select(.kind == "Job") | .metadata.name')" ] \
      && ok "stores-sec: SeaweedFS $sw_version renders no bucket hook, and seaweedfs-buckets mounts the CA and the client certificate where its security config names them" \
      || bad "stores-sec: SeaweedFS $sw_version renders a bucket hook, or its client's certificate paths ($sw_paths) or Secrets are not what seaweedfs-buckets mounts"
    if kubeconform -strict -ignore-missing-schemas -summary "$work/sw1.yaml" >/dev/null; then ok "stores-sec: SeaweedFS's render passes kubeconform"
    else bad "stores-sec: SeaweedFS's render fails kubeconform"; fi
  else
    bad "stores-sec: helm template seaweedfs $sw_version: $(head -c 300 "$work/sw.err")"
  fi
else
  echo "skip: seaweedfs $sw_version could not be fetched; its render is not checked"
fi

# --- The bucket media (infrared-docs-internal ADR 0087, D4) --------------------------
# With MediaStore (the operator's INFRARED_MEDIA_STORE, the Infrared chart's
# summaryvideo.store) both or objectStore, Infrared's API keeps its videos and
# pictures in SeaweedFS's bucket media: the bucket is made with the others (by
# the chart's hook, or under mutual TLS by the Job seaweedfs-buckets); the S3
# identity media reaches it alone (Read, Write, List and Tagging), and
# storage-reader only lists each bucket; the gateways read both keys from the
# Secrets the PreSync hook makes, and roll on the new set; the store copies both
# keys into the API's namespace alone, after the store; media joins the hourly
# copy and the restore, whose identities reach it; and the API's pods pass the
# stores' fence to the gateway's 8333. Against the same render with the store
# volume (MediaStore empty), only those files change: the infrared Application
# does not carry it, since the install's values file moves summaryvideo.store
# both ways. Without the stores it changes nothing, and hack/render refuses any
# value the chart does not name.
"$work/render" -out "$work/media-alone" -cluster demo -flavor k3s -build-registry "" -media-store both >/dev/null
[ -z "$(d3_diff "$work/k3s" "$work/media-alone")" ] \
  && ok "media-alone: without the stores, the media store changes nothing" \
  || bad "media-alone: without the stores, the media store changes '$(d3_diff "$work/k3s" "$work/media-alone")'"
if "$work/render" -out "$work/media-bad" -cluster demo -flavor k3s -build-registry "" -stores -media-store bucket >/dev/null 2>"$work/media-bad.err"; then
  bad "media-bad: hack/render took the media store bucket"
elif grep -q 'summaryvideo.store' "$work/media-bad.err"; then
  ok "media-bad: hack/render refuses a media store the chart does not name"
else
  bad "media-bad: hack/render refused the media store bucket without naming summaryvideo.store: $(head -c 200 "$work/media-bad.err")"
fi
# The one install's shape (Substrate, a backup bucket), against pulls-open, the same with the store volume.
yq -p json -o json '. + {"MediaStore": "both"}' "$work/substrate.json" >"$work/media.json"
"$work/render" -out "$work/media" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/media.json" >/dev/null
want_media="README.md components/seaweedfs/backup.yaml components/seaweedfs/identities.yaml components/seaweedfs/prepare.yaml"
want_media="$want_media components/stores-credentials/store.yaml registry/clusters/demo-pl/components/seaweedfs.yaml"
want_media="$want_media registry/clusters/demo-pl/components/stores-credentials.yaml"
[ "$(d3_diff "$work/pulls-open" "$work/media")" = "$(words "$want_media")" ] \
  && ok "media: renders what the store volume does, but $want_media" \
  || bad "media: differs from the store volume in '$(d3_diff "$work/pulls-open" "$work/media")', want '$want_media'"
m_ids="$(sel "$work/media/components/seaweedfs/identities.yaml" 'select(.kind == "Secret" and .metadata.name == "seaweedfs-s3-identities") | .stringData.seaweedfs_s3_config')"
# shellcheck disable=SC2016 # the identities' own words, matched as they render
[ "$(yq -p json -r '.identities[] | .name + "=" + (.actions | join(","))' <<<"$m_ids" | grep -E '^(media|storage-reader|backup)=' | tr '\n' ' ')" \
    = "media=Read:media,Write:media,List:media,Tagging:media storage-reader=List:ate-snapshots,List:registry,List:media backup=Read:ate-snapshots,List:ate-snapshots,Read:registry,List:registry,Read:media,List:media " ] \
  && [ -z "$(yq -p json -r '.identities[].actions[] | select(test(":") | not)' <<<"$m_ids")" ] \
  && [ "$(yq -p json -r '.identities[] | select(.name == "media" or .name == "storage-reader") | .credentials[0] | .accessKey + " " + .secretKey' <<<"$m_ids" | tr '\n' ' ')" \
    = '${S3_MEDIA_ACCESS_KEY_ID} ${S3_MEDIA_SECRET_ACCESS_KEY} ${S3_STORAGE_READER_ACCESS_KEY_ID} ${S3_STORAGE_READER_SECRET_ACCESS_KEY} ' ] \
  && ok "media: the identity media reaches the bucket media alone, storage-reader only lists each bucket, backup reads media too, no key in the repo" \
  || bad "media: the S3 identities are wrong: $m_ids"
m_sw="$work/media/registry/clusters/demo-pl/components/seaweedfs.yaml"
[ "$(sel "$m_sw" "$sw_v | .s3.createBuckets[].name" | tr '\n' ' ')" = "ate-snapshots registry media " ] \
  && [ "$(sel "$m_sw" "$sw_v | .s3.podAnnotations[\"infrared.darkshift.io/s3-identities\"]")" = "ate-snapshots ate-snapshots-v1 registry media storage-reader backup" ] \
  && [ "$(yq -o json -I0 "$sw_v | .s3.extraEnvironmentVars | to_entries | map(select(.key | test(\"^S3_(MEDIA|STORAGE_READER)_\")) | .key + \"<-\" + .value.secretKeyRef.name + \"/\" + .value.secretKeyRef.key) | sort" "$m_sw")" \
    = '["S3_MEDIA_ACCESS_KEY_ID<-seaweedfs-s3-media/AWS_ACCESS_KEY_ID","S3_MEDIA_SECRET_ACCESS_KEY<-seaweedfs-s3-media/AWS_SECRET_ACCESS_KEY","S3_STORAGE_READER_ACCESS_KEY_ID<-seaweedfs-s3-storage-reader/AWS_ACCESS_KEY_ID","S3_STORAGE_READER_SECRET_ACCESS_KEY<-seaweedfs-s3-storage-reader/AWS_SECRET_ACCESS_KEY"]' ] \
  && ok "media: the chart's hook makes the bucket media, and the gateways read the two identities' keys and roll on them" \
  || bad "media: SeaweedFS's Application does not make the bucket media or hand the gateways its identities' keys"
m_prep="$work/media/components/seaweedfs/prepare.yaml"
[ "$(prep_env "$m_prep" IDENTITIES)" = "ate-snapshots ate-snapshots-v1 registry media storage-reader backup" ] \
  && [ "$(sorted "$m_prep" 'select(.kind == "Role" and .metadata.name == "seaweedfs-prepare") | .rules[0].resourceNames[]')" \
    = "seaweedfs-s3-ate-snapshots seaweedfs-s3-ate-snapshots-v1 seaweedfs-s3-backup seaweedfs-s3-media seaweedfs-s3-registry seaweedfs-s3-storage-reader" ] \
  && [ "$(sel "$work/media/components/seaweedfs/backup.yaml" 'select(.kind == "CronJob") | .spec.jobTemplate.spec.template.spec.containers[0].env[] | select(.name == "BUCKETS") | .value')" \
    = "ate-snapshots registry media" ] \
  && ok "media: the PreSync hook makes the two identities' Secrets once, and the hourly copy carries media" \
  || bad "media: the hook does not make the identities' Secrets, or the hourly copy leaves media out"
m_store="$work/media/components/stores-credentials/store.yaml"
m_es() { line "$m_store" "select(.kind == \"ExternalSecret\" and .metadata.name == \"$1\") | .metadata.namespace + \" \" + .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] + \" \" + .spec.secretStoreRef.name + \" \" + .spec.target.name + \" \" + (.spec.data | map(.secretKey + \"=\" + .remoteRef.key + \"/\" + .remoteRef.property) | join(\",\"))"; }
[ "$(m_es infrared-media-s3)" = "infrared 2 infrared-stores infrared-media-s3 AWS_ACCESS_KEY_ID=seaweedfs-s3-media/AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY=seaweedfs-s3-media/AWS_SECRET_ACCESS_KEY" ] \
  && [ "$(m_es infrared-storage-reader-s3)" = "infrared 2 infrared-stores infrared-storage-reader-s3 AWS_ACCESS_KEY_ID=seaweedfs-s3-storage-reader/AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY=seaweedfs-s3-storage-reader/AWS_SECRET_ACCESS_KEY" ] \
  && [ "$(sorted "$m_store" 'select(.kind == "Role") | .rules[0].resourceNames[]')" \
    = "postgres-substrate-v1-owner-user postgres-substrate-v1-readwrite-user seaweedfs-s3-ate-snapshots-v1 seaweedfs-s3-media seaweedfs-s3-registry seaweedfs-s3-storage-reader" ] \
  && [ "$(sorted "$m_store" 'select(.kind == "ClusterSecretStore") | .spec.conditions[0].namespaces[]')" = "ate-system infrared registry" ] \
  && ok "media: infrared-stores copies the two identities' keys into the API's namespace, after the store, and no other namespace gets them" \
  || bad "media: the API's keys to the bucket media are not copied as they should be: $(m_es infrared-media-s3)"
for c in seaweedfs stores-credentials; do
  if kubectl kustomize "$work/media/components/$c" >"$work/media-$c.yaml" \
    && kubeconform -strict -ignore-missing-schemas -summary "$work/media-$c.yaml" >/dev/null; then
    ok "media: components/$c builds and passes kubeconform"
  else
    bad "media: components/$c does not build or pass kubeconform"
  fi
done
# The API's door in the stores' fence, with the network fence on, and none without the bucket.
api_in() { yq -N -o json -I0 'select(.kind == "NetworkPolicy" and .metadata.namespace == "stores") | .spec.ingress[] | select(.from[0].podSelector.matchLabels["app.kubernetes.io/component"] == "api") | sort_keys(..)' "$1" 2>/dev/null || true; }
yq -p json -o json '. + {"MediaStore": "objectStore"}' "$work/fence.json" >"$work/media-fence.json"
"$work/render" -out "$work/media-fence" -cluster demo-fn -flavor k3s -build-registry "$zot_registry" -data "$work/media-fence.json" >/dev/null
[ "$(api_in "$work/media-fence/components/postgres/fence.yaml")" \
    = '{"from":[{"namespaceSelector":{"matchLabels":{"kubernetes.io/metadata.name":"infrared"}},"podSelector":{"matchLabels":{"app.kubernetes.io/component":"api","app.kubernetes.io/part-of":"infrared"}}}],"ports":[{"port":8080,"protocol":"TCP"},{"port":8888,"protocol":"TCP"},{"port":8333,"protocol":"TCP"}]}' ] \
  && [ "$(api_in "$work/fence/components/postgres/fence.yaml")" \
    = '{"from":[{"namespaceSelector":{"matchLabels":{"kubernetes.io/metadata.name":"infrared"}},"podSelector":{"matchLabels":{"app.kubernetes.io/component":"api","app.kubernetes.io/part-of":"infrared"}}}],"ports":[{"port":8080,"protocol":"TCP"},{"port":8888,"protocol":"TCP"}]}' ] \
  && [ "$(d3_diff "$work/fence" "$work/media-fence")" = "$(words "${want_media//demo-pl/demo-fn} components/postgres/fence.yaml")" ] \
  && ok "media-fence: the stores' fence admits Infrared's API's pods to the volume servers' 8080 and the filer's 8888, and to the S3 gateway's 8333 only with the bucket media" \
  || bad "media-fence: the API's door in the stores' fence is wrong: $(api_in "$work/media-fence/components/postgres/fence.yaml")"
# Under mutual TLS the Job seaweedfs-buckets makes it, as it makes the others.
yq -p json -o json '. + {"MediaStore": "both"}' "$work/stores-sec.json" >"$work/media-sec.json"
"$work/render" -out "$work/media-sec" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/media-sec.json" >/dev/null
[ "$(sel "$work/media-sec/components/seaweedfs/prepare.yaml" "$bj_pod | .containers[0].env[] | select(.name == \"BUCKETS\") | .value")" = "ate-snapshots registry media" ] \
  && [ "$(sel "$work/media-sec/registry/clusters/demo-pl/components/seaweedfs.yaml" "$sw_v | .s3 | has(\"createBuckets\")")" = false ] \
  && ok "media-sec: under mutual TLS, the Job seaweedfs-buckets makes the bucket media with the others" \
  || bad "media-sec: under mutual TLS, the bucket media is not made by the Job seaweedfs-buckets"
# A restore copies media back, as the identity restore, which reaches it.
yq -p json -o json '. + {"MediaStore": "objectStore"}' "$work/restore.json" >"$work/media-restore.json"
"$work/render" -out "$work/media-restore" -cluster demo-rs -flavor k3s -build-registry "$zot_registry" -data "$work/media-restore.json" >/dev/null
[ "$(sel "$work/media-restore/components/stores-restore/restore.yaml" 'select(.kind == "Job" and .metadata.name == "stores-restore") | .spec.template.spec.initContainers[] | select(.name == "copy") | .env[] | select(.name == "BUCKETS") | .value')" \
    = "ate-snapshots registry media" ] \
  && [ "$(sel "$work/media-restore/components/seaweedfs/identities.yaml" 'select(.kind == "Secret") | .stringData.seaweedfs_s3_config' | yq -p json -r '.identities[] | select(.name == "restore") | .actions | join(",")')" \
    = "Read:ate-snapshots,Write:ate-snapshots,List:ate-snapshots,Read:registry,Write:registry,List:registry,Read:media,Write:media,List:media" ] \
  && ok "media-restore: a restore copies the bucket media back too, as the identity restore" \
  || bad "media-restore: a restore leaves the bucket media out"
# The bucket alone, with no registry and no backups: the store renders for the API's keys alone.
"$work/render" -out "$work/media-only" -cluster demo-sp -flavor k3s -build-registry "" -stores -media-store objectStore >/dev/null
mo_store="$work/media-only/components/stores-credentials/store.yaml"
[ "$(sorted "$mo_store" 'select(.kind == "Role") | .rules[0].resourceNames[]')" = "seaweedfs-s3-media seaweedfs-s3-storage-reader" ] \
  && [ "$(sorted "$mo_store" 'select(.kind == "ClusterSecretStore") | .spec.conditions[0].namespaces[]')" = "infrared" ] \
  && holds_objects "$work/media-only/registry/clusters/demo-sp/components/stores-credentials.yaml" \
  && ! holds_objects "$work/stores-plain/registry/clusters/demo-sp/components/stores-credentials.yaml" \
  && kubectl kustomize "$work/media-only/components/stores-credentials" >"$work/media-only-credentials.yaml" \
  && kubeconform -strict -ignore-missing-schemas -summary "$work/media-only-credentials.yaml" >/dev/null \
  && ok "media-only: with the stores alone, stores-credentials renders for the API's keys, and hands out nothing else" \
  || bad "media-only: with the stores alone, stores-credentials does not render for the API's keys alone"

# --- The stores' org layout and the registry's pause (ADR 0087 D2, D3, D7) -----------
# StoresOrgLayout (the Installation's status.storage.layout org, which the
# operator sets only once a migration has copied, verified and deleted every
# repository's files into the layout) renders the registry at the bucket's
# root: zot-base's S3 driver has no rootdirectory key at all, and nothing else
# of zot-base changes but its comment; Zot's pods carry the annotation
# infrared.darkshift.io/storage-root, so a change of root rolls them; the
# builder is pushed to platform/images/kpack-builder; and nothing of Agent
# Substrate 1.0 changes, whose snapshots go under one location of its own and
# which has no test actors. RegistryPaused (a migration's Pausing,
# Copying and Rooting phases) renders Zot with replicaCount 0 and changes
# nothing else, byte for byte. Without the stores and the registry neither
# changes anything.
"$work/render" -out "$work/layout-alone" -cluster demo -flavor k3s -build-registry "" -stores-org-layout -registry-paused >/dev/null
"$work/render" -out "$work/layout-stores" -cluster demo-sp -flavor k3s -build-registry "" -stores -stores-org-layout -registry-paused >/dev/null
[ -z "$(d3_diff "$work/k3s" "$work/layout-alone")" ] && [ -z "$(d3_diff "$work/stores-plain" "$work/layout-stores")" ] \
  && ok "layout-alone: without the stores and the registry, the layout and the pause change nothing" \
  || bad "layout-alone: without the registry, the layout or the pause change '$(d3_diff "$work/k3s" "$work/layout-alone") $(d3_diff "$work/stores-plain" "$work/layout-stores")'"
# The one install's shape (Substrate, builds to the registry), against
# pulls-open, the same with both fields off.
yq -p json -o json '. + {"StoresOrgLayout": true}' "$work/substrate.json" >"$work/layout.json"
yq -p json -o json '. + {"RegistryPaused": true}' "$work/substrate.json" >"$work/paused.json"
yq -p json -o json '. + {"StoresOrgLayout": true, "RegistryPaused": true}' "$work/substrate.json" >"$work/layout-paused.json"
for v in layout paused layout-paused; do
  "$work/render" -out "$work/$v" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/$v.json" >/dev/null
done
want_layout="README.md components/builds/README.md components/builds/builder.yaml components/zot/base.yaml"
want_layout="$want_layout registry/clusters/demo-pl/components/zot.yaml"
[ "$(d3_diff "$work/pulls-open" "$work/layout")" = "$(words "$want_layout")" ] \
  && ok "layout: renders what the layout off does, but $want_layout" \
  || bad "layout: differs from the layout off in '$(d3_diff "$work/pulls-open" "$work/layout")', want '$want_layout'"
zot_app="registry/clusters/demo-pl/components/zot.yaml"
zv='.spec.sources[] | select(.chart == "zot") | .helm.valuesObject'
# replicaCount set back to 1 makes the paused Application today's, and the
# files differ in that line alone.
paused_lines() { { diff "$1/$zot_app" "$2/$zot_app" || true; } | grep -E '^[<>]' | tr '\n' '|'; }
[ "$(d3_diff "$work/pulls-open" "$work/paused")" = "$zot_app" ] \
  && [ "$(paused_lines "$work/pulls-open" "$work/paused")" = "<           replicaCount: 1|>           replicaCount: 0|" ] \
  && [ "$(d3_diff "$work/layout" "$work/layout-paused")" = "$zot_app" ] \
  && [ "$(paused_lines "$work/layout" "$work/layout-paused")" = "<           replicaCount: 1|>           replicaCount: 0|" ] \
  && [ "$(sel "$work/paused/$zot_app" "$zv | .replicaCount")" = 0 ] \
  && ok "paused: Zot's Application renders replicaCount 0 and nothing else changes, with the layout or without" \
  || bad "paused: the pause changes more than Zot's replicaCount: $(d3_diff "$work/pulls-open" "$work/paused") $(paused_lines "$work/pulls-open" "$work/paused")"
# zot-base: today's config.json without rootdirectory, byte for byte as JSON.
zb_config() { sel "$1/components/zot/base.yaml" 'select(.kind == "ConfigMap" and .metadata.name == "zot-base") | .data["config.json"]'; }
[ "$(zb_config "$work/layout" | jq -c '.storage.storageDriver | has("rootdirectory")')" = false ] \
  && [ "$(zb_config "$work/pulls-open" | jq -c -S 'del(.storage.storageDriver.rootdirectory)')" = "$(zb_config "$work/layout" | jq -c -S .)" ] \
  && [ "$(zb_config "$work/pulls-open" | jq -r '.storage.storageDriver.rootdirectory')" = /zot ] \
  && ok "layout: zot-base keeps Zot's repositories at the bucket's root, its S3 driver with no rootdirectory, and nothing else of the config changes" \
  || bad "layout: zot-base's config is not today's without the rootdirectory: $(zb_config "$work/layout" | jq -c .storage.storageDriver)"
# Zot's Application: the annotation naming the root, nothing else of its values.
[ "$(sel "$work/layout/$zot_app" "$zv | .podAnnotations[\"infrared.darkshift.io/storage-root\"]")" = "s3://registry/" ] \
  && [ -z "$(sel "$work/pulls-open/$zot_app" "$zv | .podAnnotations[\"infrared.darkshift.io/storage-root\"] // \"\"")" ] \
  && [ "$(yq -o json -I0 "$zv | del(.podAnnotations[\"infrared.darkshift.io/storage-root\"])" "$work/layout/$zot_app")" \
    = "$(yq -o json -I0 "$zv" "$work/pulls-open/$zot_app")" ] \
  && ok "layout: Zot's pods carry the annotation naming the root, s3://registry/, so a change of root rolls them, and nothing else of Zot's values changes" \
  || bad "layout: Zot's pod annotation for its root is wrong, or other values changed"
# The platform's own names: the builder.
lay_builds="$work/layout/components/builds/builder.yaml"
[ "$(sel "$lay_builds" 'select(.kind == "ClusterBuilder") | .spec.tag')" = "$zot_registry/platform/images/kpack-builder" ] \
  && [ "$(sel "$work/pulls-open/components/builds/builder.yaml" 'select(.kind == "ClusterBuilder") | .spec.tag')" = "$zot_registry/platform/kpack-builder" ] \
  && ok "layout: the builder is pushed to $zot_registry/platform/images/kpack-builder" \
  || bad "layout: the ClusterBuilder's tag is $(sel "$lay_builds" 'select(.kind == "ClusterBuilder") | .spec.tag')"
# With RegistryPulls, the layout changes nothing of zot-base's rules: no one
# reads anything without a login, the root aside.
yq -p json -o json '. + {"StoresOrgLayout": true}' "$work/pulls.json" >"$work/pulls-layout.json"
"$work/render" -out "$work/pulls-layout" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/pulls-layout.json" >/dev/null
[ "$(zb_rules "$work/pulls-layout" '.http.accessControl.repositories | keys')" = '["**","platform/**"]' ] \
  && [ "$(zb_config "$work/pulls" | jq -c -S 'del(.storage.storageDriver.rootdirectory)')" = "$(zb_config "$work/pulls-layout" | jq -c -S .)" ] \
  && [ "$(d3_diff "$work/pulls" "$work/pulls-layout")" = "$(words "$want_layout")" ] \
  && ok "pulls-layout: with pulls by identity, the layout changes nothing of zot-base but the root: no one reads without a login" \
  || bad "pulls-layout: zot-base's rules are $(zb_rules "$work/pulls-layout" '.http.accessControl.repositories | keys')"
for c in zot builds substrate-actors; do
  if kubectl kustomize "$work/layout/components/$c" >"$work/layout-$c.yaml" \
    && kubeconform -strict -ignore-missing-schemas -summary "$work/layout-$c.yaml" >/dev/null; then
    ok "layout: components/$c builds and passes kubeconform"
  else
    bad "layout: components/$c does not build or pass kubeconform"
  fi
done

# --- The objects outside the cluster (ObjectStore) --------------------------------------
# ObjectStore (the chart's stores.objectStore) with the provider gcs keeps the
# stores' objects in two buckets on Google Cloud Storage: on everything that
# needs SeaweedFS or the platform's Postgres (Substrate, the copies, a restore,
# the bucket media, the applier, the stores' security, the fence, on GKE's
# nodes), none of them renders, no wait names them, no object reads an S3 key,
# and Zot's driver is gcs. The tenants' store alone brings CloudNativePG back.
# An install without the field renders as before (every variant above).
os_json='{"ObjectStore": {"Provider": "gcs", "Registry": "acme-registry", "Media": "acme-media"}}'
yq -p json -o json '. + '"$os_json"' + {"SubstrateCapable": true, "MediaStore": "objectStore", "StorePaths": true, "StoresMigration": true,
    "StoresSecurity": true, "NetworkPolicies": true} | .Restore = {"Point": "'"$restore_point"'", "Artifact": "'"$restore_point"'.irbackup"}' \
  "$work/gcs-gke.json" >"$work/objects.json"
yq -p json -o json '. + {"TenantStores": true}' "$work/objects.json" >"$work/objects-tenants.json"
yq -p json -o json '. + {"StoresOrgLayout": true}' "$work/objects.json" >"$work/objects-layout.json"
for v in objects objects-tenants objects-layout; do
  "$work/render" -out "$work/$v" -cluster demo-ob -flavor k3s -build-registry "$zot_registry" -data "$work/$v.json" >/dev/null
done
ob_reg="$work/objects/registry/clusters/demo-ob/components"
left=""
for a in seaweedfs postgres cloudnative-pg stores-credentials stores-restore substrate-crds substrate-podcert substrate substrate-actors; do
  while IFS= read -r f; do holds_objects "$f" && left="$left ${f#"$work/objects/"}"; done \
    < <(echo "$ob_reg/$a.yaml"; [ ! -d "$work/objects/components/$a" ] || find "$work/objects/components/$a" -name '*.yaml' ! -name kustomization.yaml)
done
[ -z "$left" ] && holds_objects "$ob_reg/zot.yaml" \
  && ok "objects: no SeaweedFS, Postgres, CloudNativePG, stores' credentials, copy, restore or Substrate, and Zot is there" \
  || bad "objects: what the cloud's object store replaces still renders, or Zot does not:$left"
# No object names what is not there: comments aside, no file of the repo does,
# but the lease lanes and the metrics' rules, which every install has.
named="$(find "$work/objects" -name '*.yaml' ! -path '*/components/api-priority/*' ! -name 'victoria-metrics-k8s-stack.yaml' ! -path '*/components/argocd/*' \
  -exec grep -lE '^[^#]*(seaweedfs|postgres-rw|restore-stores|infrared-stores|zot-s3|AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY)|namespace: stores)' {} + || true)"
[ -z "$named" ] && ok "objects: nothing waits for the stores, reads an S3 key or names the namespace stores" \
  || bad "objects: still named: ${named//"$work/objects/"/}"
ob_want='{"name":"gcs","rootdirectory":"/zot","bucket":"acme-registry"}'
ob_driver() { zb_config "$1" | jq -c '.storage.storageDriver'; }
[ "$(ob_driver "$work/objects")" = "$ob_want" ] && [ "$(ob_driver "$work/objects-layout")" = "$ob_want" ] \
  && [ "$(zb_config "$work/objects" | jq -c -S 'del(.storage.storageDriver)')" = "$(zb_config "$work/gcs-gke" | jq -c -S 'del(.storage.storageDriver)')" ] \
  && ok "objects: Zot's driver is gcs on the registry bucket under /zot, in the org layout too, with no endpoint and no key, and the rest of zot-base is as before, dedupe off" \
  || bad "objects: zot-base's driver is $(ob_driver "$work/objects"), in the org layout $(ob_driver "$work/objects-layout"), or the rest of its config changed"
[ "$(sel "$ob_reg/zot.yaml" "$zv | .env // \"none\"")" = none ] \
  && [ "$(sel "$ob_reg/zot.yaml" "$zv | .podAnnotations[\"infrared.darkshift.io/storage-root\"]")" = gs://acme-registry/zot ] \
  && [ "$(sel "$work/objects/components/zot/wait.yaml" 'select(.kind == "Job") | .metadata.name')" = zot-config-wait ] \
  && [ "$(sel "$work/objects/components/zot/wait.yaml" 'select(.kind == "Job") | .spec.template.spec.containers[0].env[] | select(.name == "WAIT_SECRETS") | .value')" = "registry/zot-config registry/zot-auth" ] \
  && ok "objects: Zot reads no key from its environment, its pod names its bucket, and it waits for the operator's two Secrets alone" \
  || bad "objects: Zot's environment, its annotation or its wait is wrong"
[ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.stores' "$ob_reg/infrared.yaml")" \
    = '{"enabled":true,"objectStore":{"provider":"gcs","buckets":{"registry":"acme-registry","media":"acme-media"}}}' ] \
  && ok "objects: the infrared Application carries stores.objectStore" \
  || bad "objects: the infrared Application carries stores $(yq -o json -I0 '.spec.sources[0].helm.valuesObject.stores' "$ob_reg/infrared.yaml")"
ob_changed="$(d3_diff "$work/objects" "$work/objects-tenants")"
ob_cnpg=registry/clusters/demo-ob/components/cloudnative-pg.yaml
grep -qw "$ob_cnpg" <<<"$ob_changed" && ! grep -qE 'components/(postgres|seaweedfs)' <<<"$ob_changed" \
  && [ "$(sel "$work/objects-tenants/$ob_cnpg" '.spec.sources[].chart')" = cloudnative-pg ] \
  && grep -q 'https://cloudnative-pg.github.io/charts' <<<"$(sel "$work/objects-tenants/components/appprojects/appprojects.yaml" 'select(.metadata.name == "platform") | .spec.sourceRepos[]')" \
  && ! grep -qE 'cloudnative-pg|seaweedfs' <<<"$(sel "$work/objects/components/appprojects/appprojects.yaml" 'select(.metadata.name == "platform") | .spec.sourceRepos[]')" \
  && ok "objects-tenants: the tenants' store alone brings CloudNativePG back, and the project platform its chart's repository" \
  || bad "objects-tenants: CloudNativePG or its repository is wrong: $ob_changed"
if kubectl kustomize "$work/objects/components/zot" >"$work/objects-zot.yaml" \
  && kubeconform -strict -ignore-missing-schemas -summary "$work/objects-zot.yaml" >/dev/null; then
  ok "objects: components/zot builds and passes kubeconform"
else
  bad "objects: components/zot does not build or pass kubeconform"
fi
# The ServiceAccount the bucket's grant names is the one Zot's chart makes.
if helm template zot zot --repo https://zotregistry.dev/helm-charts --version "$(sel "$ob_reg/zot.yaml" '.spec.sources[] | select(.chart == "zot") | .targetRevision')" \
    -n registry -f <(yq "$zv" "$ob_reg/zot.yaml") >"$work/objects-zot-chart.yaml" 2>/dev/null; then
  [ "$(sel "$work/objects-zot-chart.yaml" 'select(.kind == "Deployment") | .spec.template.spec.serviceAccountName')" = zot ] \
    && ok "objects: Zot's pod runs as the ServiceAccount registry/zot, which the bucket's grant names" \
    || bad "objects: Zot's pod runs as another ServiceAccount than registry/zot"
else
  echo "skip: Zot's chart could not be fetched; its ServiceAccount's name is not checked"
fi

# --- The stores' applier (ADR 0087 D5 to D7, D10) ---------------------------------------
# StorePaths (the operator's INFRARED_STORES_POLICIES, the chart's
# stores.policies.enabled) and StoresMigration (a migration between the stores'
# layouts runs, which starts the applier's Jobs by its CronJob's name) render,
# with the stores, the CronJob stores/seaweedfs-paths: daily at 03:17 UTC, its
# schedule suspended while a migration runs, one run at a time and none run
# again by Kubernetes. Its Role gets infrared-store-paths, and gets and patches
# infrared-store-paths-applied and infrared-store-moves, by name and nothing
# else. The container weed (SeaweedFS's weed from its pinned image, grpcurl,
# the S3 keys of the identities registry and ate-snapshots) mounts no
# Kubernetes token; the sidecar journal alone does, and nothing of SeaweedFS's.
# Under mutual TLS the container weed mounts what the Job seaweedfs-buckets
# does, the CA's certificate alone of the CA; without cert-manager, plain gRPC.
# It runs in stores, inside the stores' fence, which needs no new door. Against
# the same render without them only the applier's files change; without the
# stores, nothing. The scripts never move or rename a file; what they do is
# scripts/store-applier-test.sh's, which runs them against a pretend SeaweedFS
# and API: the owner's rule, nothing deleted before its copy is verified at its
# new path, and the operator's two contracts.
"$work/render" -out "$work/paths-alone" -cluster demo -flavor k3s -build-registry "" -store-paths -stores-migration >/dev/null
[ -z "$(d3_diff "$work/k3s" "$work/paths-alone")" ] \
  && ok "paths-alone: without the stores, the applier's fields change nothing" \
  || bad "paths-alone: without the stores, the applier's fields change '$(d3_diff "$work/k3s" "$work/paths-alone")'"
for v in paths:StorePaths migration:StoresMigration; do
  yq -p json -o json '. + {"'"${v#*:}"'": true}' "$work/substrate.json" >"$work/${v%%:*}.json"
  "$work/render" -out "$work/${v%%:*}" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/${v%%:*}.json" >/dev/null
done
want_paths="README.md components/seaweedfs/kustomization.yaml components/seaweedfs/paths.yaml"
want_paths="$want_paths components/seaweedfs/scripts/store-journal.sh components/seaweedfs/scripts/store-paths.sh"
[ "$(d3_diff "$work/pulls-open" "$work/paths")" = "$(words "$want_paths")" ] \
  && [ "$(d3_diff "$work/pulls-open" "$work/migration")" = "$(words "$want_paths")" ] \
  && [ "$(d3_diff "$work/paths" "$work/migration")" = components/seaweedfs/paths.yaml ] \
  && ok "paths: renders what the applier off does, but $want_paths; a migration alone renders the same files, and differs only in paths.yaml" \
  || bad "paths: differs from the applier off in '$(d3_diff "$work/pulls-open" "$work/paths")', want '$want_paths'"
for v in paths migration; do
  if kubectl kustomize "$work/$v/components/seaweedfs" >"$work/$v-seaweedfs.yaml" \
    && kubeconform -strict -ignore-missing-schemas -summary "$work/$v-seaweedfs.yaml" >/dev/null; then
    ok "$v: components/seaweedfs builds and passes kubeconform"
  else
    bad "$v: components/seaweedfs does not build or pass kubeconform"
  fi
done
pb="$work/paths-seaweedfs.yaml"
cj='select(.kind == "CronJob" and .metadata.name == "seaweedfs-paths")'
pod="$cj | .spec.jobTemplate.spec.template.spec"
[ "$(sel "$pb" "$cj | .metadata.namespace + \" \" + .spec.schedule + \" \" + .spec.timeZone + \" \" + .spec.concurrencyPolicy + \" \" + (.spec.suspend | tostring)")" \
    = "stores 17 3 * * * Etc/UTC Forbid false" ] \
  && [ "$(sel "$work/migration-seaweedfs.yaml" "$cj | .spec.suspend")" = true ] \
  && [ "$(sel "$pb" "$cj | .spec.jobTemplate.metadata.labels[\"app.kubernetes.io/name\"] + \" \" + (.spec.jobTemplate.spec.backoffLimit | tostring)")" = "seaweedfs-paths 0" ] \
  && [ "$(sel "$pb" "$pod | .serviceAccountName + \" \" + (.automountServiceAccountToken | tostring) + \" \" + .restartPolicy")" = "seaweedfs-paths false Never" ] \
  && ok "paths: the CronJob stores/seaweedfs-paths runs daily at 03:17 UTC, one run at a time and none run again by Kubernetes, suspended while a migration runs" \
  || bad "paths: the CronJob seaweedfs-paths is wrong: $(yq -o json -I0 "$cj | .spec | del(.jobTemplate)" "$pb")"
[ "$(yq -o json -I0 'select(.kind == "Role" and .metadata.name == "seaweedfs-paths") | .rules' "$pb" | jq -c -S .)" \
    = '[{"apiGroups":[""],"resourceNames":["infrared-store-paths"],"resources":["configmaps"],"verbs":["get"]},{"apiGroups":[""],"resourceNames":["infrared-store-paths-applied","infrared-store-moves"],"resources":["configmaps"],"verbs":["get","patch"]}]' ] \
  && [ "$(sel "$pb" 'select(.kind == "RoleBinding" and .metadata.name == "seaweedfs-paths") | .roleRef.name + " " + (.subjects[] | .namespace + "/" + .name)')" = "seaweedfs-paths stores/seaweedfs-paths" ] \
  && [ "$(sel "$pb" 'select(.kind == "ServiceAccount" and .metadata.name == "seaweedfs-paths") | .automountServiceAccountToken')" = false ] \
  && ok "paths: its Role gets infrared-store-paths and patches infrared-store-paths-applied and infrared-store-moves, by name, and nothing else" \
  || bad "paths: the applier's Role is $(yq -o json -I0 'select(.kind == "Role" and .metadata.name == "seaweedfs-paths") | .rules' "$pb")"
# One kind of credential a container: the token for the sidecar alone.
token_vol="$(sel "$pb" "$pod | .volumes[] | select(.projected.sources[]?.serviceAccountToken) | .name")"
sw_image="docker.io/chrislusf/seaweedfs:$(sel "$work/paths/registry/clusters/demo-pl/components/seaweedfs.yaml" "$sw_v | .image.tag")"
k8s_image="$(sed -n -E 's/^SUBSTRATE_K8S_IMAGE=//p' scripts/substrate-lib.sh)"
grpcurl_image="$(sed -n -E 's/^SUBSTRATE_GRPCURL_IMAGE=//p' scripts/substrate-lib.sh)"
[ -n "$token_vol" ] \
  && [ "$(sel "$pb" "$pod | (.initContainers + .containers)[] | select(.volumeMounts[]?.name == \"$token_vol\") | .name")" = journal ] \
  && [ "$(sel "$pb" "$pod | .initContainers[] | select(.name == \"journal\") | .restartPolicy + \" \" + .image")" = "Always $k8s_image" ] \
  && [ "$(sel "$pb" "$pod | .initContainers[] | select(.name == \"journal\") | .volumeMounts[] | select(.name == \"$token_vol\") | .mountPath")" \
    = /var/run/secrets/kubernetes.io/serviceaccount ] \
  && [ -z "$(sel "$pb" "$pod | .initContainers[] | select(.name == \"journal\") | .env[]? | select(.valueFrom) | .name")" ] \
  && [ "$(sel "$pb" "$pod | .containers[] | .name + \" \" + .image")" = "weed $k8s_image" ] \
  && [ "$(sel "$pb" "$pod | .initContainers[] | select(.name == \"weed-binary\") | .image")" = "$sw_image" ] \
  && [ "$(sel "$pb" "$pod | .initContainers[] | select(.name == \"grpcurl-binary\") | .image")" = "$grpcurl_image" ] \
  && [ "$(yq -o json -I0 "$pod | .containers[0].env | map(select(.valueFrom) | .name + \"<-\" + .valueFrom.secretKeyRef.name + \"/\" + .valueFrom.secretKeyRef.key)" "$pb")" \
    = '["S3_REGISTRY_ACCESS_KEY_ID<-seaweedfs-s3-registry/AWS_ACCESS_KEY_ID","S3_REGISTRY_SECRET_ACCESS_KEY<-seaweedfs-s3-registry/AWS_SECRET_ACCESS_KEY","S3_ATE_SNAPSHOTS_ACCESS_KEY_ID<-seaweedfs-s3-ate-snapshots/AWS_ACCESS_KEY_ID","S3_ATE_SNAPSHOTS_SECRET_ACCESS_KEY<-seaweedfs-s3-ate-snapshots/AWS_SECRET_ACCESS_KEY"]' ] \
  && [ "$(sel "$pb" "$pod | .containers[0].env[] | select(.name == \"GRPC_TLS\" or .name == \"BUCKET_COPIES\") | .name + \"=\" + .value" | tr '\n' ' ')" = "GRPC_TLS=false BUCKET_COPIES=2 " ] \
  && ok "paths: the container weed (SeaweedFS's pinned weed, the hooks' grpcurl and alpine/k8s) holds the S3 keys of registry and ate-snapshots and no token; the sidecar journal alone mounts the token, and nothing of SeaweedFS's" \
  || bad "paths: the applier's containers mix their credentials: $(yq -o json -I0 "$pod | [.initContainers[], .containers[]] | map({name, image, mounts: [.volumeMounts[]?.name]})" "$pb")"
scripts_cm="$(sel "$pb" 'select(.kind == "ConfigMap") | .metadata.name')"
[[ "$scripts_cm" == seaweedfs-paths-scripts-* ]] \
  && [ "$(sel "$pb" "$pod | .volumes[] | select(.name == \"scripts\") | .configMap.name")" = "$scripts_cm" ] \
  && [ "$(sel "$pb" 'select(.kind == "ConfigMap") | .data | keys | join(" ")')" = "store-journal.sh store-paths.sh" ] \
  && ok "paths: the scripts reach the pod as $scripts_cm, named by their content" \
  || bad "paths: the scripts' ConfigMap is not the CronJob's: $scripts_cm"
# Under mutual TLS, what seaweedfs-buckets mounts; without cert-manager, nothing.
yq -p json -o json '. + {"StorePaths": true}' "$work/stores-sec.json" >"$work/paths-sec.json"
yq -p json -o json '. + {"StorePaths": true}' "$work/stores-sec-no-cm.json" >"$work/paths-sec-no-cm.json"
yq -p json -o json '. + {"StorePaths": true}' "$work/fence.json" >"$work/paths-fence.json"
yq -p json -o json '. + {"StorePaths": true, "StoresSingleNode": true}' "$work/substrate.json" >"$work/paths-single.json"
for v in paths-sec paths-sec-no-cm paths-single; do
  "$work/render" -out "$work/$v" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/$v.json" >/dev/null
done
"$work/render" -out "$work/paths-fence" -cluster demo-fn -flavor k3s -build-registry "$zot_registry" -data "$work/paths-fence.json" >/dev/null
weed_env() { sel "$1/components/seaweedfs/paths.yaml" "$cj | .spec.jobTemplate.spec.template.spec.containers[0].env[] | select(.name == \"$2\") | .value"; }
weed_mounts() { sel "$1/components/seaweedfs/paths.yaml" "$cj | .spec.jobTemplate.spec.template.spec.containers[0].volumeMounts[] | .name + \":\" + .mountPath" | tr '\n' ' '; }
bucket_mounts() { sel "$1/components/seaweedfs/prepare.yaml" 'select(.kind == "Job" and .metadata.name == "seaweedfs-buckets") | .spec.template.spec.containers[0].volumeMounts[] | select(.name != "tmp") | .name + ":" + .mountPath' | tr '\n' ' '; }
[ "$(weed_env "$work/paths-sec" GRPC_TLS) $(weed_env "$work/paths-sec" GRPC_CERT)" = "true /usr/local/share/ca-certificates/client/tls.crt" ] \
  && [ "$(weed_mounts "$work/paths-sec")" = "tools:/tools scripts:/scripts work:/work tmp:/tmp $(bucket_mounts "$work/stores-sec")" ] \
  && [ "$(sel "$work/paths-sec/components/seaweedfs/paths.yaml" "$cj | .spec.jobTemplate.spec.template.spec.volumes[] | select(.name == \"ca-cert\") | .secret.items[].key")" = tls.crt ] \
  && [ "$(weed_env "$work/paths-sec-no-cm" GRPC_TLS)" = false ] && [ "$(weed_mounts "$work/paths-sec-no-cm")" = "tools:/tools scripts:/scripts work:/work tmp:/tmp " ] \
  && [ "$(weed_env "$work/paths-single" BUCKET_COPIES)" = 1 ] \
  && ok "paths-sec: under mutual TLS the container weed mounts what seaweedfs-buckets does, of the CA its certificate alone; without cert-manager, plain gRPC and no certificate; on one node a file is one copy" \
  || bad "paths-sec: the applier's TLS is wrong: $(weed_mounts "$work/paths-sec")"
# Only the masters' raft leader answers their gRPC: the applier follows it
# (store-paths.sh master_grpc), by /cluster/status, else by each master's own
# name: three of them, or the one master of one node.
masters3="seaweedfs-master-0.seaweedfs-master.stores:19333 seaweedfs-master-1.seaweedfs-master.stores:19333 seaweedfs-master-2.seaweedfs-master.stores:19333"
[ "$(weed_env "$work/paths-sec" MASTER_GRPC_PEERS)" = "$masters3" ] \
  && [ "$(weed_env "$work/paths-single" MASTER_GRPC_PEERS)" = "seaweedfs-master-0.seaweedfs-master.stores:19333" ] \
  && [ "$(weed_env "$work/paths-sec" MASTER_GRPC)" = "seaweedfs-master.stores:19333" ] \
  && ok "paths: the container weed names each master, three or the one of one node, beside the masters' Service, so it reaches the raft leader" \
  || bad "paths: the masters the applier names: '$(weed_env "$work/paths-sec" MASTER_GRPC_PEERS)' and '$(weed_env "$work/paths-single" MASTER_GRPC_PEERS)'"
if kubectl kustomize "$work/paths-sec/components/seaweedfs" >"$work/paths-sec-seaweedfs.yaml" \
  && kubeconform -strict -ignore-missing-schemas -summary "$work/paths-sec-seaweedfs.yaml" >/dev/null; then
  ok "paths-sec: components/seaweedfs builds and passes kubeconform"
else
  bad "paths-sec: components/seaweedfs does not build or pass kubeconform"
fi
[ "$(d3_diff "$work/fence" "$work/paths-fence")" = "$(words "${want_paths//demo-pl/demo-fn}")" ] \
  && [ "$(yq -N -o json -I0 'select(.kind == "NetworkPolicy" and .metadata.namespace == "stores") | .spec.ingress[0]' "$work/paths-fence/components/postgres/fence.yaml")" \
    = '{"from":[{"podSelector":{}}]}' ] \
  && [ "$(sel "$work/paths-fence/components/seaweedfs/paths.yaml" "$cj | .metadata.namespace")" = stores ] \
  && ok "paths-fence: fenced, the applier runs in stores, whose fence admits the namespace's own pods, and no fence changes" \
  || bad "paths-fence: the applier and the stores' fence: '$(d3_diff "$work/fence" "$work/paths-fence")'"
# The scripts: bash that parses, no move in place and no rename anywhere, and
# what they do as the owner's rule and the contracts say.
ps="$work/paths/components/seaweedfs/scripts"
# Two PUTs: the copy, never over a file, and the applier's own manifests,
# which it writes over and which refuse any key outside .infrared-moves/.
bash -n "$ps/store-paths.sh" && bash -n "$ps/store-journal.sh" \
  && ! grep -nE 'fs\.mv|RenameEntry|mv\.from|cp\.from' "$ps/store-paths.sh" "$ps/store-journal.sh" \
  && [ "$(grep -c -- '-H "If-None-Match: \*"' "$ps/store-paths.sh")" = 1 ] && [ "$(grep -c -- '-X PUT' "$ps/store-paths.sh")" = 2 ] \
  && [ "$(grep -c -- '-X PUT .*--data-binary' "$ps/store-paths.sh")" = 1 ] \
  && [ "$(grep -c -- 'case "$(key_of "$1")" in .infrared-moves/\*) ;; \*) return 1 ;; esac' "$ps/store-paths.sh")" = 1 ] \
  && ok "paths: the applier's scripts parse, copy only with If-None-Match: *, write over nothing but their own manifests under .infrared-moves/, and never move or rename a file (no fs.mv, no rename)" \
  || bad "paths: the applier's scripts move, rename or overwrite"
# The journal's wants it takes, for the operator to read before it asks.
[ "$(sel "$pb" "$cj | .metadata.annotations[\"infrared.darkshift.io/store-moves-wants\"]")" \
    = "measure copy delete vacuum precopy final unmark mark retire discard" ] \
  && ok "paths: the CronJob names the journal's wants its applier takes, the online pre-copy's among them" \
  || bad "paths: the CronJob's store-moves-wants is '$(sel "$pb" "$cj | .metadata.annotations")'"
# Every curl gives up rather than hang the Job: a connect timeout and a time
# limit on the line that starts it.
curls="$(grep -hE '(^|[^A-Za-z])curl -' "$ps/store-paths.sh" "$ps/store-journal.sh" | grep -v '^[[:space:]]*#' || true)"
[ -n "$curls" ] && ! grep -vqE -- '--connect-timeout 10 --max-time ' <<<"$curls" \
  && ok "paths: each of the applier's $(grep -c . <<<"$curls") curl calls has a connect timeout and a time limit" \
  || bad "paths: an applier curl without --connect-timeout 10 --max-time: $(grep -vE -- '--connect-timeout 10 --max-time ' <<<"$curls" | head -n 1)"
if scripts/store-applier-test.sh "$ps"; then
  ok "paths: scripts/store-applier-test.sh: the applier keeps the owner's rule and the operator's contracts"
else
  bad "paths: scripts/store-applier-test.sh failed (above)"
fi

# --- The rest of the tenancy (ADR 0066 D4, D5, D6, D10) ---------------------------
# TenantPods and TenantQuotas (the operator's INFRARED_TENANT_PODS and
# INFRARED_TENANT_QUOTAS, each one line of JSON as the chart's block takes it),
# AdmissionPolicies, DenyLogging and ArgoCDRestrictDefaultProject: the operator
# does all of it, so each changes only the infrared Application, which carries
# it under tenancy for Argo CD's adoption to keep. With the stores and the
# registry, the same.
tenancy_pods='{"enabled":true,"placement":{"nodeSelector":{"infrared.darkshift.io/pool":"tenants"},"tolerations":[{"key":"infrared.darkshift.io/tenants","operator":"Equal","value":"true","effect":"NoSchedule"}],"runtimeClassName":"gvisor"}}'
tenancy_quotas='{"enabled":true,"zones":{"cpu":"2","memory":"4Gi","storage":"10Gi","pods":20,"volumes":4},"builds":{"concurrency":2,"memory":"4Gi"}}'
tenancy_want="$(jq -c -S -n --argjson p "$tenancy_pods" --argjson q "$tenancy_quotas" \
  '{tenantPods: $p, quotas: $q, admissionPolicies: {enabled: true}, denyLogging: {enabled: true}, argoCD: {restrictDefaultProject: true}}')"
"$work/render" -out "$work/tenancy" -cluster demo -flavor k3s -build-registry "" -tenant-pods "$tenancy_pods" -tenant-quotas "$tenancy_quotas" \
  -admission-policies -deny-logging -argocd-restrict-default-project >/dev/null
[ "$(d3_diff "$work/k3s" "$work/tenancy")" = "$infrared_app" ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/tenancy/$infrared_app" | jq -c -S .)" = "$tenancy_want" ] \
  && ok "tenancy: the five change only the infrared Application, which carries them under tenancy as the chart takes them" \
  || bad "tenancy: differs from the plain k3s render in '$(d3_diff "$work/k3s" "$work/tenancy")', or the infrared Application carries $(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/tenancy/$infrared_app")"
# From the operator's data, by its Go names, beside the fence and the stores:
# one tenancy block, and nothing but the infrared Application changes.
jq --arg p "$tenancy_pods" --arg q "$tenancy_quotas" \
  '. + {NetworkPolicies: true, TenantPods: $p, TenantQuotas: $q, AdmissionPolicies: true, DenyLogging: true, ArgoCDRestrictDefaultProject: true}' \
  "$work/substrate.json" >"$work/tenancy-data.json"
jq '. + {NetworkPolicies: true}' "$work/substrate.json" >"$work/tenancy-fence.json"
"$work/render" -out "$work/tenancy-fence" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/tenancy-fence.json" >/dev/null
"$work/render" -out "$work/tenancy-data" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/tenancy-data.json" >/dev/null
[ "$(d3_diff "$work/tenancy-fence" "$work/tenancy-data")" = "registry/clusters/demo-pl/components/infrared.yaml" ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/tenancy-data/registry/clusters/demo-pl/components/infrared.yaml" | jq -c -S .)" \
    = "$(jq -c -S '. + {networkPolicies: {enabled: true}}' <<<"$tenancy_want")" ] \
  && ok "tenancy-data: from the operator's data, beside the fence and the stores, one tenancy block in the infrared Application alone" \
  || bad "tenancy-data: differs from the fence alone in '$(d3_diff "$work/tenancy-fence" "$work/tenancy-data")', or the tenancy block is $(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/tenancy-data/registry/clusters/demo-pl/components/infrared.yaml")"
for bad_carry in '{"placement":{}}' '{"enabled":true,"resources":{}}' 'not json'; do
  if "$work/render" -out "$work/tenancy-bad" -cluster demo -flavor k3s -build-registry "" -tenant-pods "$bad_carry" >/dev/null 2>&1; then
    bad "tenancy: hack/render took TenantPods $bad_carry"
  else ok "tenancy: hack/render refuses TenantPods $bad_carry"; fi
done
if kubeconform -strict -ignore-missing-schemas -summary "$work/tenancy/$infrared_app" >/dev/null; then ok "tenancy: the infrared Application passes kubeconform"
else bad "tenancy: the infrared Application fails kubeconform"; fi

# --- The caps (workspace TODO 473) ------------------------------------------------
# BuildCaps and TenantStorage (the operator's INFRARED_BUILD_CAPS and
# INFRARED_TENANT_STORAGE, each one line of JSON as the chart's block takes
# it): the operator keeps both, so each changes only the infrared Application,
# which carries it under tenancy for Argo CD's adoption to keep. Beside the
# rest of the tenancy, the same.
caps_build='{"enabled":true,"deadlineMinutes":20,"minutesPerOrgPerDay":60}'
caps_storage='{"enabled":true,"capGi":400,"minDiskGi":10}'
caps_want="$(jq -c -S -n --argjson b "$caps_build" --argjson s "$caps_storage" '{buildCaps: $b, tenantStorage: $s}')"
"$work/render" -out "$work/caps" -cluster demo -flavor k3s -build-registry "" -build-caps "$caps_build" -tenant-storage "$caps_storage" >/dev/null
[ "$(d3_diff "$work/k3s" "$work/caps")" = "$infrared_app" ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/caps/$infrared_app" | jq -c -S .)" = "$caps_want" ] \
  && ok "caps: both change only the infrared Application, which carries them under tenancy as the chart takes them" \
  || bad "caps: differs from the plain k3s render in '$(d3_diff "$work/k3s" "$work/caps")', or the infrared Application carries $(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/caps/$infrared_app")"
jq --arg b "$caps_build" --arg s "$caps_storage" '. + {BuildCaps: $b, TenantStorage: $s}' "$work/tenancy-data.json" >"$work/caps-data.json"
"$work/render" -out "$work/caps-data" -cluster demo-pl -flavor k3s -build-registry "$zot_registry" -data "$work/caps-data.json" >/dev/null
[ "$(d3_diff "$work/tenancy-data" "$work/caps-data")" = "registry/clusters/demo-pl/components/infrared.yaml" ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/caps-data/registry/clusters/demo-pl/components/infrared.yaml" | jq -c -S .)" \
    = "$(jq -c -S --argjson c "$caps_want" '. + {networkPolicies: {enabled: true}} + $c' <<<"$tenancy_want")" ] \
  && ok "caps-data: from the operator's data, beside the rest of the tenancy, one tenancy block in the infrared Application alone" \
  || bad "caps-data: differs from the tenancy alone in '$(d3_diff "$work/tenancy-data" "$work/caps-data")', or the tenancy block is $(yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/caps-data/registry/clusters/demo-pl/components/infrared.yaml")"
for bad_carry in '{"deadlineMinutes":20}' '{"enabled":true,"minutes":60}' 'not json'; do
  if "$work/render" -out "$work/caps-bad" -cluster demo -flavor k3s -build-registry "" -build-caps "$bad_carry" >/dev/null 2>&1; then
    bad "caps: hack/render took BuildCaps $bad_carry"
  else ok "caps: hack/render refuses BuildCaps $bad_carry"; fi
done
if "$work/render" -out "$work/caps-bad" -cluster demo -flavor k3s -build-registry "" -tenant-storage '{"enabled":true,"capGB":400}' >/dev/null 2>&1; then
  bad "caps: hack/render took TenantStorage with capGB"
else ok "caps: hack/render refuses TenantStorage with capGB"; fi
if kubeconform -strict -ignore-missing-schemas -summary "$work/caps/$infrared_app" >/dev/null; then ok "caps: the infrared Application passes kubeconform"
else bad "caps: the infrared Application fails kubeconform"; fi

# --- Grafana's sign-in through Infrared (ADR 0053) ---------------------------------
# With OIDC, GrafanaURL and InfraredHost (variant oidc, from a -data file as the
# operator passes them), Grafana signs people in through Infrared: the browser
# goes to Infrared's own address, Grafana's own calls go to the API's Service,
# the role comes from infrared_platform_role, the login form is off (basic
# auth stays on for the admin the sidecars reload Grafana as), and the
# client's secret comes from the Secret
# infrared-oidc-grafana, never from grafana.ini. The comparisons above show
# that any of the three alone, or any two, change nothing, and all three only
# the metrics stack's Application.
oidc_vm="$work/oidc/registry/clusters/demo-oi/components/victoria-metrics-k8s-stack.yaml"
oidc_api=http://infrared-api.infrared.svc.cluster.local:8080/v1/oidc
oidc_role="infrared_platform_role == 'platform-admin' && 'GrafanaAdmin' || infrared_platform_role == 'org-admin' && 'Admin'"
oidc_role="$oidc_role || infrared_platform_role == 'member' && 'Editor' || infrared_platform_role == 'viewer' && 'Viewer'"
got="$(yq -o json -I0 '.spec.sources[1].helm.valuesObject.grafana["grafana.ini"]' "$oidc_vm" | jq -S -c .)"
want="$(jq -S -c -n --arg root "https://grafana.$gw_domain/" --arg auth "https://$gw_host/api/v1/oidc/authorize" \
  --arg api "$oidc_api" --arg role "$oidc_role" '{
    server: {root_url: $root},
    auth: {disable_login_form: true, login_maximum_lifetime_duration: "12h"},
    "auth.generic_oauth": {enabled: true, name: "Infrared", client_id: "grafana", scopes: "openid email profile offline_access",
      auth_url: $auth, token_url: ($api + "/token"), api_url: ($api + "/userinfo"), jwk_set_url: ($api + "/jwks"),
      validate_id_token: true, use_pkce: true, use_refresh_token: true, auto_login: true, allow_sign_up: true,
      login_attribute_path: "preferred_username", email_attribute_path: "email", name_attribute_path: "name",
      role_attribute_path: $role, role_attribute_strict: true, allow_assign_grafana_admin: true, skip_org_role_sync: false}}')"
[ "$got" = "$want" ] \
  && ok "oidc: Grafana's grafana.ini signs people in through Infrared, the role from the platform org's" \
  || bad "oidc: Grafana's grafana.ini is $got, want $want"
# Grafana's metrics credential (GF_METRICS_*) is every variant's; the checks
# on the metrics stack below hold it.
[ "$(yq -o json -I0 '.spec.sources[1].helm.valuesObject.grafana.envValueFrom | with_entries(select(.key | test("^GF_METRICS_") | not))' "$oidc_vm")" \
    = '{"GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET":{"secretKeyRef":{"name":"infrared-oidc-grafana","key":"client-secret"}}}' ] \
  && ok "oidc: the client's secret comes from infrared-oidc-grafana, key client-secret, and is not optional" \
  || bad "oidc: Grafana's envValueFrom is not GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET from infrared-oidc-grafana"
if grep -qiE 'client_secret|\{\{' <<<"$got"; then
  bad "oidc: grafana.ini holds a client secret, or a {{ the grafana chart's tpl would read"
else
  ok "oidc: grafana.ini holds no client secret and no {{"
fi
"$work/render" -out "$work/oidc-ns" -cluster demo -flavor k3s -build-registry "" -namespace ir-test \
  -oidc -grafana-url "$grafana_url" -infrared-host infrared.example.com >/dev/null
got="$(yq -r '.spec.sources[1].helm.valuesObject.grafana["grafana.ini"]["auth.generic_oauth"] | [.token_url, .api_url, .jwk_set_url] | join(" ")' \
  "$work/oidc-ns/$vmks_rel")"
ns_api=http://infrared-api.ir-test.svc.cluster.local:8080/v1/oidc
[ "$got" = "$ns_api/token $ns_api/userinfo $ns_api/jwks" ] \
  && ok "oidc: Grafana reaches the API's Service in Infrared's own namespace" \
  || bad "oidc: Grafana's token, userinfo and keys URLs are $got, want them in ir-test"
for bad_url in "$grafana_url/" grafana.example.com "$grafana_url/?orgId=1" "https://someone@grafana.example.com"; do
  if "$work/render" -out "$work/oidc-refused" -cluster demo -flavor k3s -build-registry "" -oidc -grafana-url "$bad_url" >/dev/null 2>&1; then
    bad "GrafanaURL $bad_url: rendered, want a refusal"
  else
    ok "GrafanaURL $bad_url: refused"
  fi
done

# --- Argo CD's sign-in through Infrared (ADR 0053, workspace TODO 364) ------------
# With OIDC, ArgoCDURL and InfraredHost (variant oidc-argocd, from a -data file
# as the operator passes them), the argocd Application patches Argo CD's
# vendored ConfigMaps with two strategic-merge patches that name them and no
# target: argocd-cm's url is Argo CD's address and its oidc.config signs people
# in at Infrared's issuer as the client argocd, whose secret is a reference to
# the Secret infrared-oidc-argocd, never its value; argocd-rbac-cm makes the
# group platform-admin role:admin and gives no one else a role. The
# comparisons above show that any of the three alone, or any two, change
# nothing, and all three only the argocd Application. Argo CD's repo server
# appends an Application's patches to the kustomization's own
# (util/kustomize/kustomize.go at v3.6.7), so argocd_build builds
# components/argocd the same way.
# argocd_build <variant> <cluster> <out>: the variant's components/argocd, its
# argocd Application's patches appended to the kustomization's patches, built.
argocd_build() {
  local dir
  dir="$(mktemp -d "$work/argocd-build.XXXXXX")"
  cp -R "$work/$1/components/argocd/." "$dir/"
  yq '.spec.source.kustomize.patches' "$work/$1/registry/clusters/$2/components/argocd.yaml" >"$dir.patches.yaml"
  yq -i ".patches += load(\"$dir.patches.yaml\")" "$dir/kustomization.yaml"
  kubectl kustomize "$dir" >"$3" 2>"$3.err"
}
cm_data() { yq -o json -I0 "select(.kind == \"ConfigMap\" and .metadata.name == \"$2\") | .data // {}" "$1" | jq -S -c .; }
argocd_cfg="name: Infrared
issuer: https://$gw_host/api/v1/oidc
clientID: argocd
clientSecret: \$infrared-oidc-argocd:client-secret
requestedScopes: [\"openid\", \"profile\", \"email\", \"offline_access\"]
enablePKCEAuthentication: true
refreshTokenThreshold: 5m
"
argocd_cm_want="$(jq -S -c -n --arg url "https://argocd.$gw_domain" --arg cfg "$argocd_cfg" '{url: $url, "oidc.config": $cfg}')"
argocd_rbac_want='{"policy.csv":"g, platform-admin, role:admin\n","policy.default":"","scopes":"[groups]"}'
oa_app="$work/oidc-argocd/registry/clusters/demo-oa/components/argocd.yaml"
[ "$(yq -o json -I0 '[.spec.source.kustomize.patches[] | (.target // "none")]' "$oa_app")" = '["none","none"]' ] \
  && ok "oidc-argocd: the argocd Application carries two patches, each naming its ConfigMap and no target" \
  || bad "oidc-argocd: the argocd Application's patches are $(yq -o json -I0 '.spec.source.kustomize.patches' "$oa_app")"
kubectl kustomize "$work/oidc-argocd/components/argocd" >"$work/oidc-argocd-base.yaml"
# Argo CD signs people in through Infrared or not at all, so the bundled Dex's six
# objects are not built (argocd-dex-server.yaml): the build is the vendored
# install.yaml without them, beside the Namespace. An Argo CD bump that adds or
# renames a Dex object fails here, rather than leaving one built.
argocd_dex_re='^[A-Za-z]+/argocd-dex-server(-network-policy)?$'
argocd_vendored="$(yq -N -r '.kind + "/" + .metadata.name' "$work/oidc-argocd/components/argocd/install.yaml" | sort)"
argocd_dex="$(grep -E "$argocd_dex_re" <<<"$argocd_vendored" | tr '\n' ' ' | sed 's/ $//')"
[ "$argocd_dex" = "Deployment/argocd-dex-server NetworkPolicy/argocd-dex-server-network-policy Role/argocd-dex-server RoleBinding/argocd-dex-server Service/argocd-dex-server ServiceAccount/argocd-dex-server" ] \
  && [ "$(yq -N -r '.kind + "/" + .metadata.name' "$work/oidc-argocd-base.yaml" | grep -v -x 'Namespace/argocd' | sort)" = "$(grep -v -E "$argocd_dex_re" <<<"$argocd_vendored")" ] \
  && ok "argocd: the build is the vendored Argo CD without Dex's six objects, beside its Namespace" \
  || bad "argocd: the build is not the vendored Argo CD less Dex's six objects (the vendored Dex objects: $argocd_dex)"
if argocd_build oidc-argocd demo-oa "$work/oidc-argocd-built.yaml"; then
  got="$(cm_data "$work/oidc-argocd-built.yaml" argocd-cm | jq -S -c '{url, "oidc.config"}')"
  [ "$got" = "$argocd_cm_want" ] \
    && ok "oidc-argocd: argocd-cm's url is Argo CD's address, and its oidc.config signs people in at Infrared's issuer as the client argocd" \
    || bad "oidc-argocd: argocd-cm's url and oidc.config are $got, want $argocd_cm_want"
  # The oidc.config parses to the keys and types of Argo CD's OIDCConfig
  # (util/settings/settings.go at v3.6.7).
  got="$(yq -r 'select(.kind == "ConfigMap" and .metadata.name == "argocd-cm") | .data["oidc.config"]' "$work/oidc-argocd-built.yaml" \
    | yq -o json -I0 . | jq -S -c .)"
  want="$(jq -S -c -n --arg issuer "https://$gw_host/api/v1/oidc" '{name: "Infrared", issuer: $issuer, clientID: "argocd",
    clientSecret: "$infrared-oidc-argocd:client-secret", requestedScopes: ["openid", "profile", "email", "offline_access"],
    enablePKCEAuthentication: true, refreshTokenThreshold: "5m"}')"
  [ "$got" = "$want" ] \
    && ok "oidc-argocd: oidc.config reads as Argo CD reads it: PKCE on, a refresh 5 minutes early, the secret a reference" \
    || bad "oidc-argocd: oidc.config reads as $got, want $want"
  got="$(cm_data "$work/oidc-argocd-built.yaml" argocd-rbac-cm)"
  [ "$got" = "$argocd_rbac_want" ] \
    && ok "oidc-argocd: argocd-rbac-cm makes the group platform-admin role:admin, reads groups, and gives no one else a role" \
    || bad "oidc-argocd: argocd-rbac-cm's data is $got, want $argocd_rbac_want"
  # Nothing else moves: argocd-cm keeps the vendored keys, no admin.enabled or
  # dex.config is set, and every other object is the vendored build's.
  [ "$(cm_data "$work/oidc-argocd-built.yaml" argocd-cm | jq -S -c 'del(.url, .["oidc.config"])')" = "$(cm_data "$work/oidc-argocd-base.yaml" argocd-cm)" ] \
    && [ "$(cm_data "$work/oidc-argocd-built.yaml" argocd-cm | jq -c 'has("admin.enabled") or has("dex.config")')" = false ] \
    && [ "$(cm_data "$work/oidc-argocd-base.yaml" argocd-rbac-cm)" = "{}" ] \
    && [ "$(yq -N -o json -I0 'select((.kind == "ConfigMap" and (.metadata.name == "argocd-cm" or .metadata.name == "argocd-rbac-cm")) | not)' "$work/oidc-argocd-built.yaml" | jq -S -c .)" \
      = "$(yq -N -o json -I0 'select((.kind == "ConfigMap" and (.metadata.name == "argocd-cm" or .metadata.name == "argocd-rbac-cm")) | not)' "$work/oidc-argocd-base.yaml" | jq -S -c .)" ] \
    && ok "oidc-argocd: the patches change argocd-cm and argocd-rbac-cm alone, the local admin stays and Dex is never configured" \
    || bad "oidc-argocd: the patches change more than argocd-cm's url and oidc.config and argocd-rbac-cm, or set admin.enabled or dex.config"
  if grep -qE 'clientSecret: [^$]' "$oa_app" || grep -q 'infrared-oidc-argocd:client-secret' "$work/oidc-argocd/components/argocd/kustomization.yaml"; then
    bad "oidc-argocd: a client secret other than the Secret's reference, or the reference in the vendored files"
  else
    ok "oidc-argocd: the client's secret is a reference to the Secret infrared-oidc-argocd, which this repo never holds"
  fi
  if kubeconform -strict -ignore-missing-schemas -summary -schema-location default "$work/oidc-argocd-built.yaml" >/dev/null; then
    ok "oidc-argocd: the patched Argo CD passes kubeconform"
  else
    bad "oidc-argocd: the patched Argo CD fails kubeconform"
  fi
else
  bad "oidc-argocd: Argo CD's patches do not apply: $(head -c 300 "$work/oidc-argocd-built.yaml.err")"
fi
# Each patch names its ConfigMap and no target, so an Argo CD that no longer
# ships argocd-rbac-cm fails the build, where a patch with a target would patch
# nothing.
cp -R "$work/oidc-argocd" "$work/oidc-argocd-gone"
yq -i 'select((.kind == "ConfigMap" and .metadata.name == "argocd-rbac-cm") | not)' "$work/oidc-argocd-gone/components/argocd/install.yaml"
if argocd_build oidc-argocd-gone demo-oa "$work/oidc-argocd-gone-built.yaml"; then
  bad "oidc-argocd: without argocd-rbac-cm in the vendored Argo CD the patches still build"
elif grep -q 'no resource matches strategic merge patch "ConfigMap.v1.\[noGrp\]/argocd-rbac-cm' "$work/oidc-argocd-gone-built.yaml.err"; then
  ok "oidc-argocd: without argocd-rbac-cm in the vendored Argo CD the build fails, naming it"
else
  bad "oidc-argocd: without argocd-rbac-cm the build fails for another reason: $(head -c 300 "$work/oidc-argocd-gone-built.yaml.err")"
fi
# Beside the network fence (the home's shape): one list, the fence's five
# patches first as the fence alone renders them, then the sign-in's two; both
# sets apply in one build.
yq -p json -o json '. + {"NetworkPolicies": true}' "$work/oidc-argocd.json" >"$work/oidc-argocd-fenced.json"
yq -p json -o json '. + {"NetworkPolicies": true}' "$work/gateway.json" >"$work/argocd-fence-alone.json"
"$work/render" -out "$work/oidc-argocd-fenced" -cluster demo-of -flavor k3s -build-registry "" -data "$work/oidc-argocd-fenced.json" >/dev/null
"$work/render" -out "$work/argocd-fence-alone" -cluster demo-of -flavor k3s -build-registry "" -data "$work/argocd-fence-alone.json" >/dev/null
of_app="$work/oidc-argocd-fenced/registry/clusters/demo-of/components/argocd.yaml"
fa_app="$work/argocd-fence-alone/registry/clusters/demo-of/components/argocd.yaml"
[ "$(yq -o json -I0 '.spec.source.kustomize.patches[0:5]' "$of_app")" = "$(yq -o json -I0 '.spec.source.kustomize.patches' "$fa_app")" ] \
  && [ "$(yq -o json -I0 '.spec.source.kustomize.patches[5:]' "$of_app")" = "$(yq -o json -I0 '.spec.source.kustomize.patches' "$oa_app")" ] \
  && [ "$(yq '.spec.source.kustomize.patches | length' "$fa_app")" = 5 ] \
  && ok "oidc-argocd-fenced: one patches list, the fence's five as the fence alone renders them, then the sign-in's two" \
  || bad "oidc-argocd-fenced: the argocd Application's patches are not the fence's five and the sign-in's two"
if argocd_build oidc-argocd-fenced demo-of "$work/oidc-argocd-fenced-built.yaml"; then
  [ "$(argocd_count "$argocd_open" "$work/oidc-argocd-fenced-built.yaml")" = 0 ] \
    && [ "$(cm_data "$work/oidc-argocd-fenced-built.yaml" argocd-cm | jq -S -c '{url, "oidc.config"}')" = "$argocd_cm_want" ] \
    && [ "$(cm_data "$work/oidc-argocd-fenced-built.yaml" argocd-rbac-cm)" = "$argocd_rbac_want" ] \
    && ok "oidc-argocd-fenced: both sets apply in one build: no Argo CD policy admits every namespace, and Argo CD signs people in through Infrared" \
    || bad "oidc-argocd-fenced: in one build, a policy still admits every namespace or the ConfigMaps are not the sign-in's"
else
  bad "oidc-argocd-fenced: the patches do not apply: $(head -c 300 "$work/oidc-argocd-fenced-built.yaml.err")"
fi
for bad_url in "$argocd_url/" argocd.example.com "$argocd_url/?sso=1" "$argocd_url/#x" "https://someone@argocd.example.com"; do
  if "$work/render" -out "$work/argocd-refused" -cluster demo -flavor k3s -build-registry "" -oidc -argocd-url "$bad_url" >/dev/null 2>&1; then
    bad "ArgoCDURL $bad_url: rendered, want a refusal"
  else
    ok "ArgoCDURL $bad_url: refused"
  fi
done

# --- The clusters orgs own on an application controller of their own ---------
# With ArgoCDOrgClusterMemory (the operator's INFRARED_ARGOCD_ORG_CLUSTER_MEMORY,
# a quantity), the argocd Application adds one patch, on the vendored
# StatefulSet argocd-application-controller alone: two replicas that know they
# are two, each with that memory limit. The infrared Application carries the
# setting, alone or beside the default project's; nothing else changes.
"$work/render" -out "$work/org-clusters" -cluster demo -flavor k3s -build-registry "" -argocd-org-cluster-memory 4Gi >/dev/null
"$work/render" -out "$work/org-clusters-both" -cluster demo -flavor k3s -build-registry "" -argocd-org-cluster-memory 4Gi \
  -argocd-restrict-default-project >/dev/null
org_tenancy() { yq -o json -I0 '.spec.sources[0].helm.valuesObject.tenancy' "$work/$1/$infrared_app" | jq -c -S .; }
[ "$(d3_diff "$work/k3s" "$work/org-clusters")" = "$argocd_rel $infrared_app" ] \
  && [ "$(org_tenancy org-clusters)" = '{"argoCD":{"orgClusterMemory":"4Gi"}}' ] \
  && [ "$(org_tenancy org-clusters-both)" = '{"argoCD":{"orgClusterMemory":"4Gi","restrictDefaultProject":true}}' ] \
  && ok "org-clusters: the argocd and the infrared Application alone change, and the infrared Application carries tenancy.argoCD.orgClusterMemory" \
  || bad "org-clusters: differs from the plain k3s render in '$(d3_diff "$work/k3s" "$work/org-clusters")', or the infrared Application carries $(org_tenancy org-clusters) and $(org_tenancy org-clusters-both)"
kubectl kustomize "$work/k3s/components/argocd" >"$work/org-clusters-base.yaml"
# org_controllers <build>: every object but the application controller's
# StatefulSet, then that StatefulSet as jq '.' writes it, one a line, sorted.
org_controllers() { yq -N -o json -I0 . "$1" | jq -S -c "$2" | sort; }
org_sts='select(.kind == "StatefulSet" and .metadata.name == "argocd-application-controller")'
org_want="$(org_controllers "$work/org-clusters-base.yaml" "$org_sts"' | .spec.replicas = 2
  | .spec.template.spec.containers[0].env |= map(if .name == "ARGOCD_CONTROLLER_REPLICAS" then .value = "2" else . end)
  | .spec.template.spec.containers[0].resources = {limits: {memory: "4Gi"}, requests: {memory: "512Mi"}}')"
if argocd_build org-clusters demo "$work/org-clusters-built.yaml"; then
  [ -n "$org_want" ] \
    && [ "$(org_controllers "$work/org-clusters-built.yaml" "$org_sts | .spec.template.spec.containers[0].env |= sort_by(.name)")" \
      = "$(jq -S -c '.spec.template.spec.containers[0].env |= sort_by(.name)' <<<"$org_want")" ] \
    && [ "$(org_controllers "$work/org-clusters-built.yaml" 'select((.kind == "StatefulSet" and .metadata.name == "argocd-application-controller") | not)')" \
      = "$(org_controllers "$work/org-clusters-base.yaml" 'select((.kind == "StatefulSet" and .metadata.name == "argocd-application-controller") | not)')" ] \
    && ok "org-clusters: Argo CD runs two application controllers that know they are two, with 4Gi each, and every other object is as it was" \
    || bad "org-clusters: the built Argo CD differs in more, or less, than the controller's replicas, its ARGOCD_CONTROLLER_REPLICAS and its memory"
else
  bad "org-clusters: the patch does not apply: $(head -c 300 "$work/org-clusters-built.yaml.err")"
fi
# Beside the fence and the sign-in: one list, the fence's five, this one, the
# sign-in's two, and all apply in one build.
yq -p json -o json '. + {"ArgoCDOrgClusterMemory": "4Gi"}' "$work/oidc-argocd-fenced.json" >"$work/org-clusters-all.json"
"$work/render" -out "$work/org-clusters-all" -cluster demo-of -flavor k3s -build-registry "" -data "$work/org-clusters-all.json" >/dev/null
oca_app="$work/org-clusters-all/registry/clusters/demo-of/components/argocd.yaml"
if [ "$(yq -o json -I0 '.spec.source.kustomize.patches | [.[0:5], .[6:8], length]' "$oca_app")" \
    = "$(yq -o json -I0 '.spec.source.kustomize.patches | [.[0:5], .[5:7], 8]' "$of_app")" ] \
  && argocd_build org-clusters-all demo-of "$work/org-clusters-all-built.yaml" \
  && [ "$(yq -N -o json -I0 . "$work/org-clusters-all-built.yaml" | jq -r "$org_sts | .spec.replicas")" = 2 ] \
  && [ "$(argocd_count "$argocd_open" "$work/org-clusters-all-built.yaml")" = 0 ] \
  && [ "$(cm_data "$work/org-clusters-all-built.yaml" argocd-rbac-cm)" = "$argocd_rbac_want" ]; then
  ok "org-clusters-all: beside the fence's five patches and the sign-in's two, all eight apply in one build"
else
  bad "org-clusters-all: the argocd Application's patches are not the fence's five, the controllers' and the sign-in's two, or do not apply: $(head -c 300 "$work/org-clusters-all-built.yaml.err" 2>/dev/null)"
fi

# --- Image pins only at the running operator's chart version (drift row 52) ---
# The infrared Application pins Infrared's images to the rendering operator's own
# release. While the gitops repo deploys that chart version the render is the one
# it always was; once the repo pins a newer chart (an upgrade), the pins are left
# out, so Argo CD runs the newer chart's images and its operator pins its own.
pins_images="{\"operator\":{\"tag\":\"v0.1.0\",\"digest\":\"sha256:$(printf 'a%.0s' $(seq 64))\"},\"agent\":{\"tag\":\"v0.1.0\",\"digest\":\"sha256:$(printf 'b%.0s' $(seq 64))\"},\"code-index\":{\"tag\":\"$ci_tag\",\"digest\":\"$ci_digest\"}}"
for v in pins-before pins-running pins-upgrade; do
  case $v in
    pins-before) extra="" ;;
    pins-running) extra="-running-chart-version 0.1.0" ;;
    pins-upgrade) extra="-running-chart-version 0.0.9" ;;
  esac
  # shellcheck disable=SC2086
  "$work/render" -out "$work/$v" -cluster demo -flavor k3s -build-registry "" -chart-version 0.1.0 \
    -image-registry ghcr.io/demo-org -images "$pins_images" $extra >/dev/null
done
if diff -rq "$work/pins-before" "$work/pins-running" >/dev/null; then
  ok "pins-running: at the running operator's chart version the render is byte-identical to one without RunningChartVersion"
else
  bad "pins-running: the render at the running chart version differs from the render without RunningChartVersion"
fi
changed="$({ diff -rq "$work/pins-before" "$work/pins-upgrade" || true; } | sed -E "s#^Files $work/pins-before/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$changed" = "$infrared_app" ] \
  && ok "pins-upgrade: a newer chart in the repo changes only the infrared Application" \
  || bad "pins-upgrade: differs in '$changed', want only $infrared_app"
got="$(yq -o json -I0 '.spec.sources[0].helm.valuesObject | [.operator, .agent, .codeIndex.enabled, .codeIndex.image, .image.registry]' "$work/pins-upgrade/$infrared_app")"
[ "$got" = '[null,null,true,null,"ghcr.io/demo-org"]' ] \
  && ok "pins-upgrade: no operator, agent or code index image pin, the code index still on and the registry kept" \
  || bad "pins-upgrade: the infrared Application's pins are $got, want [null,null,true,null,\"ghcr.io/demo-org\"]"
got="$(yq -o json -I0 '.spec.sources[0].helm.valuesObject | [.operator.image.tag, .agent.image.tag, .agent.image.digest, .codeIndex.image.tag]' "$work/pins-running/$infrared_app")"
[ "$got" = "[\"v0.1.0\",\"v0.1.0\",\"sha256:$(printf 'b%.0s' $(seq 64))\",\"$ci_tag\"]" ] \
  && ok "pins-running: the operator, agent and code index pins are there" \
  || bad "pins-running: the pins are $got"
# The agent's own image (the Infrared chart's agent.image, the runner's image
# split): a pin with neither a tag nor a digest renders nothing, and the render
# without one is the render before the key existed.
"$work/render" -out "$work/pins-agent-empty" -cluster demo -flavor k3s -build-registry "" -chart-version 0.1.0 \
  -image-registry ghcr.io/demo-org -images "${pins_images/\"tag\":\"v0.1.0\",\"digest\":\"sha256:$(printf 'b%.0s' $(seq 64))\"/\"tag\":\"\",\"digest\":\"\"}" >/dev/null
"$work/render" -out "$work/pins-agent-none" -cluster demo -flavor k3s -build-registry "" -chart-version 0.1.0 \
  -image-registry ghcr.io/demo-org -images "$(jq -c 'del(.agent)' <<<"$pins_images")" >/dev/null
[ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.agent' "$work/pins-agent-empty/$infrared_app")" = null ] \
  && diff -r "$work/pins-agent-empty" "$work/pins-agent-none" >/dev/null \
  && ok "pins-agent: an agent pin with neither a tag nor a digest renders as none does, no agent key" \
  || bad "pins-agent: an empty agent pin renders an agent key, or otherwise than none"

[ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.registry' "$work/registry-alone/$infrared_app")" = "{\"address\":\"$zot_registry\"}" ] \
  && ok "registry-alone: the infrared Application carries the registry's address without the stores" \
  || bad "registry-alone: the infrared Application does not carry the registry's address"
# The backups' settings ride in the chart's backup values: the mirror's
# retention as backup.retention, the archive as backup.postgres.archive; never
# copies, which the chart no longer has.
[ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.backup' "$work/copies-alone/$infrared_app")" \
    = "{\"recipients\":[\"$age_recipient\"],\"retention\":\"10d\"}" ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.backup' "$work/archive-alone/$infrared_app")" = '{"postgres":{"archive":true}}' ] \
  && [ "$(yq -r '.spec.sources[0].helm.valuesObject | has("copies")' "$work/copies-alone/$infrared_app")" = false ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.registry' "$work/retention-alone/$infrared_app")" = '{"retention":{"keepNewest":20,"gcDelay":"30m"}}' ] \
  && ok "copies-alone, archive-alone, retention-alone: the infrared Application carries the backups' settings under backup, and Zot's retention, without the stores" \
  || bad "copies-alone, archive-alone, retention-alone: the infrared Application does not carry them as set"
# A restore needs the stores and a backup bucket, a point, and that point's
# artifact and a mirror run after it; the archive's recovery is gone. The
# backup key day one reads is infrared-platform-tokens' access key alone.
# Each case: the refusal's words, then the flags.
for c in "needs the stores and a backup bucket|-restore {\"point\":\"$restore_point\"}" \
    "need a Restore.Point|-stores -backup {\"bucket\":\"$backup_bucket\"} -restore {\"artifact\":\"$restore_point.irbackup\"}" \
    "must be the point's object|-stores -backup {\"bucket\":\"$backup_bucket\"} -restore {\"point\":\"$restore_point\",\"artifact\":\"20261006T000500Z.irbackup\"}" \
    "at or after the point|-stores -backup {\"bucket\":\"$backup_bucket\"} -restore {\"point\":\"$restore_point\",\"mirrorRun\":\"20261006T001700Z\"}" \
    "unknown field|-stores -backup {\"bucket\":\"$backup_bucket\"} -restore {\"point\":\"$restore_point\",\"postgres\":{\"source\":\"postgres\"}}" \
    "the one Secret the store infrared-platform reads|-stores -backup {\"bucket\":\"$backup_bucket\",\"credentials\":{\"secret\":\"acme-backup-key\"}}" \
    "the one kind of credential day one reads|-stores -backup {\"bucket\":\"$backup_bucket\",\"credentials\":{\"kind\":\"role\"}}" \
    "Backup.Prefix must be|-stores -backup {\"bucket\":\"$backup_bucket\",\"prefix\":\"Acme/Mgmt\"}"; do
  words="${c%%|*}" args="${c#*|}"
  # shellcheck disable=SC2086 # the flags split on spaces; the JSON holds none
  if "$work/render" -out "$work/refused" -cluster demo -flavor k3s $args >/dev/null 2>"$work/refused.err"; then
    bad "hack/render rendered what it should refuse: $args"
  elif grep -qF -- "$words" "$work/refused.err"; then
    ok "hack/render refuses it (\"$words\"): $args"
  else
    bad "hack/render refuses $args, but not with \"$words\": $(head -n 1 "$work/refused.err")"
  fi
done

# --- The mirror's mark names the newest complete backup -----------------------------
# The copies variant's mirror script, run with a fake rclone and date over a
# fake bucket: before any bucket is copied, it names the newest backup whose
# artifact and manifest are both there and whose manifest's own "size" (not a
# part's) is the artifact's; a newer one without its manifest, or of another
# size, is passed over; with no backup, or no backups/ at all, the mark names
# none.
mirror_script="$(yq -N -r 'select(.kind == "CronJob" and .metadata.name == "seaweedfs-backup")
  | .spec.jobTemplate.spec.template.spec.containers[0].command[2]' "$work/copies-built/seaweedfs.yaml")"
fake="$work/fake-mirror"
mkdir -p "$fake/bin"
# rclone: lsf of backups/ prints the listing fixture (none: directory not
# found, as rclone says it), cat prints a manifest, rcat keeps the mark; every
# call is logged.
cat >"$fake/bin/rclone" <<'EOF'
#!/bin/sh
echo "$*" >>"$FAKE_LOG"
case "$1" in
  lsf)
    case "$*" in
      *"$BACKUPS/"*) [ -f "$FAKE_BUCKET/listing" ] || exit 3; cat "$FAKE_BUCKET/listing" ;;
    esac ;;
  cat) cat "$FAKE_BUCKET/${2##*/}" ;;
  rcat) cat >"$FAKE_BUCKET/mark" ;;
esac
EOF
# date: 2026-10-06T02:17:00Z, in each form the script asks for.
cat >"$fake/bin/date" <<'EOF'
#!/bin/sh
case "$*" in
  *-d*) echo 20260929021700 ;;
  *+%s*) echo 1791253020 ;;
  *T%H%M%SZ*) echo 20261006T021700Z ;;
  *) echo 2026-10-06T02:17:00Z ;;
esac
EOF
chmod +x "$fake/bin/rclone" "$fake/bin/date"
# mirror_mark <case>: runs the script over the fixture in $fake/<case>, prints the mark's backup.
mirror_mark() {
  (
    export FAKE_BUCKET="$fake/$1" FAKE_LOG="$fake/$1/log" PATH="$fake/bin:$PATH"
    export BUCKETS="ate-snapshots registry" DESTINATION="dst:$backup_bucket/$backup_prefix/seaweedfs" BACKUPS="dst:$backup_bucket/$backup_prefix/backups"
    sh -ec "$mirror_script" >"$fake/$1/out" 2>&1
  ) || { echo "  the mirror script failed on $1: $(tail -n 3 "$fake/$1/out")"; return 1; }
  jq -r '.backup' "$fake/$1/mark"
}
mkdir -p "$fake/newest" "$fake/older" "$fake/none" "$fake/absent"
# newest: 0205 has no manifest yet, 0105 is complete (its manifest pretty-printed).
printf '%s\n' '20261006T000500Z.irbackup 1000' '20261006T000500Z.json 300' '20261006T010500Z.irbackup 2000' \
  '20261006T010500Z.json 310' '20261006T020500Z.irbackup 3000' >"$fake/newest/listing"
jq -n '{format: 2, kind: "backup", stamp: "20261006T010500Z", object: "20261006T010500Z.irbackup",
  parts: {gitea: {size: 1999}, postgres: {size: 3000}}, size: 2000, sha256: "0"}' >"$fake/newest/20261006T010500Z.json"
# older: 0105's manifest says another size (a part says the artifact's), so 0005.
cp "$fake/newest/listing" "$fake/older/listing"
jq -c '.size = 1999 | .parts.gitea.size = 2000' "$fake/newest/20261006T010500Z.json" >"$fake/older/20261006T010500Z.json"
jq -c '.stamp = "20261006T000500Z" | .object = "20261006T000500Z.irbackup" | .size = 1000' "$fake/newest/20261006T010500Z.json" \
  >"$fake/older/20261006T000500Z.json"
# none: artifacts without manifests; absent: no backups/ at all.
printf '%s\n' '20261006T010500Z.irbackup 2000' >"$fake/none/listing"
got="$(for c in newest older none absent; do printf '%s=%s ' "$c" "$(mirror_mark "$c")"; done)"
first_sync="$(grep -n '^sync ' "$fake/newest/log" | head -n 1 | cut -d: -f1)"
listed="$(grep -n "^lsf .*$backup_prefix/backups/\$" "$fake/newest/log" | cut -d: -f1)"
[ "$got" = "newest=20261006T010500Z older=20261006T000500Z none= absent= " ] \
  && [ -n "$listed" ] && [ -n "$first_sync" ] && [ "$listed" -lt "$first_sync" ] \
  && [ "$(jq -c 'keys' "$fake/newest/mark")" = '["backup","buckets","finished","run"]' ] \
  && [ "$(jq -r '.run + " " + .buckets' "$fake/newest/mark")" = "20261006T021700Z ate-snapshots registry" ] \
  && ok "the mirror's mark names the newest complete backup before it copies ($got)" \
  || bad "the mirror's mark names the wrong backup: $got (listed at line $listed, first copy at $first_sync)"

# --- The backup key's defaults, spelled out, render what none renders ----------------
# The operator sends day one's credential explicitly: infrared-platform-tokens,
# backup-access-key-id, backup-secret-access-key, accessKey.
yq -p json -o json '.Backup.Credentials = {"Secret": "infrared-platform-tokens", "AccessKeyIDKey": "backup-access-key-id",
    "SecretKeyKey": "backup-secret-access-key", "Kind": "accessKey"}' "$work/substrate.json" >"$work/credentials.json"
"$work/render" -out "$work/cmp-no-credentials" -cluster demo-x -flavor k3s -build-registry "$zot_registry" -data "$work/substrate.json" >/dev/null
"$work/render" -out "$work/cmp-credentials" -cluster demo-x -flavor k3s -build-registry "$zot_registry" -data "$work/credentials.json" >/dev/null
changed="$({ diff -rq "$work/cmp-no-credentials" "$work/cmp-credentials" || true; } | tr '\n' ' ')"
[ -z "$changed" ] && ok "credentials: the operator's explicit defaults render exactly what none renders" \
  || bad "credentials: the explicit defaults change files: $changed"

# --- A restore changes only the restore's files ---------------------------------------
# The copies variant and the restore variant, rendered for one cluster: the
# restore adds its Application, component and waits, guards the mirror and adds
# the identity restore, and changes nothing else: Postgres starts as on any
# install. The infrared Application, which never carries it, stays the same.
"$work/render" -out "$work/cmp-copies" -cluster demo-x -flavor k3s -build-registry "$zot_registry" -data "$work/copies.json" >/dev/null
"$work/render" -out "$work/cmp-restore" -cluster demo-x -flavor k3s -build-registry "$zot_registry" -data "$work/restore.json" >/dev/null
changed="$({ diff -rq "$work/cmp-copies" "$work/cmp-restore" || true; } \
  | sed -E "s#^Files $work/cmp-copies/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
want="$(printf '%s\n' README.md components/seaweedfs/backup.yaml components/seaweedfs/identities.yaml \
    components/seaweedfs/kustomization.yaml components/seaweedfs/prepare.yaml components/seaweedfs/restore-wait.yaml \
    components/stores-restore/kustomization.yaml components/stores-restore/restore.yaml components/stores-restore/wait.yaml \
    components/substrate/kustomization.yaml components/substrate/restore-wait.yaml components/zot/kustomization.yaml \
    components/zot/restore-wait.yaml registry/clusters/demo-x/components/seaweedfs.yaml registry/clusters/demo-x/components/stores-restore.yaml \
  | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$changed" = "$want" ] && ok "restore: changes only the restore's $(wc -w <<<"$want" | tr -d ' ') files, never the infrared Application" \
  || bad "restore: changed '$changed', want '$want'"

# --- Agent Substrate needs the stores, the registry and the preflight's yes ---------
# The preflight's yes with the stores but no registry renders exactly what the
# stores alone render; with the registry and the stores but no yes, exactly what
# they render (the registry-plain variant above); on Traefik with no stores, the
# plain render (traefik-facts and substrate-registry-alone above). So a cluster
# without the stores whose preflight says yes one day changes no file.
"$work/render" -out "$work/substrate-no-registry" -cluster demo-sp -flavor k3s -build-registry "" -stores -substrate-capable >/dev/null
changed="$({ diff -rq "$work/stores-plain" "$work/substrate-no-registry" || true; } | tr '\n' ' ')"
[ -z "$changed" ] && ok "substrate-no-registry: the preflight's yes with the stores alone renders exactly what the stores do" \
  || bad "substrate-no-registry: the preflight's yes changes files without a registry: $changed"
"$work/render" -out "$work/substrate-not-capable" -cluster demo-ss -flavor k3s -build-registry "" -stores -registry "$zot_registry" >/dev/null
"$work/render" -out "$work/substrate-capable" -cluster demo-ss -flavor k3s -build-registry "" -stores -registry "$zot_registry" -substrate-capable >/dev/null
changed="$({ diff -rq "$work/substrate-not-capable" "$work/substrate-capable" || true; } \
  | sed -E "s#^Files $work/substrate-not-capable/(.*) and .* differ\$#\\1#" | sort)"
# Besides Substrate's own files, the stores' parts that are Substrate 1.0's:
# its Postgres consumer substrate_v1 and its S3 identity ate-snapshots-v1.
stores_v1="components/postgres/kustomization.yaml components/postgres/prepare.yaml components/postgres/substrate-v1.yaml"
stores_v1="$stores_v1 components/seaweedfs/identities.yaml components/seaweedfs/prepare.yaml registry/clusters/demo-ss/components/seaweedfs.yaml"
others="$(grep -vE '^(README\.md|components/stores-credentials/store\.yaml|components/substrate(-crds|-podcert|-actors)?/.*|registry/clusters/demo-ss/components/substrate(-crds|-podcert|-actors)?\.yaml)$' <<<"$changed" \
  | grep -vxF "$(tr ' ' '\n' <<<"$stores_v1")" || true)"
[ -z "$others" ] && grep -qx README.md <<<"$changed" && grep -qx components/stores-credentials/store.yaml <<<"$changed" \
  && [ "$(grep -c '^registry/clusters/demo-ss/components/substrate' <<<"$changed")" = 4 ] \
  && [ "$(grep -cxF "$(tr ' ' '\n' <<<"$stores_v1")" <<<"$changed")" = 6 ] \
  && ok "substrate-plain: the preflight's yes changes only the README, the store infrared-stores, Substrate 1.0's Postgres consumer and S3 identity, and Substrate's own files ($(wc -l <<<"$changed" | tr -d ' '))" \
  || bad "substrate-plain: the preflight's yes changes more than Substrate's files: $(tr '\n' ' ' <<<"$others")"

# --- Substrate's pins ---------------------------------------------------------------
# Every vendored file is from the release (tag and commit) and the images in
# scripts/substrate-images.json, every image upstream's at the tag by digest,
# and the check scripts use the hooks' tools.
ref="$(jq -r .substrate.ref "$substrate_pins")" tag="$(jq -r .substrate.tag "$substrate_pins")" sub_pins_reg="$(jq -r .registry "$substrate_pins")"
stale="$(grep -l 'GENERATED by scripts/vendor-substrate.sh' -r template/components/substrate* \
  | while read -r f; do grep -qF "Agent Substrate $tag (${ref:0:7}), manifests/ate-install, images $sub_pins_reg:$tag by digest." "$f" || echo "$f"; done)"
# A file taken from a later patch release for its fix (.fixes) says so.
stale="$stale$(jq -r '(.fixes // {}) | to_entries[] | .key + "\t  from " + .value.tag + " (" + .value.ref[0:7] + "), for its fix"' "$substrate_pins" \
  | while IFS=$'\t' read -r f from; do grep -rqE "^#   $f  [0-9a-f]{64}$(sed 's/[().]/\\&/g' <<<"$from")\$" template/components/substrate* || echo "$f"; done)"
vendored="$(grep -l 'GENERATED by scripts/vendor-substrate.sh' -r template/components/substrate* | wc -l | tr -d ' ')"
bad_refs="$(jq -r --arg reg "$sub_pins_reg" --arg tag "$tag" '.images | to_entries[] | .key as $k
  | select((.value.ref | startswith($reg + "/" + $k + ":" + $tag + "@sha256:") and test("@sha256:[0-9a-f]{64}$")) | not) | $k' "$substrate_pins")"
[ -z "$stale" ] && [ "$vendored" = 11 ] && [ -z "$bad_refs" ] && [ "$(jq -r '.images | length' "$substrate_pins")" = 11 ] \
  && [ "$(jq -c .platforms "$substrate_pins")" = '["linux/amd64","linux/arm64"]' ] \
  && ok "Substrate's $vendored vendored files are from $tag (${ref:0:7}), with upstream's 11 images at $tag by digest" \
  || bad "Substrate's vendored files or pins are not all from $tag (${ref:0:7}) ($vendored files; stale: $stale; pins not at $tag by digest: $bad_refs)"
for pin in SUBSTRATE_K8S_IMAGE:template/components/substrate/prepare.yaml.tmpl SUBSTRATE_GRPCURL_IMAGE:template/components/seaweedfs/paths.yaml.tmpl; do
  image="$(sed -n -E "s/^${pin%%:*}=//p" scripts/substrate-lib.sh)"
  grep -qF -- "image: $image" "${pin#*:}" \
    && ok "scripts/substrate-lib.sh's ${pin%%:*} is the hooks' ($image)" || bad "scripts/substrate-lib.sh's ${pin%%:*} ($image) is not the hooks' pin"
done

# --- Disabled leaves a component out, and changes nothing else ----------------------
# Each optional component, named in Disabled on a variant that renders it: its
# Application holds no objects, and only it, the repo's README.md and the
# infrared Application, which carries the list, change. What the metrics stack
# reads of cert-manager leaves with it, and nothing else of the stack does: the
# scrape of its controller and the alert on its certificates.
# appprojects, argocd and infrared cannot be disabled (hack/render refuses them).
# render_again <variant> <out> [flags]: renders a variant of the list above again.
render_again() {
  local name="$1" dir="$2" v variant cluster flavor registry extra
  shift 2
  for v in "${variants[@]}"; do
    read -r variant cluster flavor registry extra <<<"$v"
    [ "$variant" = "$name" ] || continue
    [ "$registry" = - ] && registry=""
    # shellcheck disable=SC2086
    "$work/render" -out "$dir" -cluster "$cluster" -flavor "$flavor" -build-registry "$registry" $extra "$@" >/dev/null
    echo "$cluster"
    return 0
  done
  return 1
}
for v in "k3s api-priority cert-manager external-secrets infisical kpack victoria-metrics-k8s-stack" \
    "eks aws-load-balancer-controller" \
    "k3s-builds builds" \
    "gateway platform-tokens envoy-gateway origin-ca-issuer external-dns edge" \
    "stores-plain cloudnative-pg postgres seaweedfs" \
    "stores-backup platform-tokens" \
    "registry-plain stores-credentials zot" \
    "substrate-plain substrate-crds substrate-podcert substrate substrate-actors" \
    "code-index-pull code-index" \
    "valkey-plain valkey"; do
  read -r base names <<<"$v"
  for name in $names; do
    out="$work/disabled-$base-$name"
    cluster="$(render_again "$base" "$out" -disabled "[\"$name\"]")" || { bad "disabled $name: no variant $base"; continue; }
    app="registry/clusters/$cluster/components/$name.yaml"
    infrared="registry/clusters/$cluster/components/infrared.yaml"
    changed="$({ diff -rq "$work/$base" "$out" || true; } | sed -E "s#^Files $work/$base/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
    want="$(printf '%s\n' README.md "$app" "$infrared" | sort | tr '\n' ' ' | sed 's/ $//')"
    rest="nothing else changes"; alone=true
    if [ "$name" = cert-manager ]; then
      stack="registry/clusters/$cluster/components/victoria-metrics-k8s-stack.yaml"
      want="$(words "$want $stack")"; rest="its scrape and its alert leave the metrics stack, $rest"
      [ "$(yq -o json 'del(.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "VMServiceScrape" and .metadata.name == "cert-manager"))
        | del(.spec.sources[1].helm.valuesObject.extraObjects[].spec.groups[].rules[] | select(.alert == "InfraredCertificateNotRenewed"))' "$work/$base/$stack")" \
        = "$(yq -o json . "$out/$stack")" ] || alone=false
    fi
    if holds_objects "$work/$base/$app" && ! holds_objects "$out/$app" && [ "$changed" = "$want" ] && [ "$alone" = true ] \
        && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.components.disabled' "$out/$infrared")" = "[\"$name\"]" ]; then
      ok "disabled $name: its Application is left out, the infrared Application carries it, $rest"
    else
      bad "disabled $name: changed '$changed'; want $want, an empty $app, components.disabled [\"$name\"] and, of the metrics stack, what reads it alone ($alone)"
    fi
  done
done

# cluster-dns renders where the nodes are Google Cloud's, and each variant there
# leaves infisical out as well: so with two renders of its own.
"$work/render" -out "$work/cluster-dns-on" -cluster demo-dns -flavor k3s -build-registry "" -cloud gcp >/dev/null
"$work/render" -out "$work/cluster-dns-off" -cluster demo-dns -flavor k3s -build-registry "" -cloud gcp -disabled '["cluster-dns"]' >/dev/null
dns_reg=registry/clusters/demo-dns/components
changed="$({ diff -rq "$work/cluster-dns-on" "$work/cluster-dns-off" || true; } | sed -E "s#^Files $work/cluster-dns-on/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
if holds_objects "$work/cluster-dns-on/$dns_reg/cluster-dns.yaml" && ! holds_objects "$work/cluster-dns-off/$dns_reg/cluster-dns.yaml" \
    && [ "$changed" = "$(words "README.md $dns_reg/cluster-dns.yaml $dns_reg/infrared.yaml")" ] \
    && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.components.disabled' "$work/cluster-dns-off/$dns_reg/infrared.yaml")" = '["cluster-dns"]' ]; then
  ok "disabled cluster-dns, on Google Cloud: its Application is left out, the infrared Application carries it, nothing else changes"
else
  bad "disabled cluster-dns, on Google Cloud: changed '$changed'"
fi

# On the platform domain's own token (ADR 0063), external-dns-domain is left
# out by its own name, and with external-dns, whose second one it is.
for v in "external-dns external-dns external-dns-domain" "external-dns-domain external-dns-domain"; do
  read -r name apps <<<"$v"
  out="$work/disabled-gateway-split-$name"
  cluster="$(render_again gateway-split "$out" -disabled "[\"$name\"]")" || { bad "disabled $name: no variant gateway-split"; continue; }
  want="README.md registry/clusters/$cluster/components/infrared.yaml" empty=true
  for a in $apps; do
    want="$want registry/clusters/$cluster/components/$a.yaml"
    { holds_objects "$work/gateway-split/registry/clusters/$cluster/components/$a.yaml" \
      && ! holds_objects "$out/registry/clusters/$cluster/components/$a.yaml"; } || empty=false
  done
  changed="$({ diff -rq "$work/gateway-split" "$out" || true; } | sed -E "s#^Files $work/gateway-split/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
  if [ "$empty" = true ] && [ "$changed" = "$(words "$want")" ]; then
    ok "disabled $name on the platform domain's own token: $apps left out, the infrared Application carries it, nothing else changes"
  else
    bad "disabled $name on the platform domain's own token: changed '$changed'; want '$(words "$want")', with $apps empty"
  fi
done

# --- The platform domain on a Cloudflare token of its own (ADR 0063) -------------
# The key, on a gateway edge with a platform domain, changes only the edge's
# certificate and Gateway, the comments of its routes, of external-dns and of
# the store, the README and the infrared Application, and renders
# external-dns-domain; every other file is as on the one token. Every gateway
# variant without the key keeps one token, one issuer and one certificate, and
# nothing of external-dns-domain (above). With the wildcard covering Infrared's
# name, the name keeps a certificate of its own on the other token; with no
# Infrared host, there is no certificate edge, and cloudflare-origin stays for
# the certificates Infrared asks for a zone's own addresses. hack/render refuses
# the key without a gateway edge and a platform domain, and a key no Secret takes.
"$work/render" -out "$work/split-one-token" -cluster demo-sp -flavor k3s -build-registry "" -data "$work/gateway-zones.json" >/dev/null
"$work/render" -out "$work/split-own-token" -cluster demo-sp -flavor k3s -build-registry "" -data "$work/gateway-split.json" >/dev/null
split_reg=registry/clusters/demo-sp/components
want="README.md components/edge/certificate.yaml components/edge/gateway.yaml components/edge/routes.yaml
  components/external-dns-domain/cloudflare-domain-api-token.yaml components/external-dns-domain/kustomization.yaml
  components/external-dns-domain/wait.yaml components/platform-tokens/store.yaml
  $split_reg/external-dns-domain.yaml $split_reg/external-dns.yaml $split_reg/infrared.yaml"
changed="$({ diff -rq "$work/split-one-token" "$work/split-own-token" || true; } \
  | sed -E "s#^Files $work/split-one-token/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$changed" = "$(words "$(tr '\n' ' ' <<<"$want")")" ] \
  && ok "the platform domain's own token changes only the edge, external-dns-domain, the comments that name them, the README and the infrared Application" \
  || bad "the platform domain's own token changes '$changed', want '$(words "$(tr '\n' ' ' <<<"$want")")'"
yq -p json -o json '. + {"PlatformDomain": "'"$gw_domain"'", "InfraredHost": "'"$gw_host"'"}' "$work/gateway-split.json" >"$work/split-covered.json"
"$work/render" -out "$work/split-covered" -cluster demo-sc -flavor k3s -build-registry "" -data "$work/split-covered.json" >/dev/null
f="$work/split-covered/components/edge/certificate.yaml" g="$work/split-covered/components/edge/gateway.yaml"
[ "$(sorted "$f" 'select(.kind == "Certificate") | .metadata.name + "=" + (.spec.dnsNames | join(",")) + "@" + .spec.issuerRef.name')" \
    = "$(words "edge-domain=*.$gw_domain@cloudflare-origin-domain edge=$gw_host@cloudflare-origin")" ] \
  && [ "$(sorted "$g" 'select(.kind == "Gateway") | .spec.listeners[] | select(.tls) | .name + ">" + .tls.certificateRefs[0].name')" \
    = "$(words "https>edge-domain-tls infrared-https>edge-tls")" ] \
  && ok "the platform domain's own token, the wildcard covering $gw_host: Infrared's name keeps the certificate edge on cloudflare-api-token" \
  || bad "the platform domain's own token, the wildcard covering $gw_host: the certificates or listeners are wrong"
yq -p json -o json 'del(.InfraredHost)' "$work/gateway-split.json" >"$work/split-nohost.json"
"$work/render" -out "$work/split-nohost" -cluster demo-sn -flavor k3s -build-registry "" -data "$work/split-nohost.json" >/dev/null
f="$work/split-nohost/components/edge/certificate.yaml" g="$work/split-nohost/components/edge/gateway.yaml"
[ "$(sorted "$f" 'select(.kind == "Certificate") | .metadata.name')" = edge-domain ] \
  && [ "$(sorted "$f" 'select(.kind == "OriginIssuer") | .metadata.name')" = "$(words "cloudflare-origin cloudflare-origin-domain")" ] \
  && [ "$(sorted "$g" 'select(.kind == "Gateway") | .spec.listeners[] | .name')" = "$(words "http https http-any")" ] \
  && kubectl kustomize "$work/split-nohost/components/edge" >/dev/null \
  && ok "the platform domain's own token, no Infrared host: no certificate edge, cloudflare-origin kept for a zone's own addresses" \
  || bad "the platform domain's own token, no Infrared host: the edge is wrong"
i=0
for refused in "-domain-token-key $split_key" \
    "-edge traefik -platform-domain $split_domain -domain-token-key $split_key" \
    "-edge gateway -infrared-host $split_host -domain-token-key $split_key" \
    "-edge gateway -platform-domain $split_domain -domain-token-key tokens/cloudflare" \
    "-edge gateway -platform-domain $split_domain -domain-token-key .."; do
  i=$((i + 1))
  # shellcheck disable=SC2086 # the flags split on purpose
  if "$work/render" -out "$work/split-refused-$i" -cluster demo -flavor k3s -build-registry "" $refused >/dev/null 2>&1; then
    bad "hack/render $refused: rendered, want a refusal"
  else
    ok "hack/render $refused: refused"
  fi
done

# --- The edge behind a Cloudflare Tunnel (ADR 0064) -------------------------------
# The tunnel changes only the edge's files, the files of what it leaves out
# (external-dns and the origin issuer, which hold no objects behind it), the
# Envoy Gateway Application's comment, the store, the README and the infrared
# Application, which carries it; every other file is as without it. Behind a
# tunnel the platform domain's own token changes only the infrared
# Application, which carries it, and the comments that say it is not read.
# With one of the two names alone, cloudflared routes that one and nothing
# else, and the edge builds; with custom hostnames and Infrared's name alone,
# anything else is cloudflared's 404 too (a custom hostname takes a route of
# its own from the tunnel's hostnames, ADR 0090). hack/render refuses a tunnel without a
# gateway edge, an id that is no lower-case UUID, a key no Secret takes, and a
# key of its own without a tunnel.
"$work/render" -out "$work/tunnel-none" -cluster demo-tx -flavor k3s -build-registry "" -data "$work/gateway.json" >/dev/null
"$work/render" -out "$work/tunnel-on" -cluster demo-tx -flavor k3s -build-registry "" -data "$work/tunnel.json" >/dev/null
tx_reg=registry/clusters/demo-tx/components
want="README.md components/edge/certificate.yaml components/edge/gateway.yaml components/edge/kustomization.yaml
  components/edge/routes.yaml components/edge/tunnel.yaml components/edge/wait.yaml
  components/external-dns/cloudflare-api-token.yaml components/external-dns/kustomization.yaml components/external-dns/wait.yaml
  components/platform-tokens/store.yaml $tx_reg/edge.yaml $tx_reg/envoy-gateway.yaml $tx_reg/external-dns.yaml
  $tx_reg/infrared.yaml $tx_reg/origin-ca-issuer.yaml"
changed="$({ diff -rq "$work/tunnel-none" "$work/tunnel-on" || true; } \
  | sed -E "s#^Files $work/tunnel-none/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$changed" = "$(words "$(tr '\n' ' ' <<<"$want")")" ] \
  && ok "the tunnel changes only the edge, what it leaves out, the store, the README and the infrared Application" \
  || bad "the tunnel changes '$changed', want '$(words "$(tr '\n' ' ' <<<"$want")")'"
yq -p json -o json 'del(.DomainTokenKey)' "$work/tunnel-split.json" >"$work/tunnel-split-nokey.json"
"$work/render" -out "$work/tunnel-split-key" -cluster demo-tk -flavor k3s -build-registry "" -data "$work/tunnel-split.json" >/dev/null
"$work/render" -out "$work/tunnel-split-nokey" -cluster demo-tk -flavor k3s -build-registry "" -data "$work/tunnel-split-nokey.json" >/dev/null
changed="$({ diff -rq "$work/tunnel-split-nokey" "$work/tunnel-split-key" || true; } \
  | sed -E "s#^Files $work/tunnel-split-nokey/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
objects_changed="$(for f in $changed; do [ "$f" = registry/clusters/demo-tk/components/infrared.yaml ] && continue
  [ "$(yq -o json -I0 '.' "$work/tunnel-split-key/$f")" = "$(yq -o json -I0 '.' "$work/tunnel-split-nokey/$f")" ] || echo "$f"; done || true)"
[ -n "$changed" ] && [ -z "$objects_changed" ] \
  && grep -qw registry/clusters/demo-tk/components/infrared.yaml <<<"$changed" \
  && ok "behind the tunnel the platform domain's own token changes only the infrared Application, which carries it, and comments ($(wc -w <<<"$changed" | tr -d ' ') files)" \
  || bad "behind the tunnel the platform domain's own token changes the objects of '$objects_changed' (of '$changed')"
for c in "zones:PlatformDomain=$split_domain InfraredHost=:false" "host:PlatformDomain= InfraredHost=$split_host:false" \
    "custom-host:PlatformDomain= InfraredHost=$split_host:true"; do
  IFS=: read -r name names c_custom <<<"$c"
  c_domain="${names#PlatformDomain=}" c_domain="${c_domain%% *}" c_host="${names##*InfraredHost=}"
  yq -p json -o json '. + {"PlatformDomain": "'"$c_domain"'", "InfraredHost": "'"$c_host"'", "CustomHostnames": '"$c_custom"', "ACMEEmail": "alerts@example.com"}' \
    "$work/tunnel.json" >"$work/tunnel-$name.json"
  "$work/render" -out "$work/tunnel-$name" -cluster "demo-t$name" -flavor k3s -build-registry "" -data "$work/tunnel-$name.json" >/dev/null
  if kubectl kustomize "$work/tunnel-$name/components/edge" >"$work/tunnel-$name-edge.yaml"; then
    check_cloudflared "$work/tunnel-$name-edge.yaml" "tunnel-$name" "$tn_id" "$tn_key" "$c_host" "$c_domain" ""
    want_names="${c_domain:+*.$c_domain}"
    [ -n "$c_host" ] && want_names="${want_names:+$want_names,}$c_host"
    [ "$(sel "$work/tunnel-$name-edge.yaml" 'select(.kind == "Certificate" and .metadata.name == "edge") | (.spec.dnsNames | join(",")) + "@" + .spec.issuerRef.name')" = "$want_names@edge-ca" ] \
      && [ -z "$(sel "$work/tunnel-$name-edge.yaml" 'select(.kind == "OriginIssuer") | .metadata.name')" ] \
      && ok "tunnel-$name: the certificate edge holds $want_names alone, from edge-ca" \
      || bad "tunnel-$name: the certificate edge is not $want_names from edge-ca"
  else
    bad "tunnel-$name: kustomize build components/edge"
  fi
done
i=0
for refused in "-tunnel-id $tn_id" \
    "-edge traefik -platform-domain $split_domain -tunnel-id $tn_id" \
    "-edge gateway -platform-domain $split_domain -tunnel-id 6FF42AE2-765D-4ADF-8112-31C55C1551EF" \
    "-edge gateway -platform-domain $split_domain -tunnel-id saas2" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-credentials-key tokens/tunnel" \
    "-edge gateway -platform-domain $split_domain -tunnel-credentials-key tunnel-saas2"; do
  i=$((i + 1))
  # shellcheck disable=SC2086 # the flags split on purpose
  if "$work/render" -out "$work/tunnel-refused-$i" -cluster demo -flavor k3s -build-registry "" $refused >/dev/null 2>&1; then
    bad "hack/render $refused: rendered, want a refusal"
  else
    ok "hack/render $refused: refused"
  fi
done

# --- A tunnel beside the nodes' own ports; Infrared's name off the edge (ADR 0090) --
# Beside the nodes' own ports, on the home's shape (custom hostnames off
# Linode): against the same Data without a tunnel, the mode changes only
# cloudflared (tunnel.yaml), the edge's kustomization, the comments of its
# certificate and Gateway, of the store and of the edge Application, the
# README and the infrared Application, and every object but cloudflared's
# and the infrared Application's renders as without the tunnel. publish
# changes only the Gateway's annotation, the comments of the routes and of
# cloudflared, the README and the infrared Application. The private sign-in,
# on a name outside the platform domain, changes only the edge's Gateway,
# routes and certificate, the edge Application's comment, the README and the
# infrared Application, never Grafana's sign-in, which still names the host.
# With the fence, beside, Envoy admits Cloudflare as without a tunnel and
# cloudflared on 10080 and 10443, and the origin issuer's and external-dns's
# namespaces keep their policies. hack/render refuses a mode other than
# beside, beside without a tunnel, publish without beside, the private
# sign-in without a gateway edge, an Infrared host or a platform domain, and
# the private sign-in with the edge's proof.
# changed_files <a> <b>: the files that differ between two renders, sorted on one line.
changed_files() { { diff -rq "$1" "$2" || true; } | sed -E "s#^Files $1/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//'; }
# objects_same <a> <b> <file> [yq expression]: the file's objects, comments
# aside and after the expression, are the same in both renders.
objects_same() { [ "$(yq -o json -I0 "${4:-.}" "$1/$3" 2>/dev/null)" = "$(yq -o json -I0 "${4:-.}" "$2/$3" 2>/dev/null)" ]; }
"$work/render" -out "$work/beside-none" -cluster demo-bz -flavor k3s -build-registry "" -data "$work/gateway-nocloud.json" >/dev/null
"$work/render" -out "$work/beside-on" -cluster demo-bz -flavor k3s -build-registry "" -data "$work/beside.json" >/dev/null
"$work/render" -out "$work/beside-pub" -cluster demo-bz -flavor k3s -build-registry "" -data "$work/beside-publish.json" >/dev/null
bz_reg=registry/clusters/demo-bz/components
want="$(words "README.md components/edge/certificate.yaml components/edge/gateway.yaml components/edge/kustomization.yaml components/edge/tunnel.yaml components/platform-tokens/store.yaml $bz_reg/edge.yaml $bz_reg/infrared.yaml")"
changed="$(changed_files "$work/beside-none" "$work/beside-on")"
same=true
for f in components/edge/certificate.yaml components/edge/gateway.yaml components/edge/routes.yaml components/platform-tokens/store.yaml \
    "$bz_reg/edge.yaml" "$bz_reg/external-dns.yaml" "$bz_reg/origin-ca-issuer.yaml" "$bz_reg/envoy-gateway.yaml"; do
  objects_same "$work/beside-none" "$work/beside-on" "$f" || { same=false; echo "beside: the objects of $f changed" >&2; }
done
[ "$changed" = "$want" ] && [ "$same" = true ] \
  && ok "beside: the mode changes only cloudflared, the edge's kustomization, comments, the README and the infrared Application; every other object is as without the tunnel" \
  || bad "beside: the mode changes '$changed', want '$want', or an object besides cloudflared's changed"
want="$(words "README.md components/edge/gateway.yaml components/edge/routes.yaml components/edge/tunnel.yaml $bz_reg/infrared.yaml")"
changed="$(changed_files "$work/beside-on" "$work/beside-pub")"
[ "$changed" = "$want" ] \
  && objects_same "$work/beside-on" "$work/beside-pub" components/edge/routes.yaml \
  && objects_same "$work/beside-on" "$work/beside-pub" components/edge/tunnel.yaml \
  && objects_same "$work/beside-on" "$work/beside-pub" components/edge/gateway.yaml 'with(select(.kind == "Gateway"); del(.metadata.annotations))' \
  && ok "beside-publish: publish changes only the Gateway's annotation, comments, the README and the infrared Application" \
  || bad "beside-publish: publish changes '$changed', want '$want', or more than the Gateway's annotation"
"$work/render" -out "$work/private-none" -cluster demo-pz -flavor k3s -build-registry "" -data "$work/private-off.json" >/dev/null
"$work/render" -out "$work/private-on" -cluster demo-pz -flavor k3s -build-registry "" -data "$work/private.json" >/dev/null
pz_reg=registry/clusters/demo-pz/components
want="$(words "README.md components/edge/certificate.yaml components/edge/gateway.yaml components/edge/routes.yaml $pz_reg/edge.yaml $pz_reg/infrared.yaml")"
changed="$(changed_files "$work/private-none" "$work/private-on")"
[ "$changed" = "$want" ] \
  && ok "private: the private sign-in changes only the edge's Gateway, routes and certificate, the edge Application's comment, the README and the infrared Application" \
  || bad "private: the private sign-in changes '$changed', want '$want'"
yq -p json -o json '. + {"OIDC": true, "GrafanaURL": "https://grafana.'"$gw_domain"'"}' "$work/private-off.json" >"$work/private-oidc-off.json"
yq -p json -o json '. + {"SignInPrivate": true}' "$work/private-oidc-off.json" >"$work/private-oidc-on.json"
"$work/render" -out "$work/private-oidc-off" -cluster demo-po -flavor k3s -build-registry "" -data "$work/private-oidc-off.json" >/dev/null
"$work/render" -out "$work/private-oidc-on" -cluster demo-po -flavor k3s -build-registry "" -data "$work/private-oidc-on.json" >/dev/null
vmks=registry/clusters/demo-po/components/victoria-metrics-k8s-stack.yaml
cmp -s "$work/private-oidc-off/$vmks" "$work/private-oidc-on/$vmks" \
  && grep -qF "auth_url: \"https://$priv_host/api/v1/oidc/authorize\"" "$work/private-oidc-on/$vmks" \
  && ok "private: Grafana still signs people in at https://$priv_host, its Application unchanged" \
  || bad "private: the private sign-in changed Grafana's Application, or its auth_url is not https://$priv_host's"
yq -p json -o json '. + {"NetworkPolicies": true}' "$work/beside.json" >"$work/fence-beside.json"
"$work/render" -out "$work/fence-beside" -cluster demo-fb -flavor k3s -build-registry "" -data "$work/fence-beside.json" >/dev/null
fence_built "$work/fence-beside"
[ "$(fence_policy "$work/fence-beside" envoy-gateway-system infrared-edge)" \
    = "$(yq -p json -o json -I0 '.ingress[2].ports = [{"port": 10080, "protocol": "TCP"}, {"port": 10443, "protocol": "TCP"}] | sort_keys(..)' <<<"$want_edge")" ] \
  && [ "$(fences "$work/fence-beside" | tr ' ' '\n' | grep -cxE 'origin-ca-issuer/infrared-fence|external-dns/infrared-fence')" = 2 ] \
  && ok "fence-beside: beside the nodes' ports Envoy admits Cloudflare as before and cloudflared on 10080 and 10443; the origin issuer and external-dns keep their policies" \
  || bad "fence-beside: Envoy's policy is $(fence_policy "$work/fence-beside" envoy-gateway-system infrared-edge), the policies $(fences "$work/fence-beside")"
i=0
for refused in "-edge gateway -platform-domain $split_domain -tunnel-mode beside" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-mode only" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-mode both" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-publish" \
    "-edge gateway -platform-domain $split_domain -tunnel-publish" \
    "-edge traefik -platform-domain $split_domain -infrared-host $split_host -sign-in-private" \
    "-edge gateway -platform-domain $split_domain -sign-in-private" \
    "-edge gateway -infrared-host $split_host -sign-in-private" \
    "-edge gateway -platform-domain $split_domain -infrared-host $split_host -sign-in-private -edge-proof-secret $proof_secret"; do
  i=$((i + 1))
  # shellcheck disable=SC2086 # the flags split on purpose
  if "$work/render" -out "$work/beside-refused-$i" -cluster demo -flavor k3s -build-registry "" $refused >/dev/null 2>&1; then
    bad "hack/render $refused: rendered, want a refusal"
  else
    ok "hack/render $refused: refused"
  fi
done
# --- The private edge (ADR 0100) ------------------------------------------------------
# The edge inside the cluster alone, with no tunnel and no public name: the
# tunnel's edge without cloudflared. On the gateway's Data it changes exactly
# the files the tunnel changes but the edge's kustomization and tunnel.yaml,
# which render as without it; against the tunnel's render, the edge's built
# objects are the tunnel's but cloudflared's four, and the store's objects
# are the tunnel's. On the platform domain's own token it changes only the
# infrared Application, which carries the key, and comments: the key is not
# read. PrivateEdge false, spelled out, renders every file as none does.
# hack/render refuses it without a gateway edge, with a tunnel, and with
# custom hostnames; were either there all the same, the render tool's tests
# prove every file renders as the private edge alone.
"$work/render" -out "$work/edge-private-none" -cluster demo-ez -flavor k3s -build-registry "" -data "$work/gateway.json" >/dev/null
"$work/render" -out "$work/edge-private-on" -cluster demo-ez -flavor k3s -build-registry "" -data "$work/edge-private.json" >/dev/null
"$work/render" -out "$work/edge-private-tunnel" -cluster demo-ez -flavor k3s -build-registry "" -data "$work/tunnel.json" >/dev/null
ez_reg=registry/clusters/demo-ez/components
want="$(words "README.md components/edge/certificate.yaml components/edge/gateway.yaml components/edge/routes.yaml components/edge/wait.yaml
  components/external-dns/cloudflare-api-token.yaml components/external-dns/kustomization.yaml components/external-dns/wait.yaml
  components/platform-tokens/store.yaml $ez_reg/edge.yaml $ez_reg/envoy-gateway.yaml $ez_reg/external-dns.yaml
  $ez_reg/infrared.yaml $ez_reg/origin-ca-issuer.yaml")"
changed="$(changed_files "$work/edge-private-none" "$work/edge-private-on")"
tunnel_changed="$(changed_files "$work/edge-private-none" "$work/edge-private-tunnel")"
[ "$changed" = "$want" ] \
  && [ "$(words "$changed components/edge/kustomization.yaml components/edge/tunnel.yaml")" = "$tunnel_changed" ] \
  && ok "edge-private: the private edge changes exactly the files the tunnel changes but the edge's kustomization and tunnel.yaml ($(wc -w <<<"$changed" | tr -d ' ') files)" \
  || bad "edge-private: the private edge changes '$changed', want '$want' (the tunnel changes '$tunnel_changed')"
if kubectl kustomize "$work/edge-private-on/components/edge" >"$work/edge-private-on-edge.yaml" \
  && kubectl kustomize "$work/edge-private-tunnel/components/edge" >"$work/edge-private-tunnel-edge.yaml"; then
  cloudflared_objects="$(sorted "$work/edge-private-tunnel-edge.yaml" 'select(.metadata.name == "cloudflared" or .metadata.name == "cloudflared-credentials") | .kind + "/" + .metadata.name')"
  [ "$(yq -o json -I0 'select(.metadata.name != "cloudflared" and .metadata.name != "cloudflared-credentials")' "$work/edge-private-tunnel-edge.yaml" | sort)" \
      = "$(yq -o json -I0 '.' "$work/edge-private-on-edge.yaml" | sort)" ] \
    && [ "$cloudflared_objects" = "$(words "ConfigMap/cloudflared Deployment/cloudflared ExternalSecret/cloudflared-credentials PodDisruptionBudget/cloudflared")" ] \
    && objects_same "$work/edge-private-tunnel" "$work/edge-private-on" components/platform-tokens/store.yaml \
    && ok "edge-private: the edge's $(sel "$work/edge-private-on-edge.yaml" '.kind' | grep -c .) built objects are the tunnel's but cloudflared's four ($cloudflared_objects), and the store's are the tunnel's" \
    || bad "edge-private: the edge's built objects are not the tunnel's but cloudflared's, or the store's objects are not the tunnel's"
else
  bad "edge-private: kustomize build components/edge"
fi
yq -p json -o json 'del(.DomainTokenKey)' "$work/edge-private-split.json" >"$work/edge-private-split-nokey.json"
"$work/render" -out "$work/edge-private-split-key" -cluster demo-ek -flavor k3s -build-registry "" -data "$work/edge-private-split.json" >/dev/null
"$work/render" -out "$work/edge-private-split-nokey" -cluster demo-ek -flavor k3s -build-registry "" -data "$work/edge-private-split-nokey.json" >/dev/null
changed="$(changed_files "$work/edge-private-split-nokey" "$work/edge-private-split-key")"
objects_changed="$(for f in $changed; do [ "$f" = registry/clusters/demo-ek/components/infrared.yaml ] && continue
  objects_same "$work/edge-private-split-key" "$work/edge-private-split-nokey" "$f" || echo "$f"; done || true)"
[ -n "$changed" ] && [ -z "$objects_changed" ] \
  && grep -qw registry/clusters/demo-ek/components/infrared.yaml <<<"$changed" \
  && ok "edge-private: the platform domain's own token changes only the infrared Application, which carries it, and comments ($(wc -w <<<"$changed" | tr -d ' ') files)" \
  || bad "edge-private: the platform domain's own token changes the objects of '$objects_changed' (of '$changed')"
for base in gateway tunnel beside-publish private gateway-split; do
  yq -p json -o json '. + {"PrivateEdge": false}' "$work/$base.json" >"$work/edge-private-false-$base.json"
  "$work/render" -out "$work/edge-private-absent-$base" -cluster demo-ef -flavor k3s -build-registry "" -data "$work/$base.json" >/dev/null
  "$work/render" -out "$work/edge-private-false-$base" -cluster demo-ef -flavor k3s -build-registry "" -data "$work/edge-private-false-$base.json" >/dev/null
  diff -r "$work/edge-private-absent-$base" "$work/edge-private-false-$base" >/dev/null \
    && ok "$base: PrivateEdge false renders every file as none does" \
    || bad "$base: PrivateEdge false renders otherwise than none"
done
yq -p json -o json '. + {"PrivateEdge": true}' "$work/gateway-nocloud.json" >"$work/edge-private-custom.json"
i=0
for refused in "-private-edge" \
    "-edge traefik -platform-domain $split_domain -infrared-host $split_host -private-edge" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -private-edge" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-mode beside -private-edge" \
    "-data $work/edge-private-custom.json"; do
  i=$((i + 1))
  # shellcheck disable=SC2086 # the flags split on purpose
  if "$work/render" -out "$work/edge-private-refused-$i" -cluster demo -flavor k3s -build-registry "" $refused >/dev/null 2>&1; then
    bad "hack/render $refused: rendered, want a refusal"
  else
    ok "hack/render $refused: refused"
  fi
done
# --- The tunnel's hostnames (ADR 0090, workspace TODO 745) ------------------------
# cloudflared keeps one pool of connections to Envoy for each route and reuses
# them for any request the route takes, while Envoy picks a listener by a
# connection's TLS name: so every name with a listener of its own has a route
# of its own, with its name fixed, and a name listed nowhere gets cloudflared's
# 404 (each variant's routes: check_cloudflared). Hostnames change only
# cloudflared and the infrared Application, which carries them, beside the
# nodes' ports and behind the tunnel alone, and an empty list renders every
# file as none does. Without hostnames, custom hostnames or a tunnel beside,
# cloudflared renders byte for byte as template v0.1.27 did (its digest
# below; scripts/compare-render.sh v0.1.27 shows every file of those installs
# unchanged). hack/render refuses hostnames without a tunnel, a name that is
# no lower-case DNS name, a wildcard, a name twice, Infrared's own name, and
# more than 100.
for c in beside:demo-hb tunnel-custom:demo-hc; do
  base="${c%%:*}" hc="${c#*:}"
  "$work/render" -out "$work/hosts-off-$base" -cluster "$hc" -flavor k3s -build-registry "" -data "$work/$base.json" >/dev/null
  yq -p json -o json '. + {"TunnelHostnames": '"$tn_hosts"'}' "$work/$base.json" >"$work/hosts-on-$base.json"
  "$work/render" -out "$work/hosts-on-$base" -cluster "$hc" -flavor k3s -build-registry "" -data "$work/hosts-on-$base.json" >/dev/null
  changed="$({ diff -rq "$work/hosts-off-$base" "$work/hosts-on-$base" || true; } \
    | sed -E "s#^Files $work/hosts-off-$base/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
  want="$(words "components/edge/tunnel.yaml registry/clusters/$hc/components/infrared.yaml")"
  [ "$changed" = "$want" ] \
    && ok "$base: the tunnel's hostnames change only cloudflared and the infrared Application" \
    || bad "$base: the tunnel's hostnames change '$changed', want '$want'"
  yq -p json -o json '. + {"TunnelHostnames": []}' "$work/$base.json" >"$work/hosts-empty-$base.json"
  "$work/render" -out "$work/hosts-empty-$base" -cluster "$hc" -flavor k3s -build-registry "" -data "$work/hosts-empty-$base.json" >/dev/null
  diff -r "$work/hosts-off-$base" "$work/hosts-empty-$base" >/dev/null \
    && ok "$base: an empty list of hostnames renders every file as none does" \
    || bad "$base: an empty list of hostnames renders otherwise than none"
done
# digest <file>: its sha256, in hex.
digest() { if command -v sha256sum >/dev/null; then sha256sum <"$1"; else shasum -a 256 <"$1"; fi | cut -d' ' -f1; }
# Template v0.1.27's components/edge/tunnel.yaml for these variants, from the
# same data: the tunnel alone with no custom hostnames (the hosted plane's
# shape among them, with the edge's proof and with Infrared's name private),
# and a gateway edge with no tunnel, custom hostnames on or off. Since
# cloudflared 2026.12.2 the tunnel's four differ from v0.1.27's in the image's
# pin and the comment above it alone, the two lines the bump changed.
for c in tunnel:77dec3be1d706a2c8c399cc3b30642eb702297fb8d8a691efd3c798279dffef7 \
    tunnel-split:aafd51ce23a9fe96f89741863a18320952acc8e59a6d740c60e1ef32399e4b8b \
    tunnel-proof:aafd51ce23a9fe96f89741863a18320952acc8e59a6d740c60e1ef32399e4b8b \
    tunnel-private:8055482bb7f59faf444b1ebeb9343848a8c9a4d5cc065249b777befa8ac43193 \
    gateway:527ba2975894f5a7a4980ef25d8811c46696fb5c703a5bc549cefd946598060c \
    gateway-nocloud:527ba2975894f5a7a4980ef25d8811c46696fb5c703a5bc549cefd946598060c \
    k3s:527ba2975894f5a7a4980ef25d8811c46696fb5c703a5bc549cefd946598060c; do
  v="${c%%:*}" was="${c#*:}"
  got="$(digest "$work/$v/components/edge/tunnel.yaml")"
  [ "$got" = "$was" ] \
    && ok "$v: without hostnames, custom hostnames or a tunnel beside, cloudflared renders byte for byte as v0.1.27 did, its pin aside" \
    || bad "$v: components/edge/tunnel.yaml is no longer v0.1.27's (sha256 $got, was $was): scripts/compare-render.sh v0.1.27 with this variant's data shows how"
done
i=0
# shellcheck disable=SC2089 # the JSON's quotes are the flag's, literal on purpose
for refused in "-edge gateway -platform-domain $split_domain -tunnel-hostnames [\"support.example.org\"]" \
    "-edge traefik -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames [\"support.example.org\"]" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames [\"Support.example.org\"]" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames [\"*.example.org\"]" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames [\"localhost\"]" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames [\"support.example.org.\"]" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames [\"a.example.org\",\"a.example.org\"]" \
    "-edge gateway -platform-domain $split_domain -infrared-host $split_host -tunnel-id $tn_id -tunnel-hostnames [\"$split_host\"]" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames [$(printf '"h%d.example.org",' $(seq 1 100))\"h101.example.org\"]" \
    "-edge gateway -platform-domain $split_domain -tunnel-id $tn_id -tunnel-hostnames support.example.org"; do
  i=$((i + 1))
  # shellcheck disable=SC2086,SC2090 # the flags split on purpose, the JSON's quotes literal
  if "$work/render" -out "$work/hosts-refused-$i" -cluster demo -flavor k3s -build-registry "" $refused >/dev/null 2>&1; then
    bad "hack/render $(cut -c1-160 <<<"$refused"): rendered, want a refusal"
  else
    ok "hack/render $(cut -c1-160 <<<"$refused"): refused"
  fi
done

# cloudflared's own check of every config rendered above, where it is
# installed (CI installs the image's version): each validates, and each kind
# of name matches its rule, the first that matches winning. Beside the nodes'
# ports: a challenge for any name the plain-HTTP rule, Infrared's name its
# own, each of the tunnel's hostnames its own, a zone the wildcard, and any
# other name, a custom hostname not listed among them, cloudflared's 404;
# behind the tunnel alone the same without the challenge's rule.
if command -v cloudflared >/dev/null; then
  validated=0
  for v in tunnel tunnel-split tunnel-custom tunnel-proof tunnel-private beside beside-publish beside-split beside-private \
      beside-hosts beside-hosts-private tunnel-hosts tunnel-zones tunnel-host tunnel-custom-host; do
    built="$work/$v-built/edge.yaml"
    [ -f "$built" ] || built="$work/$v-edge.yaml"
    cfg="$work/$v-cloudflared.yaml"
    sel "$built" 'select(.kind == "ConfigMap" and .metadata.name == "cloudflared") | .data["config.yaml"]' >"$cfg"
    if [ -s "$cfg" ] && cf_out="$(cloudflared tunnel --config "$cfg" ingress validate 2>&1)"; then
      validated=$((validated + 1))
    else
      bad "$v: cloudflared tunnel ingress validate refuses its config: ${cf_out:-none rendered}"
    fi
  done
  ok "cloudflared $(cloudflared --version 2>&1 | awk '{print $3}') validates the routes of $validated rendered configs"
  # rule <variant> <url>: the rule cloudflared matches for the URL in the
  # variant's rendered config, as <number> <hostname or path> <service>, or
  # <number> <service> for the last rule, which names neither.
  rule() {
    cloudflared tunnel --config "$work/$1-cloudflared.yaml" ingress rule "$2" 2>/dev/null \
      | sed -n -E 's/^Matched rule #([0-9]+).*/\1/p; s/^[[:space:]]+(hostname|path|service): (.*)$/\2/p' | paste -s -d ' ' - \
      | sed -E 's#https://edge\.envoy-gateway-system\.svc\.cluster\.local:443#envoy#; s#http://edge\.envoy-gateway-system\.svc\.cluster\.local:80#envoy-http#'
  }
  acme='^/\.well-known/acme-challenge/'
  # rules <variant> <url>...: rule for each URL, joined with "; ".
  rules() { local v="$1" u; shift; for u in "$@"; do rule "$v" "$u"; done | paste -s -d ';' - | sed 's/;/; /g'; }
  matched="$(rules beside https://hive.football/.well-known/acme-challenge/token "https://$gw_host/api/v1/orgs" "https://snw.$gw_domain/" \
    https://support.example.org/ "https://$gw_host/.well-known/acme-challenge/token")"
  want="0 $acme envoy-http; 1 $gw_host envoy; 2 *.$gw_domain envoy; 3 http_status:404; 0 $acme envoy-http"
  [ "$matched" = "$want" ] \
    && ok "beside: cloudflared sends a challenge for any name to Envoy's plain HTTP, Infrared's name and a zone to Envoy's HTTPS, and any other name to its 404 ($matched)" \
    || bad "beside: cloudflared matches '$matched', want '$want'"
  matched="$(rules beside-hosts https://www.hive.football/.well-known/acme-challenge/token "https://$gw_host/" https://hive.football/ \
    https://hooks.example.org/api/v1/webhooks/github https://support.example.org/widget "https://snw.$gw_domain/" https://www.hive.football/ \
    https://unknown.example.org/)"
  want="0 $acme envoy-http; 1 $gw_host envoy; 2 hive.football envoy; 3 hooks.example.org envoy; 4 support.example.org envoy"
  want="$want; 5 *.$gw_domain envoy; 6 http_status:404; 6 http_status:404"
  [ "$matched" = "$want" ] \
    && ok "beside-hosts: each of the tunnel's hostnames matches a route of its own, and a name listed nowhere, a custom hostname among them, the 404 ($matched)" \
    || bad "beside-hosts: cloudflared matches '$matched', want '$want'"
  matched="$(rules beside-hosts-private "https://$priv_host/" https://hooks.example.org/)"
  want="5 http_status:404; 2 hooks.example.org envoy"
  [ "$matched" = "$want" ] \
    && ok "beside-hosts-private: Infrared's private name reaches no route but the 404, the tunnel's hostnames theirs ($matched)" \
    || bad "beside-hosts-private: cloudflared matches '$matched', want '$want'"
  matched="$(rules tunnel-hosts "https://$gw_host/" https://shop.example.net/ "https://snw.$gw_domain/" https://other.example.net/)"
  want="0 $gw_host envoy; 1 shop.example.net envoy; 2 *.$gw_domain envoy; 3 http_status:404"
  [ "$matched" = "$want" ] \
    && ok "tunnel-hosts: behind the tunnel alone, a listed custom hostname matches its own route and any other name the 404 ($matched)" \
    || bad "tunnel-hosts: cloudflared matches '$matched', want '$want'"
  # The routes cloudflared matched each name to, and their originServerName,
  # are the ones its config lists (check_cloudflared): a route of one name
  # reaches Envoy by that name alone.
  [ "$(yq -o json -I0 '[.ingress[] | select(.hostname and (.hostname | test("^[*]") | not)) | select(.originRequest.originServerName != .hostname)] | length' \
      "$work/beside-hosts-cloudflared.yaml")" = 0 ] \
    && ok "beside-hosts: every route of one name reaches Envoy by that name (originServerName)" \
    || bad "beside-hosts: a route of one name reaches Envoy by another"
else
  echo "note: cloudflared is not installed, so its own check of the rendered routes (cloudflared tunnel ingress validate) did not run"
fi

# --- The edge's proof (workspace TODO 473, F4; ADR 0066 D2) ------------------------
# EdgeProofSecret changes only the edge's routes (the filter and the first
# rule), its gateway (the ClientTrafficPolicy's second header), its wait (the
# filter's CRD) and the repo's README, on the nodes' ports and behind the tunnel
# alike: the infrared Application does not carry it, and nothing else renders
# from it. Without it every gateway variant above renders as before (each
# checks it has none of them, and scripts/compare-render.sh origin/main
# checks a tree byte for byte). hack/render refuses it without a gateway edge,
# without an Infrared host, and with a name no Secret takes.
for c in gateway:demo-pg tunnel-split:demo-pq; do
  base="${c%%:*}" pc="${c#*:}"
  "$work/render" -out "$work/proof-off-$base" -cluster "$pc" -flavor k3s -build-registry "" -data "$work/$base.json" >/dev/null
  yq -p json -o json '. + {"EdgeProofSecret": "'"$proof_secret"'"}' "$work/$base.json" >"$work/proof-on-$base.json"
  "$work/render" -out "$work/proof-on-$base" -cluster "$pc" -flavor k3s -build-registry "" -data "$work/proof-on-$base.json" >/dev/null
  changed="$({ diff -rq "$work/proof-off-$base" "$work/proof-on-$base" || true; } \
    | sed -E "s#^Files $work/proof-off-$base/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
  want="$(words "README.md components/edge/gateway.yaml components/edge/routes.yaml components/edge/wait.yaml")"
  [ "$changed" = "$want" ] \
    && ok "$base: the edge's proof changes only the edge's routes, gateway and wait and the README" \
    || bad "$base: the edge's proof changes '$changed', want '$want'"
done
i=0
for refused in "-edge-proof-secret $proof_secret" \
    "-edge traefik -infrared-host $split_host -edge-proof-secret $proof_secret" \
    "-edge gateway -platform-domain $split_domain -edge-proof-secret $proof_secret" \
    "-edge gateway -infrared-host $split_host -edge-proof-secret Infrared-Edge-Proof" \
    "-edge gateway -infrared-host $split_host -edge-proof-secret infrared/edge-proof"; do
  i=$((i + 1))
  # shellcheck disable=SC2086 # the flags split on purpose
  if "$work/render" -out "$work/proof-refused-$i" -cluster demo -flavor k3s -build-registry "" $refused >/dev/null 2>&1; then
    bad "hack/render $refused: rendered, want a refusal"
  else
    ok "hack/render $refused: refused"
  fi
done

# --- How often one visitor may ask -------------------------------------------------
# VisitorLimit changes only the edge's gateway and the repo's README, and the
# zone edge's gateway too where a workload cluster has one: nothing else
# renders from it, the infrared Application included. Without it every gateway
# variant above holds the request timeout alone. hack/render refuses it without
# a gateway edge, on the private edge, and with a header, a figure or an
# expression the edge could not take.
zone_edges='[{"Cluster": "zone-a", "TunnelID": "0a1b2c3d-1111-4222-8333-444455556666"}]'
for c in "tunnel-split demo-lt none" "tunnel-split demo-lz zones"; do
  read -r base lc zoned <<<"$c"
  want="README.md components/edge/gateway.yaml"
  cp "$work/$base.json" "$work/limit-off-$zoned.json"
  if [ "$zoned" = zones ]; then
    want="$want components/zone-edge/gateway.yaml"
    yq -p json -o json '. + {"ZoneEdges": '"$zone_edges"'}' "$work/$base.json" >"$work/limit-off-$zoned.json"
  fi
  yq -p json -o json '. + {"VisitorLimit": '"$visitor_limit"'}' "$work/limit-off-$zoned.json" >"$work/limit-on-$zoned.json"
  for on in off on; do
    "$work/render" -out "$work/limit-$on-$zoned" -cluster "$lc" -flavor k3s -build-registry "" -data "$work/limit-$on-$zoned.json" >/dev/null
  done
  changed="$({ diff -rq "$work/limit-off-$zoned" "$work/limit-on-$zoned" || true; } \
    | sed -E "s#^Files $work/limit-off-$zoned/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
  [ "$changed" = "$(words "$want")" ] \
    && ok "the visitor's limit on $base, $zoned: it changes only $want" \
    || bad "the visitor's limit on $base, $zoned: it changes '$changed', want '$(words "$want")'"
done
zone_policy="$(one_doc "$work/limit-on-zones/components/zone-edge/gateway.yaml" BackendTrafficPolicy edge)"
[ "$(of "$zone_policy" '.spec.rateLimit.local.rules[0].limit.requests')" = 1200 ] \
  && [ "$(of "$zone_policy" '.spec | keys | join(",")')" = targetRefs,timeout,rateLimit,responseOverride ] \
  && [ "$(line "$work/limit-on-zones/components/zone-edge/gateway.yaml" 'select(.kind == "EnvoyProxy") | .spec.filterOrder[] | .name + "<" + .before')" \
    = "envoy.filters.http.local_ratelimit<envoy.filters.http.ext_authz" ] \
  && ok "a workload cluster's own edge: the zones' figure, counted before the sign-in check" \
  || bad "a workload cluster's own edge: its limit is wrong: $zone_policy"
# The request timeout, 15 seconds in Envoy where nobody names one, is off there
# with the limit and without, as on the management cluster's edge.
for on in off on; do
  f="$work/limit-$on-zones/components/zone-edge/gateway.yaml"
  [ "$(sel "$f" 'select(.kind == "BackendTrafficPolicy") | .metadata.name + " " + .spec.timeout.http.requestTimeout')" = "edge 0s" ] \
    && ok "a workload cluster's own edge, the limit $on: no request timeout" \
    || bad "a workload cluster's own edge, the limit $on: its request timeout is '$(sel "$f" 'select(.kind == "BackendTrafficPolicy") | .spec.timeout')'"
done
[ "$(of "$(one_doc "$work/limit-off-zones/components/zone-edge/gateway.yaml" BackendTrafficPolicy edge)" '.spec | keys | join(",")')" = targetRefs,timeout ] \
  && [ -z "$(sel "$work/limit-off-zones/components/zone-edge/gateway.yaml" 'select(.kind == "EnvoyProxy") | .spec.filterOrder[]?')" ] \
  && ok "a workload cluster's own edge without the limit: the timeout alone, and no order of filters" \
  || bad "a workload cluster's own edge without the limit: something of it is there"
i=0
while IFS= read -r refused; do
  i=$((i + 1))
  # shellcheck disable=SC2086 # the flags split on purpose
  if "$work/render" -out "$work/limit-refused-$i" -cluster demo -flavor k3s -build-registry "" ${refused%%@*} -visitor-limit "${refused#*@}" >/dev/null 2>&1; then
    bad "hack/render $refused: rendered, want a refusal"
  else
    ok "hack/render ${refused/@/-visitor-limit }: refused"
  fi
done <<REFUSED
@$visitor_limit
-edge traefik -platform-domain $split_domain @$visitor_limit
-edge gateway -platform-domain $split_domain -private-edge @$visitor_limit
-edge gateway -platform-domain $split_domain @{"Header": "CF Connecting", "Infrared": 600, "Zones": 1200}
-edge gateway -platform-domain $split_domain @{"Header": "CF-Connecting-IP", "Infrared": 600}
-edge gateway -platform-domain $split_domain @{"Header": "CF-Connecting-IP", "Infrared": 600, "Zones": 1200, "Spare": "192[.]0["}
REFUSED

# --- A policy is never in a wave before its Gateway ---------------------------------
# Envoy Gateway writes no status on a policy whose target Gateway does not
# exist, and Argo CD's health for its policies is Progressing until there is
# one, so a policy in an earlier wave than its Gateway holds the sync there and
# the Gateway is never made: a fresh install never converges, while an upgrade,
# whose Gateway is already there, does (install conformance run irgke-m-5q8wd,
# template v0.1.78). Every rendered tree above, and the zone edge's source,
# which no tree above renders for a workload cluster's own Argo CD.
policies=0
wave_bad=""
while IFS= read -r f; do
  while IFS=' ' read -r kind name ns gw pw; do
    [ -n "$kind" ] || continue
    policies=$((policies + 1))
    gwave="$(sel "$f" "select(.kind == \"Gateway\" and .metadata.name == \"$gw\" and .metadata.namespace == \"$ns\") | .metadata.annotations[\"argocd.argoproj.io/sync-wave\"] // \"0\"" | head -1)"
    [ -n "$gwave" ] || continue
    [ "$pw" -ge "$gwave" ] || wave_bad="$wave_bad ${f#"$work"/}:$kind/$name($pw<$gwave)"
  done < <(sel "$f" 'select(.kind == "ClientTrafficPolicy" or .kind == "BackendTrafficPolicy" or .kind == "SecurityPolicy" or .kind == "EnvoyExtensionPolicy")
    | .kind as $k | .metadata as $m | .spec.targetRefs[]? | select(.kind == "Gateway")
    | $k + " " + $m.name + " " + $m.namespace + " " + .name + " " + ($m.annotations["argocd.argoproj.io/sync-wave"] // "0")')
done < <(grep -rl --include='*.yaml' -e 'kind: ClientTrafficPolicy' -e 'kind: BackendTrafficPolicy' -e 'kind: SecurityPolicy' -e 'kind: EnvoyExtensionPolicy' "$work" 2>/dev/null)
zsrc="$(sed -n '/^kind: ClientTrafficPolicy/,/^spec:/p' template/components/zone-edge/gateway.yaml.tmpl | sed -n 's/.*argocd.argoproj.io\/sync-wave: "\(-\{0,1\}[0-9]*\)".*/\1/p')"
zgw="$(sed -n '/^kind: Gateway$/,/^spec:/p' template/components/zone-edge/gateway.yaml.tmpl | sed -n 's/.*argocd.argoproj.io\/sync-wave: "\(-\{0,1\}[0-9]*\)".*/\1/p')"
[ "$policies" -gt 0 ] && [ -z "$wave_bad" ] && [ "${zsrc:-0}" -ge "${zgw:-0}" ] \
  && ok "every Gateway's policy ($policies rendered, and the zone edge's) is in its Gateway's wave or after it" \
  || bad "a policy is in a wave before its Gateway, so a fresh install never converges:${wave_bad:- none rendered}${zsrc:+ (zone edge policy $zsrc, Gateway ${zgw:-0})}"

# --- A code index pin that is the chart's own default -----------------------------
# The chart marks a pin equal to its own default "default": true. The code index
# still runs at it, but the infrared Application does not carry it, so a chart
# upgrade moves the code index with the chart (drift row 53).
ci_default="{\"code-index\":{\"tag\":\"$ci_tag\",\"digest\":\"$ci_digest\",\"default\":true}}"
cluster="$(render_again code-index-pull "$work/code-index-default" -images "$ci_default")"
changed="$({ diff -rq "$work/code-index-pull" "$work/code-index-default" || true; } \
  | sed -E "s#^Files $work/code-index-pull/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
ci_app="$work/code-index-default/registry/clusters/$cluster/components/infrared.yaml"
if [ "$changed" = "registry/clusters/$cluster/components/infrared.yaml" ] \
    && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.codeIndex | [.enabled, .image]' "$ci_app")" = '[true,null]' ] \
    && grep -qF "$ci_digest" "$work/code-index-default/components/code-index/code-index.yaml"; then
  ok "a default code index pin: the code index runs at it, the infrared Application leaves it out"
else
  bad "a default code index pin: changed '$changed'; want only the infrared Application, codeIndex [true,null] and the image still run"
fi

# --- Substrate's test actors are a setting that renders nothing --------------------
# substrate-test-actors in Disabled, on the one install's shape: Agent Substrate
# 1.0 has no test actors, so only the infrared Application changes: it drops
# substrate.testActors, which it carries when the name is absent so adoption
# keeps the chart's setting, and still carries only infisical.
cluster="$(render_again substrate "$work/substrate-test-actors-off" -disabled '["infisical","substrate-test-actors"]')"
changed="$({ diff -rq "$work/substrate" "$work/substrate-test-actors-off" || true; } \
  | sed -E "s#^Files $work/substrate/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
want="registry/clusters/$cluster/components/infrared.yaml"
off_app="$work/substrate-test-actors-off/registry/clusters/$cluster/components/infrared.yaml"
[ "$changed" = "$want" ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject | [.components, .substrate]' "$off_app")" = '[{"disabled":["infisical"]},null]' ] \
  && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.substrate' "$work/substrate/registry/clusters/$cluster/components/infrared.yaml")" = '{"testActors":true}' ] \
  && ! grep -q 'substrate-test-actors' <(sed -n '/^Left out on purpose/,/^$/p' "$work/substrate-test-actors-off/README.md") \
  && ok "substrate-test-actors: changes only the infrared Application's substrate.testActors, and the infrared Application never carries the name" \
  || bad "substrate-test-actors: changed '$changed', want '$want', or the infrared Application or README carry it wrong"

# --- One node: the stores on the cluster's one node ------------------------------
# StoresSingleNode with the stores, on the stores alone and on the one install's
# shape (the registry variant): one server of each kind, every file written once
# (replication off, the masters' default 000), and only SeaweedFS's Application,
# the repo's README and the infrared Application, which carries
# stores.singleNode, change. Without the stores it changes nothing, so no
# production cluster, which never sets it, renders anything new.
sw_v='.spec.sources[] | select(.chart == "seaweedfs") | .helm.valuesObject'
for base in stores-plain registry; do
  out="$work/single-node-$base"
  cluster="$(render_again "$base" "$out" -stores-single-node)" || { bad "single node: no variant $base"; continue; }
  sw="registry/clusters/$cluster/components/seaweedfs.yaml"
  infrared="registry/clusters/$cluster/components/infrared.yaml"
  changed="$({ diff -rq "$work/$base" "$out" || true; } | sed -E "s#^Files $work/$base/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
  want="$(printf '%s\n' README.md "$sw" "$infrared" | sort | tr '\n' ' ' | sed 's/ $//')"
  if [ "$changed" = "$want" ] \
      && [ "$(sel "$out/$sw" "$sw_v | (.master.replicas, .volume.replicas, .filer.replicas, .s3.replicas) | tostring" | tr '\n' ' ')" = "1 1 1 1 " ] \
      && [ "$(sel "$out/$sw" "$sw_v | .global.seaweedfs.enableReplication")" = false ] \
      && [ -z "$(sel "$out/$sw" "$sw_v | .global.seaweedfs.replicationPlacement // \"\"")" ] \
      && [ "$(sel "$out/$sw" "$sw_v | .volume.dataDirs[0].type")" = hostPath ] \
      && ! grep -q 'volume.balance' <<<"$(sel "$out/$sw" "$sw_v | .master.config")" \
      && [ -z "$(sel "$out/$sw" "$sw_v | .s3.affinity // \"\"")" ] \
      && [ "$(sel "$work/$base/$sw" "$sw_v | .s3.affinity" | yq -N -r '.podAntiAffinity.requiredDuringSchedulingIgnoredDuringExecution[0].topologyKey')" = kubernetes.io/hostname ] \
      && [ "$(yq -o json -I0 '.spec.sources[0].helm.valuesObject.stores' "$out/$infrared")" = '{"enabled":true,"singleNode":true}' ]; then
    ok "single node ($base): SeaweedFS 1 master, 1 volume server, 1 filer, 1 S3 gateway with no rule against a second on its node (its rolls start the new pod beside the old), every file once; only its Application, the README and the infrared Application change"
  else
    bad "single node ($base): changed '$changed', want '$want'; or SeaweedFS is not one of each with every file once, the one S3 gateway keeps the rule against two on a node (or the gateways across the nodes lost it), or stores.singleNode is not carried"
  fi
done
render_again k3s "$work/single-node-k3s" -stores-single-node >/dev/null
changed="$({ diff -rq "$work/k3s" "$work/single-node-k3s" || true; } | tr '\n' ' ')"
[ -z "$changed" ] && ok "single node without the stores: nothing changes" \
  || bad "single node without the stores changes files: $changed"

# --- The metrics store's size ------------------------------------------------------
# MetricsStorage (infrared-docs-internal ADR 0075, lane H) on each of VMSingle's
# storage branches: a claim on k3s without the stores (k3s), on EKS (eks) and on
# Google Cloud with the metrics' nightly copy (gcs-gke), and an emptyDir on k3s
# with the stores (stores-plain). Set, the claim or the emptyDir is that size,
# and only the victoria-metrics-k8s-stack Application changes, nothing in it
# but VMSingle's storage (its objects compared with the storage taken out) and
# its comments. Unset, every variant above keeps 10Gi (the metrics check), and
# hack/render refuses a size the operator never hands over.
vm_storage='.spec.sources[1].helm.valuesObject.vmsingle.spec | {"storage": .storage, "volumes": .volumes}'
vm_rest='del(.spec.sources[1].helm.valuesObject.vmsingle.spec.storage, .spec.sources[1].helm.valuesObject.vmsingle.spec.volumes)'
for base in k3s eks gcs-gke stores-plain; do
  out="$work/metrics-size-$base"
  cluster="$(render_again "$base" "$out" -metrics-storage 40Gi)" || { bad "metrics size: no variant $base"; continue; }
  vm="registry/clusters/$cluster/components/victoria-metrics-k8s-stack.yaml"
  changed="$({ diff -rq "$work/$base" "$out" || true; } | sed -E "s#^Files $work/$base/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//')"
  if [ "$base" = stores-plain ]; then
    kind=emptyDir want_vm='{"storage":{"resources":{"requests":{"storage":"0"}}},"volumes":[{"name":"data","emptyDir":{"sizeLimit":"40Gi"}}]}'
  else
    kind=claim want_vm='{"storage":{"resources":{"requests":{"storage":"40Gi"}}},"volumes":null}'
  fi
  if [ "$changed" = "$vm" ] && [ "$(yq -o json -I0 "$vm_storage" "$out/$vm")" = "$want_vm" ] \
      && [ "$(yq -o json -I0 "$vm_rest" "$out/$vm")" = "$(yq -o json -I0 "$vm_rest" "$work/$base/$vm")" ]; then
    ok "metrics size ($base): VMSingle's $kind is 40Gi, and only its Application changes, nothing in it but the storage and its comments"
  else
    bad "metrics size ($base): changed '$changed', want '$vm'; storage $(yq -o json -I0 "$vm_storage" "$out/$vm"), want $want_vm; or more of the Application changed"
  fi
done
for size in 0Gi 1.5Gi 40G 40 040Gi 40gi; do
  if "$work/render" -out "$work/metrics-size-refused" -metrics-storage "$size" >/dev/null 2>"$work/metrics-size-refused.log"; then
    bad "metrics size: hack/render took $size"
  elif grep -q 'MetricsStorage must be' "$work/metrics-size-refused.log"; then
    ok "metrics size: hack/render refuses $size"
  else
    bad "metrics size: hack/render refused $size for another reason: $(cat "$work/metrics-size-refused.log")"
  fi
  rm -rf "$work/metrics-size-refused"
done

# --- The metrics' door ------------------------------------------------------------
# MetricsAuth (infrared-docs-internal docs/home-defense.md, step 5; README "The
# metrics' door"): door on Google Cloud with the metrics' nightly copy and the
# fence (gcs-gke), the same at enforced, enforced on k3s, the door without an
# issuer, and the door beside Grafana's sign-in through Infrared (oidc). Each
# changes the victoria-metrics-k8s-stack Application and the README alone.
# The door: vmauth with no anonymous route; three users, each labelled for it,
# the JWT ones matching the issuer, their ServiceAccount and the audience, and
# Grafana's writing nothing; Grafana's datasources at the door, by the uids the
# dashboards read, with the password from vmuser-grafana; the policy
# metrics-door, with the Kubernetes API's proxy on GKE alone; the fence leaving
# vmauth to it; the nightly copy labelled; the door's alert; and the rest of
# the values as they were. enforced: the six policies beside it and the fence
# leaving the stack's components to them, the API's proxy admitted to the
# door, the stores and vmalert on GKE alone. NodeExporterAuth: node-exporter's
# proxy by digest, its HTTPS scrape with vmagent's token, and vmagent's Role.
# hack/render refuses what the operator never hands over.
door_iss="https://container.googleapis.com/v1/projects/demo/locations/us-central1-a/clusters/demo-gk"
door_flags=(-metrics-auth door -metrics-auth-issuer "$door_iss" -metrics-auth-audience infrared-metrics)
enforced_flags=(-metrics-auth enforced -metrics-auth-issuer "$door_iss" -metrics-auth-audience infrared-metrics)
# door_changed <base dir> <dir>: the files that differ, sorted, on one line.
door_changed() { { diff -rq "$1" "$2" || true; } | sed -E "s#^Files $1/(.*) and .* differ\$#\\1#" | sort | tr '\n' ' ' | sed 's/ $//'; }
# door_q <dir> <cluster> <yq expression over the Application's values>: one line of JSON.
door_q() { yq -o json -I0 ".spec.sources[1].helm.valuesObject | $3" "$1/registry/clusters/$2/components/victoria-metrics-k8s-stack.yaml"; }
# gcs-gke with the fence: hack/render takes -network-policies beside -data only
# from the file, as the operator hands it over.
yq -p json -o json '. + {"NetworkPolicies": true}' "$work/gcs-gke.json" >"$work/gcs-gke-fence.json"
door_gke() { "$work/render" -out "$1" -cluster demo-gk -flavor k3s -build-registry "$zot_registry" -data "$work/gcs-gke-fence.json" "${@:2}" >/dev/null; }
door_gke "$work/door-gke-base"
door_gke "$work/door-gke" "${door_flags[@]}"
door_gke "$work/enforced-gke" "${enforced_flags[@]}"
render_again k3s "$work/enforced-k3s" "${enforced_flags[@]}" >/dev/null
render_again k3s "$work/door-noissuer" -metrics-auth door >/dev/null
render_again oidc "$work/door-oidc" "${door_flags[@]}" >/dev/null
render_again k3s "$work/node-exporter-auth" -node-exporter-auth >/dev/null
for pair in "door-gke-base door-gke demo-gk" "door-gke-base enforced-gke demo-gk" "k3s enforced-k3s demo" "k3s door-noissuer demo" \
    "oidc door-oidc demo-oi" "k3s node-exporter-auth demo"; do
  read -r base variant cluster <<<"$pair"
  changed="$(door_changed "$work/$base" "$work/$variant")"
  want="README.md registry/clusters/$cluster/components/victoria-metrics-k8s-stack.yaml"
  [ "$changed" = "$want" ] && ok "metrics' door ($variant): only the stack's Application and the README change" \
    || bad "metrics' door ($variant): changed '$changed', want '$want'"
done
want_vmauth='{"enabled":true,"port":"8427","internal":"8426","replicas":2,"selectAll":false,"selector":{"infrared.darkshift.io/metrics-user":"true"},"anonymousOff":true}'
got_vmauth="$(door_q "$work/door-gke" demo-gk '.vmauth | {"enabled": .enabled, "port": .spec.port, "internal": .spec.internalListenPort, "replicas": .spec.replicaCount, "selectAll": .spec.selectAllByDefault, "selector": .spec.userSelector.matchLabels, "anonymousOff": .spec.unauthorizedUserAccessSpec.disabled}')"
[ "$got_vmauth" = "$want_vmauth" ] && ok "metrics' door: vmauth with two replicas, its users by label, and no anonymous route" \
  || bad "metrics' door: vmauth is $got_vmauth, want $want_vmauth"
door_url=http://vmauth-victoria-metrics-k8s-stack.monitoring.svc:8427
want_ds="VictoriaMetrics plugin=true|alertmanager=0|VictoriaMetrics $door_url grafana \$VMAUTH_GRAFANA_PASSWORD default=true|Alertmanager $door_url grafana \$VMAUTH_GRAFANA_PASSWORD default=false"
got_ds="$(door_q "$work/door-gke" demo-gk '.defaultDatasources | [(.victoriametrics.datasources[] | .uid + " plugin=" + (.plugin | tostring)), ("alertmanager=" + (.alertmanager.datasources | length | tostring)), (.extra[] | .uid + " " + .url + " " + .basicAuthUser + " " + .secureJsonData.basicAuthPassword + " default=" + ((.isDefault // false) | tostring))] | join("|")' | jq -r .)"
[ "$got_ds" = "$want_ds" ] && ok "metrics' door: Grafana's datasources at the door by the dashboards' uids, the chart's own a stand-in" \
  || bad "metrics' door: Grafana's datasources are '$got_ds', want '$want_ds'"
[ "$(door_q "$work/door-gke" demo-gk '.grafana.envValueFrom | with_entries(select(.key | test("^GF_METRICS_") | not))')" = '{"VMAUTH_GRAFANA_PASSWORD":{"secretKeyRef":{"name":"vmuser-grafana","key":"password"}}}' ] \
  && [ "$(door_q "$work/door-oidc" demo-oi '.grafana.envValueFrom | keys | join(",")' | jq -r .)" \
    = GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET,GF_METRICS_BASIC_AUTH_USERNAME,GF_METRICS_BASIC_AUTH_PASSWORD,VMAUTH_GRAFANA_PASSWORD ] \
  && ok "metrics' door: Grafana's password from vmuser-grafana, beside Grafana's sign-in secret with OIDC and its metrics credential" \
  || bad "metrics' door: Grafana's envValueFrom is $(door_q "$work/door-gke" demo-gk '.grafana.envValueFrom'), with OIDC $(door_q "$work/door-oidc" demo-oi '.grafana.envValueFrom | keys')"
want_users="$(jq -cnS --arg iss "$door_iss" '[
  {name: "grafana", label: "true", issuer: null, sub: null, aud: null, vmAccess: null,
   paths: "/api/v1/query,/api/v1/query_range,/api/v1/query_exemplars,/api/v1/series,/api/v1/labels,/api/v1/label/.+/values,/api/v1/metadata,/api/v1/status/.+,/api/v1/rules,/api/v1/alerts,/api/v1/format_query,/api/v1/parse_query,/vmalert/.+"},
  {name: "infrared-api", label: "true", issuer: $iss, sub: "system:serviceaccount:infrared:infrared-api", aud: "infrared-metrics", vmAccess: {},
   paths: "/api/v1/query,/api/v1/query_range,/api/v1/write"},
  {name: "infrared-operator", label: "true", issuer: $iss, sub: "system:serviceaccount:infrared:infrared-operator", aud: "infrared-metrics", vmAccess: {},
   paths: "/api/v1/query"}]')"
got_users="$(door_q "$work/door-gke" demo-gk '[.extraObjects[] | select(.kind == "VMUser") | {"name": .metadata.name, "label": .metadata.labels["infrared.darkshift.io/metrics-user"], "issuer": .spec.jwt.oidc.issuer, "sub": .spec.jwt.matchClaims.sub, "aud": .spec.jwt.matchClaims.aud, "vmAccess": .spec.jwt.defaultVMAccessClaim, "paths": (.spec.targetRefs[0].paths | join(","))}]' | jq -cS .)"
[ "$got_users" = "$want_users" ] && ok "metrics' door: grafana, infrared-api and infrared-operator, each labelled; the API's and the operator's by token, matching their ServiceAccounts and the audience" \
  || bad "metrics' door: the users are '$got_users', want '$want_users'"
[ "$(door_q "$work/door-gke" demo-gk '[.extraObjects[] | select(.kind == "VMUser" and .metadata.name == "grafana") | .spec.generatePassword, (.spec.targetRefs[].paths[] | select(test("write|import|admin|snapshot|export|delete|federate|^/metrics")))] | join(",")' | jq -r .)" = true ] \
  && ok "metrics' door: grafana's password is generated, and it writes, imports, deletes, snapshots and exports nothing" \
  || bad "metrics' door: grafana's user takes a path that writes, or its password is not generated"
[ "$(door_q "$work/door-noissuer" demo '[.extraObjects[] | select(.kind == "VMUser") | .metadata.name] | join(",")' | jq -r .)" = grafana ] \
  && ok "metrics' door without an issuer: grafana's user alone" || bad "metrics' door without an issuer renders a user for the API or the operator"
# door_rules <dir> <cluster> <policy>: each rule as its peers@ports, a peer as
# <namespace>/<pods>: the pods by app.kubernetes.io/name or k8s-app, any other
# label as key=value, an In list joined with +, and * for every pod.
door_rules() {
  door_q "$1" "$2" ".extraObjects[] | select(.kind == \"NetworkPolicy\" and .metadata.name == \"$3\") | .spec" | jq -r '
    [.ingress[] | ([.from[]? | (.namespaceSelector.matchLabels["kubernetes.io/metadata.name"] // "monitoring") + "/" +
      (if (.podSelector // {}) == {} then "*"
       elif .podSelector.matchLabels then (.podSelector.matchLabels | to_entries
         | map(if .key == "app.kubernetes.io/name" or .key == "k8s-app" then .value else .key + "=" + .value end) | join("&"))
       else (.podSelector.matchExpressions[0].values | join("+")) end)] | join(",")) + "@" + ([.ports[]?.port | tostring] | join(","))]
    | join(" ")'
}
want_door_gke="monitoring/*,infrared/*@8427 monitoring/vmagent@ kube-system/konnectivity-agent@8427"
want_door_k3s="monitoring/*,infrared/*@8427 monitoring/vmagent@"
[ "$(door_rules "$work/door-gke" demo-gk metrics-door)" = "$want_door_gke" ] && [ "$(door_rules "$work/enforced-k3s" demo metrics-door)" = "$want_door_k3s" ] \
  && [ "$(door_q "$work/door-gke" demo-gk '.extraObjects[] | select(.metadata.name == "metrics-door") | .spec.podSelector.matchLabels["app.kubernetes.io/name"]' | jq -r .)" = vmauth ] \
  && ok "metrics' door: metrics-door admits monitoring and Infrared's namespace on 8427, vmagent on any port, and the Kubernetes API's proxy on GKE alone" \
  || bad "metrics' door: metrics-door admits '$(door_rules "$work/door-gke" demo-gk metrics-door)' on GKE and '$(door_rules "$work/enforced-k3s" demo metrics-door)' on k3s"
fence_sel() { door_q "$1" demo-gk '.extraObjects[] | select(.kind == "NetworkPolicy" and .metadata.name == "infrared-fence") | .spec.podSelector'; }
[ "$(fence_sel "$work/door-gke-base")" = '{}' ] \
  && [ "$(fence_sel "$work/door-gke")" = '{"matchExpressions":[{"key":"app.kubernetes.io/name","operator":"NotIn","values":["vmauth"]}]}' ] \
  && [ "$(fence_sel "$work/enforced-gke")" = '{"matchExpressions":[{"key":"app.kubernetes.io/name","operator":"NotIn","values":["vmauth","vmsingle","vmagent","vmalert","vmalertmanager","kube-state-metrics","victoria-metrics-operator"]}]}' ] \
  && ok "metrics' door: the fence in monitoring leaves the door, and at enforced the stack's components, to their own policies" \
  || bad "metrics' door: the fence selects $(fence_sel "$work/door-gke") at door and $(fence_sel "$work/enforced-gke") at enforced"
policies() { door_q "$1" "$2" '[.extraObjects[] | select(.kind == "NetworkPolicy") | .metadata.name] | join(" ")' | jq -r .; }
[ "$(policies "$work/door-gke" demo-gk)" = "infrared-fence metrics-door" ] \
  && [ "$(policies "$work/enforced-gke" demo-gk)" = "infrared-fence metrics-door metrics-stores metrics-agents metrics-rules metrics-alerts metrics-exporters metrics-operator-webhook" ] \
  && [ "$(policies "$work/enforced-k3s" demo)" = "metrics-door metrics-stores metrics-agents metrics-rules metrics-alerts metrics-exporters metrics-operator-webhook" ] \
  && ok "metrics' door: enforced adds the six policies, with the fence or without" \
  || bad "metrics' door: the policies are '$(policies "$work/door-gke" demo-gk)' at door and '$(policies "$work/enforced-gke" demo-gk)' at enforced"
want_enf="metrics-stores=monitoring/vmauth+vmagent+vmalert,monitoring/infrared.darkshift.io/metrics-store-client=true@8428,8429 kube-system/konnectivity-agent@8428,8429;metrics-agents=monitoring/vmagent@;metrics-rules=monitoring/vmagent@ monitoring/vmsingle@8080 kube-system/konnectivity-agent@8080;metrics-alerts=monitoring/vmagent@ monitoring/vmalert+vmauth@9093 kube-system/konnectivity-agent@9093;metrics-exporters=monitoring/vmagent@;metrics-operator-webhook=@9443"
got_enf=""
for pol in metrics-stores metrics-agents metrics-rules metrics-alerts metrics-exporters metrics-operator-webhook; do
  got_enf="$got_enf${got_enf:+;}$pol=$(door_rules "$work/enforced-gke" demo-gk "$pol")"
done
[ "$got_enf" = "$want_enf" ] && ok "metrics' door: at enforced each component answers the stack's own pods, the door and, on GKE, the Kubernetes API's proxy" \
  || bad "metrics' door: enforced admits '$got_enf', want '$want_enf'"
[ "$(door_q "$work/enforced-k3s" demo '[.extraObjects[] | select(.kind == "NetworkPolicy") | .spec.ingress[].from[]? | select(.podSelector.matchLabels["k8s-app"] == "konnectivity-agent")] | length')" = 0 ] \
  && ok "metrics' door: off GKE no policy admits the Kubernetes API's proxy" || bad "metrics' door: a policy admits konnectivity off GKE"
[ "$(door_q "$work/door-gke" demo-gk '.extraObjects[] | select(.kind == "CronJob" and .metadata.name == "metrics-backup") | .spec.jobTemplate.spec.template.metadata.labels["infrared.darkshift.io/metrics-store-client"]' | jq -r .)" = true ] \
  && [ "$(door_q "$work/door-gke" demo-gk '.extraObjects[] | select(.kind == "VMRule" and .metadata.name == "infrared-platform") | .spec.groups[0].rules[] | select(.alert == "InfraredMetricsDoorDown") | .expr' | jq -r .)" \
    = 'max(up{job="vmauth-victoria-metrics-k8s-stack", platform="demo-gk"}) == 0 or absent(up{job="vmauth-victoria-metrics-k8s-stack", platform="demo-gk"})' ] \
  && ok "metrics' door: the nightly copy carries the stores' client label, and the door has its alert" \
  || bad "metrics' door: the nightly copy lacks its label, or the alert InfraredMetricsDoorDown is wrong"
door_rest='del(.vmauth, .defaultDatasources, .grafana.envValueFrom) | .extraObjects |= [.[] | select(.kind != "VMUser" and .kind != "NetworkPolicy" and .kind != "VMRule" and .kind != "CronJob")]'
[ "$(door_q "$work/door-gke" demo-gk "$door_rest")" = "$(door_q "$work/door-gke-base" demo-gk "$door_rest")" ] \
  && ok "metrics' door: the rest of the stack's values as they were" || bad "metrics' door: values beyond the door's change"
want_ne='{"proxy":true,"sha":true,"scheme":"https","token":"/var/run/secrets/kubernetes.io/serviceaccount/token","skipVerify":true,"drops":1,"rule":{"apiGroups":[""],"resources":["services/victoria-metrics-k8s-stack-prometheus-node-exporter"],"resourceNames":["victoria-metrics-k8s-stack-prometheus-node-exporter"],"verbs":["get"]}}'
got_ne="$(door_q "$work/node-exporter-auth" demo '{"proxy": .["prometheus-node-exporter"].kubeRBACProxy.enabled, "sha": (.["prometheus-node-exporter"].kubeRBACProxy.image.sha | test("^[0-9a-f]{64}$")), "scheme": .["prometheus-node-exporter"].vmScrape.spec.endpoints[0].scheme, "token": .["prometheus-node-exporter"].vmScrape.spec.endpoints[0].bearerTokenFile, "skipVerify": .["prometheus-node-exporter"].vmScrape.spec.endpoints[0].tlsConfig.insecureSkipVerify, "drops": (.["prometheus-node-exporter"].vmScrape.spec.endpoints[0].metricRelabelConfigs | length), "rule": .vmagent.rbac.rules[0]}')"
[ "$got_ne" = "$want_ne" ] && ok "node-exporter behind kube-rbac-proxy by digest, scraped over HTTPS with vmagent's token, which its Role allows" \
  || bad "node-exporter behind its proxy: $got_ne, want $want_ne"
for args in "-metrics-auth clients" "-metrics-auth off" "-metrics-auth-issuer $door_iss" "-metrics-auth door -metrics-auth-audience infrared.metrics" \
    "-metrics-auth door -metrics-auth-issuer http://container.googleapis.com/v1/x"; do
  # shellcheck disable=SC2086
  if "$work/render" -out "$work/door-refused" $args >/dev/null 2>"$work/door-refused.log"; then
    bad "metrics' door: hack/render took $args"
  elif grep -q 'MetricsAuth' "$work/door-refused.log"; then
    ok "metrics' door: hack/render refuses $args"
  else
    bad "metrics' door: hack/render refused $args for another reason: $(cat "$work/door-refused.log")"
  fi
  rm -rf "$work/door-refused"
done

# --- Slack -------------------------------------------------------------------------
# AlertsSlack (workspace TODO 1117; README "Slack"): on k3s, where nothing else
# asks for the platform's tokens, it changes the stack's Application, the
# store, its wait, its kustomization, its Application and the README; on a
# gateway edge, whose store renders anyway, the stack's Application, the store
# and the README; with the metrics stack left out, nothing. Alertmanager: the
# receiver slack reads the webhook's file, sends resolved messages and builds
# them from infrared-slack.tmpl, with the link and the button to the platform
# org's Incidents only where there is an InfraredHost; two routes after none's,
# to slack with continue and a day's repeat, then to infrared-platform again;
# the webhook's Secret mounted optional, and spec.secrets as before. The
# ExternalSecret copies alerts-slack-webhook into monitoring/infrared-alerts-slack
# through the store, which admits monitoring.
render_again k3s "$work/alerts-slack" -alerts-slack >/dev/null
render_again gateway "$work/alerts-slack-gw" -alerts-slack >/dev/null
render_again k3s "$work/alerts-slack-novm-base" -disabled '["victoria-metrics-k8s-stack"]' >/dev/null
render_again k3s "$work/alerts-slack-novm" -disabled '["victoria-metrics-k8s-stack"]' -alerts-slack >/dev/null
slack_want() { printf '%s\n' "$@" | sort | tr '\n' ' ' | sed 's/ $//'; }
for pair in "k3s alerts-slack demo" "gateway alerts-slack-gw demo-gw" "alerts-slack-novm-base alerts-slack-novm -"; do
  read -r base variant cluster <<<"$pair"
  changed="$(door_changed "$work/$base" "$work/$variant")"
  case "$variant" in
    alerts-slack) want="$(slack_want README.md components/platform-tokens/kustomization.yaml components/platform-tokens/store.yaml \
      components/platform-tokens/wait.yaml "registry/clusters/$cluster/components/platform-tokens.yaml" \
      "registry/clusters/$cluster/components/victoria-metrics-k8s-stack.yaml")" ;;
    alerts-slack-gw) want="$(slack_want README.md components/platform-tokens/store.yaml \
      "registry/clusters/$cluster/components/victoria-metrics-k8s-stack.yaml")" ;;
    *) want="" ;;
  esac
  [ "$changed" = "$want" ] && ok "Slack ($variant): only '${want:-nothing}' change" \
    || bad "Slack ($variant): changed '$changed', want '$want'"
done
# slack_q <dir> <cluster> <jq expression over Alertmanager's values>: one line of JSON.
slack_q() {
  yq -o json -I0 '.spec.sources[1].helm.valuesObject.alertmanager' "$1/registry/clusters/$2/components/victoria-metrics-k8s-stack.yaml" | jq -c "$3"
}
gw_incidents="https://$gw_host/incidents?org=demo-org"
want_slack_routes='["none","none","none","none","none","none","slack infrared_slack=\"true\" continue=true repeat=24h","infrared-platform infrared_slack=\"true\" continue=false repeat=-","infrared-platform namespace=~\"ir-org-.+\",infrared_product=\"\" continue=false repeat=-"]'
got_slack_routes="$(slack_q "$work/alerts-slack-gw" demo-gw '[.config.route.routes[] | .receiver + (if .receiver == "none" then "" else " " + (.matchers | join(",")) + " continue=" + ((.continue // false) | tostring) + " repeat=" + (.repeat_interval // "-") end)]')"
want_slack_rcv="$(jq -cn --arg u "$gw_incidents" '{"names":["infrared-platform","none","slack"],"file":"/etc/vm/secrets/infrared-alerts-slack/url","resolved":true,"username":"Infrared",
  "color":"{{ template \"infrared.slack.color\" . }}","title":"{{ template \"infrared.slack.title\" . }}","text":"{{ template \"infrared.slack.text\" . }}",
  "fallback":"{{ template \"infrared.slack.fallback\" . }}","footer":"Infrared on demo-gw | {{ .CommonLabels.alertname }}","link":$u,"actions":[{"type":"button","text":"Open in Infrared","url":$u}]}')"
got_slack_rcv="$(slack_q "$work/alerts-slack-gw" demo-gw '.config.receivers as $r | ($r[] | select(.name == "slack") | .slack_configs[0]) as $s | {"names": [$r[].name], "file": $s.api_url_file, "resolved": $s.send_resolved, "username": $s.username, "color": $s.color, "title": $s.title, "text": $s.text, "fallback": $s.fallback, "footer": $s.footer, "link": $s.title_link, "actions": $s.actions}')"
want_slack_spec='{"secrets":["infrared-alert-webhook"],"volumes":[{"name":"infrared-alerts-slack","secret":{"secretName":"infrared-alerts-slack","optional":true}}],"volumeMounts":[{"name":"infrared-alerts-slack","mountPath":"/etc/vm/secrets/infrared-alerts-slack","readOnly":true}]}'
got_slack_spec="$(slack_q "$work/alerts-slack-gw" demo-gw '.spec | {"secrets": .secrets, "volumes": .volumes, "volumeMounts": .volumeMounts}')"
slack_tmpl="$(slack_q "$work/alerts-slack-gw" demo-gw '.templateFiles["infrared-slack.tmpl"]' | jq -r .)"
if [ "$got_slack_routes" = "$want_slack_routes" ] && [ "$got_slack_rcv" = "$want_slack_rcv" ] && [ "$got_slack_spec" = "$want_slack_spec" ] \
  && [ "$(slack_q "$work/alerts-slack-gw" demo-gw '.templateFiles | keys')" = '["infrared-slack.tmpl"]' ] \
  && [ "$(grep -o '{{ define "infrared\.slack\.[a-z]*" }}' <<<"$slack_tmpl" | tr '\n' ' ')" \
    = '{{ define "infrared.slack.color" }} {{ define "infrared.slack.title" }} {{ define "infrared.slack.text" }} {{ define "infrared.slack.fallback" }} ' ] \
  && grep -qF '*Since:* {{ . }}' <<<"$slack_tmpl" && grep -qF '*What it costs:* {{ . }}' <<<"$slack_tmpl" && grep -qF '*What to do:* {{ . }}' <<<"$slack_tmpl" \
  && [ "$(slack_q "$work/alerts-slack" demo '.config.receivers[] | select(.name == "slack") | .slack_configs[0] | [has("title_link"), has("actions")]')" = '[false,false]' ]; then
  ok "Slack: the receiver slack from the webhook's file with its own message, linked to the platform org's Incidents with an InfraredHost alone; its two routes after none's; the webhook's Secret mounted optional"
else
  bad "Slack: routes $got_slack_routes, want $want_slack_routes; receiver $got_slack_rcv, want $want_slack_rcv; spec $got_slack_spec, want $want_slack_spec"
fi
want_slack_es='{"name":"infrared-alerts-slack","namespace":"monitoring","store":"ClusterSecretStore/infrared-platform","target":"infrared-alerts-slack Owner Retain","data":[{"secretKey":"url","remoteRef":{"key":"infrared-platform-tokens","property":"alerts-slack-webhook"}}]}'
got_slack_es="$(yq -o json -I0 '[.spec.sources[1].helm.valuesObject.extraObjects[] | select(.kind == "ExternalSecret")]' \
  "$work/alerts-slack-gw/registry/clusters/demo-gw/components/victoria-metrics-k8s-stack.yaml" \
  | jq -c '.[] | {"name": .metadata.name, "namespace": .metadata.namespace, "store": (.spec.secretStoreRef.kind + "/" + .spec.secretStoreRef.name),
      "target": (.spec.target.name + " " + .spec.target.creationPolicy + " " + .spec.target.deletionPolicy), "data": .spec.data}')"
# store_ns <dir>: the namespaces the store infrared-platform admits, one line of JSON.
store_ns() { yq -o json -I0 'select(.kind == "ClusterSecretStore") | .spec.conditions[0].namespaces' "$1/components/platform-tokens/store.yaml"; }
if [ "$got_slack_es" = "$want_slack_es" ] && [ "$(store_ns "$work/alerts-slack")" = '["monitoring"]' ] \
  && jq -e 'index("monitoring") != null' <<<"$(store_ns "$work/alerts-slack-gw")" >/dev/null \
  && jq -e 'index("monitoring") == null' <<<"$(store_ns "$work/gateway")" >/dev/null \
  && [ "$(jq -c 'del(.[] | select(. == "monitoring"))' <<<"$(store_ns "$work/alerts-slack-gw")")" = "$(store_ns "$work/gateway")" ]; then
  ok "Slack: the ExternalSecret copies alerts-slack-webhook into monitoring/infrared-alerts-slack, key url, through the store, which admits monitoring with Slack alone"
else
  bad "Slack: the ExternalSecret is $got_slack_es, want $want_slack_es, or the store's namespaces are wrong"
fi

# --- The telemetry plane: what a Mac's vmagent keeps, and how often it scrapes ---
# (localred findings O7 and T3). The vmagent of the telemetry variant keeps, of
# the operator's and the API's registries and of its own, the series the Fleet
# dashboard names and a few beside them, and scrapes the kubelet's cAdvisor
# series every 10 s where its other jobs scrape every 30. The names the
# dashboard reads are taken from the metrics stack's render (the
# telemetry-metrics variant), so a panel added later for a family the lists
# drop fails here, and not as an empty panel on a Mac.
tele_scrape="$work/telemetry-scrape.yaml"
sel "$work/telemetry/components/telemetry/vmagent.yaml" \
  'select(.kind == "ConfigMap" and .metadata.name == "vmagent-config") | .data["scrape.yaml"]' >"$tele_scrape"
# keep_regex <job>: the alternatives of the job's keep rule on __name__, joined with |.
keep_regex() {
  sel "$tele_scrape" '.scrape_configs[] | select(.job_name == "'"$1"'") | .metric_relabel_configs[]
    | select(.action == "keep" and .source_labels[0] == "__name__") | .regex
    | ((select(tag == "!!seq") | join("|")), (select(tag == "!!str")))'
}
# kept <regex> <name>: true when the anchored regex keeps the series name.
kept() { jq -en --arg re "$1" --arg n "$2" '$n | test("^(" + $re + ")$")' >/dev/null; }
infrared_keep="$(keep_regex infrared)"
vmagent_keep="$(keep_regex vmagent)"
if [ "$(sel "$tele_scrape" '.global.scrape_interval')" = 30s ] \
    && [ "$(sel "$tele_scrape" '.scrape_configs[] | select(.job_name == "kubelet-cadvisor") | .scrape_interval')" = 10s ] \
    && [ "$(sel "$tele_scrape" '[.scrape_configs[] | select(.job_name != "kubelet-cadvisor") | .scrape_interval // "30s"] | unique | join(",")')" = 30s ]; then
  ok "telemetry: the cAdvisor scrape runs every 10 s, every other scrape every 30 s"
else
  bad "telemetry: the scrape intervals are not 10 s for kubelet-cadvisor and 30 s for every other job"
fi
# Every dashboard the stack carries (the ConfigMaps labelled grafana_dashboard:
# the Fleet and installs dashboards everywhere, the zones' on a Gateway edge),
# and every series name their queries hold.
fleet_names="$work/fleet-names.txt"
tele_stack="$work/telemetry-metrics/registry/clusters/demo-te/components/victoria-metrics-k8s-stack.yaml"
plane_rules="$(sel "$tele_stack" '.spec.sources[1].helm.valuesObject.vmagent.additionalRemoteWrites[0].inlineUrlRelabelConfig | tojson')"
plane_re() { jq -r --argjson i "$1" '.[$i].regex | if type == "array" then join("|") else . end' <<<"$plane_rules"; }
plane_family() { plane_re "$1" | sed -E 's/^[^;]*;//'; }
plane_infrared="$(plane_re 0)|$(plane_family 1)"
plane_up="$(plane_re 2)"
plane_vmagent="$(plane_family 3)"
plane_container="$(plane_re 4 | sed -E 's/;.*$//')"
dashboards() { sel "$work/$1-built/victoria-metrics-k8s-stack.yaml" 'select(.kind == "ConfigMap" and .metadata.labels.grafana_dashboard == "1") | .data[]'; }
dashboard_uids="$({ dashboards telemetry-metrics; dashboards gateway; } | jq -r '.uid' | sort -u | tr '\n' ' ' | sed 's/ $//')"
if [ "$dashboard_uids" = "infrared-edge-zones infrared-fleet infrared-installs" ] \
  && { dashboards telemetry-metrics; dashboards gateway; } \
    | jq -r '[.. | objects | select(has("expr")) | .expr | strings] | .[] | gsub("[\\n\\t]"; " ")' \
    | { grep -oE '(^|[^a-zA-Z0-9_:$])[a-zA-Z_:][a-zA-Z0-9_:]*[[:space:]]*[{[]' || true; } \
    | sed -E 's/^[^a-zA-Z_:]//; s/[[:space:]]*[{[]$//' | LC_ALL=C sort -u >"$fleet_names" \
  && grep -qx infrared_step_cost_usd_total "$fleet_names" && grep -qx workqueue_depth "$fleet_names" \
  && grep -qx vmagent_remotewrite_requests_total "$fleet_names" && grep -qx infrared_model_calls_total "$fleet_names" \
  && grep -qx infrared_install_info "$fleet_names" && ! grep -qx infrared_zone "$fleet_names"; then
  ok "dashboards: three, $dashboard_uids, and their queries read"
  missing=""
  while read -r name; do
    case "$name" in
      infrared_*|controller_runtime_*|workqueue_*|process_*|go_*) kept "$infrared_keep" "$name" || missing="$missing infrared:$name" ;;
      vmagent_*|vm_persistentqueue_*) kept "$vmagent_keep" "$name" || missing="$missing vmagent:$name" ;;
      up|scrape_*) { kept "$infrared_keep" "$name" && kept "$vmagent_keep" "$name"; } || missing="$missing infrared,vmagent:$name" ;;
    esac
  done <"$fleet_names"
  if [ -z "$missing" ]; then
    ok "telemetry: the keep lists of the jobs infrared and vmagent keep every series every dashboard names for them"
  else
    bad "telemetry: a dashboard names series that the keep lists drop:$missing"
  fi
  # The stack's own write to the plane (ADR 0069 T8) keeps the same list, by
  # job: its rules mark a series to keep, then keep the marked alone. Each
  # family's regex is the rule's, after the job's part.
  missing=""
  while read -r name; do
    case "$name" in
      infrared_*|controller_runtime_*|workqueue_*|process_*|go_*) kept "$plane_infrared" "$name" || missing="$missing $name" ;;
      vmagent_*|vm_persistentqueue_*) kept "$plane_vmagent" "$name" || missing="$missing $name" ;;
      up|scrape_*) kept "$plane_up" "$name" || missing="$missing $name" ;;
      container_memory_working_set_bytes|container_cpu_usage_seconds_total) kept "$plane_container" "$name" || missing="$missing $name" ;;
    esac
  done <"$fleet_names"
  if [ -z "$missing" ] \
    && [ "$(jq -r '[.[0].sourceLabels, .[1].sourceLabels, .[2].sourceLabels, .[3].sourceLabels, .[4].sourceLabels] | map(join(",")) | join(" ")' <<<"$plane_rules")" = "__name__ job,__name__ __name__ job,__name__ __name__,namespace,container" ] \
    && [ "$(jq -r '[.[0], .[1], .[2], .[3], .[4]] | map(.targetLabel + "=" + .replacement) | unique | join(" ")' <<<"$plane_rules")" = "__tmp_plane=keep" ] \
    && [ "$(jq -r '.[5] | .action + " " + (.sourceLabels | join(",")) + " " + .regex' <<<"$plane_rules")" = "keep __tmp_plane keep" ] \
    && [ "$(jq -r '.[6] | .action + " " + .regex' <<<"$plane_rules")" = "labeldrop __tmp_plane" ] \
    && [ "$(jq -r '.[7] | .action + " " + .if + " " + .regex' <<<"$plane_rules")" = 'labeldrop {__name__=~"container_.*"} id|name|image' ] \
    && [ "$(jq -r '.[8] | .action + " " + .regex' <<<"$plane_rules")" = 'labeldrop user\.email|user\.id|organization\.id|user_email|user_id|organization_id' ]; then
    ok "telemetry-metrics: the stack's write to the plane keeps every series every dashboard names, marks then keeps, drops the marker, the container labels and the identity labels"
  else
    bad "telemetry-metrics: the stack's write to the plane drops a series a dashboard names ($missing), or its rules are wrong: $plane_rules"
  fi
  # ...and nothing the stack scrapes beside: the operator's and the API's
  # families by their jobs alone, the container families for ir-org-*
  # containers alone, and none of the kubelet's, kube-state-metrics', the
  # node exporter's or Argo CD's.
  leaked=""
  for pair in "kube-state-metrics;process_resident_memory_bytes" "node-exporter;go_goroutines" "argocd-server;controller_runtime_reconcile_total" \
      "victoria-metrics-k8s-stack-grafana;process_cpu_seconds_total" "vmsingle-victoria-metrics-k8s-stack;vm_app_version"; do
    ! kept "$(plane_re 1)" "$pair" && ! kept "$(plane_re 3)" "$pair" || leaked="$leaked $pair"
  done
  for name in kube_pod_info node_cpu_seconds_total argocd_app_info kubelet_running_pods vm_cache_entries container_network_receive_bytes_total; do
    ! kept "$plane_infrared" "$name" && ! kept "$plane_up" "$name" && ! kept "$plane_vmagent" "$name" && ! kept "$plane_container" "$name" || leaked="$leaked $name"
  done
  for triple in "container_memory_working_set_bytes;argocd;app" "container_cpu_usage_seconds_total;ir-org-acme;" "container_memory_working_set_bytes;monitoring;vmsingle"; do
    ! kept "$(plane_re 4)" "$triple" || leaked="$leaked $triple"
  done
  kept "$(plane_re 1)" "infrared-api;process_resident_memory_bytes" && kept "$(plane_re 1)" "infrared-operator;controller_runtime_reconcile_errors_total" \
    && kept "$(plane_re 3)" "vmagent-victoria-metrics-k8s-stack;vmagent_remotewrite_requests_total" \
    && kept "$(plane_re 4)" "container_cpu_usage_seconds_total;ir-org-acme;step" || leaked="$leaked (lost) infrared-api;process_resident_memory_bytes"
  [ -z "$leaked" ] \
    && ok "telemetry-metrics: the stack's write to the plane leaves the rest of what it scrapes behind" \
    || bad "telemetry-metrics: the stack's write to the plane would leak, or lose:$leaked"
else
  bad "dashboards: could not read every dashboard's queries from the files beside the metrics stack's chart (uids: $dashboard_uids)"
fi
# With a telemetry URL and without one, the same Data otherwise (ADR 0069 T8),
# with a registry so that its alert is among the rules: the stack differs in the
# remote write (its URL shown on vmagent's own series), the platform name
# (vmagent's label and the platform rules' selectors, their groups' filter and
# the store queries of their Slack text) and the writes-failing rule alone.
# Text first, comments aside: the 81 lines that go
# are the label, the filter of the chart's groups, of infrared-platform and of
# infrared-kubernetes, the sixteen rules' expressions (the two stale conformance
# alerts' in two lines and four), the two of InfraredAPIMemoryHigh's, the seven
# lines of InfraredModelKeyRefused's, the
# four of InfraredDailyAuditFailed's (three and one), the three of
# InfraredWorkflowStopped's (two and one), the three of
# InfraredApplicationsNotAtRest's (three and one), the two of
# InfraredActorLeftBehind's, the two of InfraredGiteaCorrectionsRepeating's (one
# and one), the three of InfraredRunsHeld's, the two of
# InfraredWorkstationDegraded's, the three of
# InfraredImageNotPulled's (two and one), the seven lines of the
# copy of Grype's database's since and cost that query the store, the
# certificates' description, the six lines of
# infrared-kubernetes's KubeJobFailed that name the platform (five of its
# expression, one of its description), the four each of its
# KubeContainerOOMKilled and TooManyScrapeErrors (three and one), and the
# three of its AlertmanagerFailedToSendAlerts (two and one); then the values
# as JSON with those taken out or put back, equal; and with the platform's own
# name, no rule or query of the stack selects the cluster's.
"$work/render" -out "$work/plane-on" -cluster demo-pn -flavor k3s -build-registry "" -data "$work/telemetry-metrics.json" -registry "$zot_registry" >/dev/null
"$work/render" -out "$work/plane-off" -cluster demo-pn -flavor k3s -build-registry "" -data "$work/stores.json" -registry "$zot_registry" >/dev/null
plane_app="registry/clusters/demo-pn/components/victoria-metrics-k8s-stack.yaml"
plane_gone="$({ diff <(grep -v '^ *#' "$work/plane-off/$plane_app") <(grep -v '^ *#' "$work/plane-on/$plane_app") || true; } | { grep '^<' || true; })"
if [ "$(d3_diff "$work/plane-off" "$work/plane-on")" = "README.md $plane_app" ] \
  && [ "$(grep -c . <<<"$plane_gone")" = 81 ] \
  && [ "$(grep -vcE '^< +(platform: demo-pn|extra_filters: \[.\{platform=~"demo-pn\|\.\*/\.\*\|"\}.\]|expr: .*platform="demo-pn".*|[^:]*platform="demo-pn".*|.*query (\(printf )?".*platform=\\"demo-pn\\".*)$' <<<"$plane_gone")" = 0 ] \
  && [ "$(yq -o json -I0 '.spec.sources[1].helm.valuesObject' "$work/plane-on/$plane_app" \
        | jq -c -S 'def own: .params.extra_filters |= map(gsub("=~\"demo-mac\\|"; "=~\"demo-pn|"));
          del(.vmagent.additionalRemoteWrites, .vmagent.spec.remoteWriteSettings) | .vmagent.spec.externalLabels.platform = "demo-pn"
          | .defaultRules.group.spec |= own | .extraObjects |= map(if .kind == "VMRule" then .spec.groups |= map(own) else . end)
          | .extraObjects |= map(if .kind == "VMRule" and .metadata.name == "infrared-platform"
              then .spec.groups[0].rules |= (map(select(.alert != "InfraredTelemetryWritesFailing")) | map(.expr |= gsub("platform=\"demo-mac\""; "platform=\"demo-pn\""))
                | map(if .annotations then .annotations |= map_values(gsub("platform=\\\\\"demo-mac\\\\\""; "platform=\\\"demo-pn\\\"")) else . end))
              elif .kind == "VMRule" and .metadata.name == "infrared-kubernetes"
              then .spec.groups[0].rules |= map((.expr |= gsub("platform=\"demo-mac\""; "platform=\"demo-pn\""))
                | .annotations |= map_values(gsub("platform=\\\\\"demo-mac\\\\\""; "platform=\\\"demo-pn\\\"")))
              else . end)')" = "$(yq -o json -I0 '.spec.sources[1].helm.valuesObject' "$work/plane-off/$plane_app" | jq -c -S .)" ] \
  && ! grep -qE 'platform=~?\\?"demo-pn' "$work/plane-on/$plane_app" \
  && [ "$(sel "$work/plane-off/$plane_app" '.spec.sources[1].helm.valuesObject.vmagent | has("additionalRemoteWrites")')" = false ]; then
  ok "plane-off: without a telemetry URL the stack is the one with it, but for the remote write, the platform name and the writes-failing rule; with one, no rule takes the cluster's name for the platform's"
else
  bad "plane-off: the stack without a telemetry URL differs from the one with it beyond the remote write, the platform name and the writes-failing rule: $(d3_diff "$work/plane-off" "$work/plane-on"); $(head -6 <<<"$plane_gone")"
fi
trimmed=""
for name in workqueue_queue_duration_seconds_bucket workqueue_retries_total controller_runtime_active_workers \
    rest_client_requests_total go_gc_duration_seconds process_open_fds; do
  ! kept "$infrared_keep" "$name" || trimmed="$trimmed infrared:$name"
done
for name in flag vm_http_requests_total vm_promscrape_scrape_duration_seconds_bucket go_gc_duration_seconds process_open_fds; do
  ! kept "$vmagent_keep" "$name" || trimmed="$trimmed vmagent:$name"
done
for name in infrared_step_cost_usd_total infrared_api_request_duration_seconds_bucket controller_runtime_reconcile_time_seconds_bucket; do
  kept "$infrared_keep" "$name" || trimmed="$trimmed (lost) infrared:$name"
done
if [ -z "$trimmed" ]; then
  ok "telemetry: the keep lists drop the operator's workqueue, client and runtime families and vmagent's flags and HTTP series, and keep Infrared's own"
else
  bad "telemetry: the keep lists are wrong for:$trimmed"
fi
tele_infrared_list="$work/telemetry-infrared-series.txt"
plane_infrared_list="$work/plane-infrared-series.txt"
sel "$tele_scrape" '.scrape_configs[] | select(.job_name == "infrared") | .metric_relabel_configs[]
  | select(.action == "keep" and .source_labels[0] == "__name__") | .regex
  | ((select(tag == "!!seq") | .[]), (select(tag == "!!str"))) | select(test("^infrared_"))' >"$tele_infrared_list"
jq -r '.[0].regex | if type == "array" then .[] else . end' <<<"$plane_rules" >"$plane_infrared_list"
if [ -s "$tele_infrared_list" ] \
  && cmp -s "$tele_infrared_list" "$plane_infrared_list" \
  && [ "$(LC_ALL=C sort -u "$tele_infrared_list")" = "$(cat "$tele_infrared_list")" ] \
  && jq -Rse 'split("\n") | map(select(length > 0)) | length > 0 and all(test("^infrared_[a-z0-9_]+(_\\(bucket\\|count\\|sum\\))?$"))' "$tele_infrared_list" >/dev/null \
  && ! kept "$infrared_keep" "infrared_unlisted_total" \
  && ! kept "$plane_infrared" "infrared_unlisted_total"; then
  ok "telemetry: both vmagent keep lists name the same $(wc -l <"$tele_infrared_list" | tr -d ' ') sorted infrared_* series, with no wildcard, and drop unlisted infrared_* series"
else
  bad "telemetry: vmagent.yaml and victoria-metrics-k8s-stack.yaml disagree on infrared_* series, are unsorted, or keep a wildcard"
fi
# Cross-repo parity with infrared-docs's telemetry page (workspace TODO 1562):
# every backticked infrared_* series in column 1 of "## What is sent" must
# match the template's named infrared_* families, and 0.2's copy too when it
# sits beside it. Skipped when infrared-docs is not checked out (CI, bin/gate).
TELEMETRY_DOC="${TELEMETRY_DOC:-$root/../infrared-docs/docs/operate/telemetry.md}"
telemetry_doc_series() {
  awk '
    /^## What is sent$/ { inside = 1; next }
    inside && /^## / { exit }
    inside && /^\|/ {
      split($0, cols, "|")
      print cols[2]
    }
  ' "$1" | { grep -oE '`infrared_[a-z0-9_]+`' || true; } | tr -d '`' | LC_ALL=C sort -u
}
check_telemetry_doc() {
  local doc="$1" label="$2" doc_list="$work/telemetry-doc-series.txt" only_tmpl only_doc
  telemetry_doc_series "$doc" >"$doc_list"
  only_tmpl="$(LC_ALL=C comm -23 "$work/template-infrared-families.txt" "$doc_list" | tr '\n' ' ' | sed 's/ $//')"
  only_doc="$(LC_ALL=C comm -13 "$work/template-infrared-families.txt" "$doc_list" | tr '\n' ' ' | sed 's/ $//')"
  if [ -s "$doc_list" ] && [ -z "$only_tmpl" ] && [ -z "$only_doc" ]; then
    ok "telemetry: $label names the exact $(wc -l <"$work/template-infrared-families.txt" | tr -d ' ') infrared_* series in the keep lists"
  else
    bad "telemetry: $label and the keep lists disagree (only in template: ${only_tmpl:-none}; only on page: ${only_doc:-none})"
  fi
}
sed -E 's/_[(]bucket[|]count[|]sum[)]$//' "$tele_infrared_list" | LC_ALL=C sort -u >"$work/template-infrared-families.txt"
if [ -f "$TELEMETRY_DOC" ]; then
  check_telemetry_doc "$TELEMETRY_DOC" "$TELEMETRY_DOC"
  tele_v02_doc="$(dirname "$TELEMETRY_DOC")/../../versioned_docs/version-0.2/operate/telemetry.md"
  if [ -f "$tele_v02_doc" ]; then
    check_telemetry_doc "$tele_v02_doc" "$tele_v02_doc"
  fi
else
  echo "skip: $TELEMETRY_DOC is not checked out; the telemetry page is not compared"
fi

# --- a build registry that is not ECR ---------------------------------------------
# No ECR login job and no privileged namespace; builds/registry-push is the org's.
"$work/render" -out "$work/ghcr" -cluster demo-g -flavor k3s -build-registry ghcr.io/demo-org >/dev/null
if kubectl kustomize "$work/ghcr/components/builds" > "$work/ghcr-builds.yaml"; then
  if grep -qE 'ecr-login|build-credentials' "$work/ghcr-builds.yaml"; then
    bad "ghcr: ECR login rendered for a non-ECR registry"
  else
    [ "$(yq -N -r 'select(.kind == "ClusterBuilder") | .spec.tag' "$work/ghcr-builds.yaml")" = ghcr.io/demo-org/kpack-builder ] \
      && ok "ghcr: builds without ECR login" || bad "ghcr: ClusterBuilder tag wrong"
  fi
else
  bad "ghcr: kustomize build components/builds"
fi

# The dashboards are no values of the chart, so its tpl never reads them: a
# legend names its labels as Grafana does, with nothing quoted for Helm.
while read -r v uid want; do
  legends="$(sel "$work/$v-built/victoria-metrics-k8s-stack.yaml" "select(.metadata.name == \"$uid-dashboard\") | .data[\"$uid.json\"]" \
    | jq -r '[.panels[].targets[]?.legendFormat // empty] | unique | join("|")')"
  if [[ "|$legends|" == *"$want"* ]] && ! grep -qE '`|\{\{ ' <<<"$legends"; then
    ok "$v: the legends of the dashboard $uid name their labels as Grafana reads them"
  else
    bad "$v: the legends of the dashboard $uid are wrong: $legends"
  fi
done <<'EOF_LEGENDS'
gateway infrared-edge-zones |{{infrared_zone}}|
gateway infrared-fleet {{platform}}
telemetry-metrics infrared-installs {{platform}} {{model}} {{kind}}
EOF_LEGENDS
# The monitoring stack's extraObjects go through the chart's tpl: render the
# chart itself with the gateway variant's values, so a {{ }} quoted wrong
# fails here and not in Argo CD. Skipped (and said) when the chart can't be
# fetched.
vmks_app="$work/gateway/registry/clusters/demo-gw/components/victoria-metrics-k8s-stack.yaml"
vmks_version="$(yq -r '.spec.sources[1].targetRevision' "$vmks_app")"
yq '.spec.sources[1].helm.valuesObject' "$vmks_app" >"$work/vmks-values.yaml"
if helm pull victoria-metrics-k8s-stack --repo https://victoriametrics.github.io/helm-charts/ --version "$vmks_version" \
    --untar -d "$work/vmks-chart" >/dev/null 2>&1; then
  if helm template victoria-metrics-k8s-stack "$work/vmks-chart/victoria-metrics-k8s-stack" -n monitoring \
      -f "$work/vmks-values.yaml" >"$work/vmks.yaml" 2>"$work/vmks.err"; then
    [ "$(yq -N -r 'select(.kind == "VMPodScrape" and .metadata.name == "edge-envoy") | .metadata.namespace' "$work/vmks.yaml")" = envoy-gateway-system ] \
      && [ "$(yq -N -r 'select(.kind == "VMPodScrape" and .metadata.name == "edge-envoy") | .spec.selector.matchLabels["gateway.envoyproxy.io/owning-gateway-name"] + "/" + .spec.selector.matchLabels["gateway.envoyproxy.io/owning-gateway-namespace"]' "$work/vmks.yaml")" = edge/envoy-gateway-system ] \
      && ok "gateway: the monitoring chart renders the Envoy scrape, of the edge's Envoy alone" || bad "gateway: no VMPodScrape edge-envoy from the monitoring chart"
    # vmagent's external labels reach the VMAgent the chart makes.
    [ "$(yq -N -r 'select(.kind == "VMAgent") | .spec.externalLabels | .cluster + "," + .platform' "$work/vmks.yaml")" = demo-gw,demo-gw ] \
      && ok "gateway: the monitoring chart gives vmagent the external labels cluster and platform" \
      || bad "gateway: the monitoring chart's VMAgent lacks the external labels cluster and platform"
    # Node labels copied onto kubelet series took them past VMSingle's 40.
    [ "$(yq -N -r 'select(.kind == "VMNodeScrape") | .spec.relabelConfigs[] | select(.action == "labelmap") | .regex' "$work/vmks.yaml" | wc -l | tr -d ' ')" = 0 ] \
      && [ "$(yq -N -r 'select(.kind == "VMNodeScrape") | .metadata.name' "$work/vmks.yaml" | wc -l | tr -d ' ')" -ge 2 ] \
      && ok "gateway: the kubelet and cAdvisor scrapes copy no node labels" || bad "gateway: a VMNodeScrape copies node labels onto its series"
    # Grafana's own metrics and local admin through the chart (README
    # "Grafana's own metrics"; workspace TODO 794, TODO 1553): vmagent's scrape
    # of Grafana on the grafana Service's own port with the Secret
    # grafana-metrics; Grafana's container taking the same from its environment,
    # with no password in grafana.ini (the chart's assertNoLeakedSecrets
    # passed); no admin Secret or checksum/secret pod annotation from the chart,
    # grafana and both sidecars reading grafana-admin, two renders of the chart
    # byte-for-byte identical, and the hook's script through tpl unchanged.
    g_port="$(yq -N -r 'select(.kind == "Service" and .metadata.name == "victoria-metrics-k8s-stack-grafana") | .spec.ports[0].name' "$work/vmks.yaml")"
    g_ini="$(yq -N -r 'select(.kind == "ConfigMap" and .metadata.name == "victoria-metrics-k8s-stack-grafana") | .data["grafana.ini"]' "$work/vmks.yaml")"
    g_dep="$(one_doc "$work/vmks.yaml" Deployment victoria-metrics-k8s-stack-grafana)"
    g_admin_env='["grafana-sc-dashboard:REQ_PASSWORD=grafana-admin/admin-password","grafana-sc-dashboard:REQ_USERNAME=grafana-admin/admin-user","grafana-sc-datasources:REQ_PASSWORD=grafana-admin/admin-password","grafana-sc-datasources:REQ_USERNAME=grafana-admin/admin-user","grafana:GF_SECURITY_ADMIN_PASSWORD=grafana-admin/admin-password","grafana:GF_SECURITY_ADMIN_USER=grafana-admin/admin-user"]'
    gm_hook='select(.kind == "Job" and .metadata.name == "grafana-metrics-prepare") | .spec.template.spec.containers[0].command[2]'
    if [ -n "$g_port" ] \
      && [ "$(one_doc "$work/vmks.yaml" VMServiceScrape victoria-metrics-k8s-stack-grafana | yq -o json -I0 '[.metadata.namespace] + [.spec.endpoints[] | .port + " " + .basicAuth.username.name + "/" + .basicAuth.username.key + " " + .basicAuth.password.name + "/" + .basicAuth.password.key]')" \
        = "[\"monitoring\",\"$g_port grafana-metrics/username grafana-metrics/password\"]" ] \
      && [ "$(yq -o json -I0 '[.spec.template.spec.containers[] | select(.name == "grafana") | .env[] | select(.name | test("^GF_METRICS_")) | .name + "=" + .valueFrom.secretKeyRef.name + "/" + .valueFrom.secretKeyRef.key]' <<<"$g_dep")" \
        = '["GF_METRICS_BASIC_AUTH_PASSWORD=grafana-metrics/password","GF_METRICS_BASIC_AUTH_USERNAME=grafana-metrics/username"]' ] \
      && [ -z "$(yq -N -r 'select(.kind == "Secret" and (.metadata.name == "victoria-metrics-k8s-stack-grafana" or .metadata.name == "grafana-admin" or .metadata.name == "grafana-metrics")) | .metadata.name' "$work/vmks.yaml")" ] \
      && [ "$(yq -r '(.spec.template.metadata.annotations // {}) | has("checksum/secret")' <<<"$g_dep")" = false ] \
      && [ "$(yq -o json -I0 '[.spec.template.spec.containers[] | .name + ":" + (.env[] | select(.name == "GF_SECURITY_ADMIN_USER" or .name == "GF_SECURITY_ADMIN_PASSWORD" or .name == "REQ_USERNAME" or .name == "REQ_PASSWORD") | .name + "=" + .valueFrom.secretKeyRef.name + "/" + .valueFrom.secretKeyRef.key)] | sort' <<<"$g_dep")" \
        = "$g_admin_env" ] \
      && [ -n "$g_ini" ] && ! grep -q 'basic_auth' <<<"$g_ini" \
      && [ -n "$(yq -N -r "$gm_hook" "$work/vmks.yaml")" ] \
      && [ "$(yq -N -r "$gm_hook" "$work/vmks.yaml")" = "$(yq -r ".spec.sources[1].helm.valuesObject.extraObjects[] | $gm_hook" "$vmks_app")" ] \
      && helm template victoria-metrics-k8s-stack "$work/vmks-chart/victoria-metrics-k8s-stack" -n monitoring \
        -f "$work/vmks-values.yaml" >"$work/vmks-2.yaml" 2>"$work/vmks-2.err" \
      && cmp -s "$work/vmks.yaml" "$work/vmks-2.yaml"; then
      ok "gateway: the chart omits Grafana's Secret and checksum/secret, wires grafana-admin to grafana and both sidecars, renders deterministically, scrapes Grafana on $g_port with grafana-metrics, and keeps the hook's script"
    else
      bad "gateway: Grafana's admin or metrics credential through the chart, its determinism, grafana.ini or the hook's script is wrong"
    fi
  else
    bad "gateway: helm template victoria-metrics-k8s-stack $vmks_version: $(head -c 300 "$work/vmks.err")"
  fi
  # The metrics' nightly copy, its script among the extraObjects, through the
  # chart's tpl on Google Cloud (variant gcs-gke).
  yq '.spec.sources[1].helm.valuesObject' "$work/gcs-gke/registry/clusters/demo-gk/components/victoria-metrics-k8s-stack.yaml" >"$work/vmks-gke-values.yaml"
  if helm template victoria-metrics-k8s-stack "$work/vmks-chart/victoria-metrics-k8s-stack" -n monitoring \
      -f "$work/vmks-gke-values.yaml" >"$work/vmks-gke.yaml" 2>"$work/vmks-gke.err"; then
    [ "$(yq -N -r 'select(.kind == "CronJob" and .metadata.name == "metrics-backup") | .spec.jobTemplate.spec.template.spec.containers[0].args[0]' "$work/vmks-gke.yaml" \
        | grep -cE '^(day=\$\(date -u \+%a|/vmbackup-prod .*-dst="\$base/latest"$|/vmbackup-prod .*-origin="\$base/latest" -dst="\$base/\$day"$)')" = 3 ] \
      && ok "gcs-gke: the metrics' nightly copy survives the chart's tpl" || bad "gcs-gke: the metrics' nightly copy is wrong after tpl"
    # On GKE neither the API server (past vmagent's scrape limit) nor CoreDNS
    # (GKE runs kube-dns) is scraped, and the chart's sync job turns off the
    # rule groups that read the API server, so none fires or records no data
    # for good (infrared-cp-google, 2026-11-06). The gateway variant, off
    # Google Cloud, keeps both scrapes.
    api_off() { yq -N -r 'select(.kind == "ConfigMap" and (.metadata.name | test("sync-job-config$"))) | .data["config.yaml"]' "$1" \
      | yq -r '[.rules.groups["kube-apiserver-burnrate.rules", "kube-apiserver-availability.rules", "kube-apiserver-histogram.rules", "kube-apiserver-slos", "kubernetes-system-apiserver"].enabled] | map(. == false) | all'; }
    [ "$(yq -N -r 'select(.kind == "VMServiceScrape") | .metadata.name' "$work/vmks-gke.yaml" | grep -cE 'kube-api-server|core-dns')" = 0 ] \
      && [ "$(api_off "$work/vmks-gke.yaml")" = true ] \
      && [ "$(yq -N -r 'select(.kind == "VMServiceScrape") | .metadata.name' "$work/vmks.yaml" | grep -cE 'kube-api-server|core-dns')" = 2 ] \
      && [ "$(api_off "$work/vmks.yaml")" = false ] \
      && ok "gcs-gke: no API server or CoreDNS scrape, and no API server rules, on GKE; both kept elsewhere" \
      || bad "gcs-gke: GKE still scrapes the API server or CoreDNS or reads its rules, or another cloud lost them: $(yq -N -r 'select(.kind == "VMServiceScrape") | .metadata.name' "$work/vmks-gke.yaml" | tr '\n' ' ')"
    # A Spot node's cAdvisor scrape drops kube-system and the other nodes'
    # scrape leaves Spot nodes out, so each node is scraped once; off Google
    # Cloud the chart's one cAdvisor scrape stays (workspace TODO 558).
    node_scrape() { yq -N -o json -I0 "select(.kind == \"VMNodeScrape\" and .metadata.name == \"victoria-metrics-k8s-stack-$2\") | $3" "$1"; }
    [ "$(node_scrape "$work/vmks-gke.yaml" cadvisor-spot '.spec.selector.matchLabels["cloud.google.com/gke-spot"]')" = '"true"' ] \
      && [ "$(node_scrape "$work/vmks-gke.yaml" cadvisor-spot '.spec.metricRelabelConfigs[] | select(.action == "drop" and .regex == "kube-system") | .action')" = '"drop"' ] \
      && [ "$(node_scrape "$work/vmks-gke.yaml" cadvisor '.spec.selector.matchExpressions[0].operator')" = '"DoesNotExist"' ] \
      && [ -z "$(node_scrape "$work/vmks.yaml" cadvisor-spot '.metadata.name')" ] \
      && [ -z "$(node_scrape "$work/vmks.yaml" cadvisor '.spec.selector | select(length > 0)')" ] \
      && ok "gcs-gke: a Spot node's cAdvisor scrape drops kube-system, every node scraped once; one scrape elsewhere" \
      || bad "gcs-gke: the cAdvisor scrapes split by Spot are wrong: $(yq -N -r 'select(.kind == "VMNodeScrape") | .metadata.name' "$work/vmks-gke.yaml" | tr '\n' ' ')"
    # TooHighChurnRate24h is off on every install: builds' short-lived pods
    # tripped it on every busy day (workspace TODO 558).
    churn_off() { yq -N -r 'select(.kind == "ConfigMap" and (.metadata.name | test("sync-job-config$"))) | .data["config.yaml"]' "$1" \
      | yq -r '.rules.common.rules.TooHighChurnRate24h.enabled // .rules.rules.TooHighChurnRate24h.enabled'; }
    [ "$(churn_off "$work/vmks-gke.yaml")" = false ] && [ "$(churn_off "$work/vmks.yaml")" = false ] \
      && ok "gcs-gke: TooHighChurnRate24h is off, on GKE and elsewhere" \
      || bad "gcs-gke: TooHighChurnRate24h is still on: $(churn_off "$work/vmks-gke.yaml") / $(churn_off "$work/vmks.yaml")"
    # The chart's KubeJobFailed is off everywhere, and the VMRule
    # infrared-kubernetes fires it in its place: a CronJob's Job only while it
    # is that CronJob's newest (workspace TODO 940), one alert for one failing
    # kind of Job, and none for a run's step (workspace TODO 1418).
    jobfailed_off() { yq -N -r 'select(.kind == "ConfigMap" and (.metadata.name | test("sync-job-config$"))) | .data["config.yaml"]' "$1" \
      | yq -r '.rules.common.rules.KubeJobFailed.enabled // .rules.rules.KubeJobFailed.enabled'; }
    jobfailed_rule() { yq -N -o json -I0 'select(.kind == "VMRule" and .metadata.name == "infrared-kubernetes") | .spec.groups[0].rules[] | select(.alert == "KubeJobFailed")' "$1"; }
    [ "$(jobfailed_off "$work/vmks-gke.yaml")" = false ] && [ "$(jobfailed_off "$work/vmks.yaml")" = false ] \
      && jq -e '(.expr | contains("owner_kind=~\"CronJob|Cluster\"") and contains("kube_job_status_start_time") and contains("unless on (namespace, job_name)")
          and startswith("count by (namespace, jobs) (") and contains("owner_kind=~\"CronJob|Cluster|AgentWorkflowRun\"")
          and contains("\"jobs\", \"$1$2\", \"job_name\", \"(summary-video|go-cache|security-evidence|security-rescan)-.+|(.+)-[0-9]{8}\""))
        and .for == "15m" and .labels == {"severity": "warning"} and (.annotations.summary | contains("{{ $labels.namespace }}/{{ $labels.jobs }}"))' <<<"$(jobfailed_rule "$work/vmks-gke.yaml")" >/dev/null \
      && [ -n "$(jobfailed_rule "$work/vmks.yaml")" ] \
      && ok "gcs-gke: the chart's KubeJobFailed is off; infrared-kubernetes fires it for a CronJob's or a Cluster's newest Job alone, once for a CronJob's Jobs and for each kind made by commit or image, and for no run's step, on GKE and elsewhere" \
      || bad "gcs-gke: KubeJobFailed is not replaced: $(jobfailed_off "$work/vmks-gke.yaml") / $(jobfailed_rule "$work/vmks-gke.yaml")"
    # The chart's KubeContainerWaiting is off everywhere, and the VMRule
    # infrared-kubernetes fires it for a pod that has not ended.
    waiting_off() { yq -N -r 'select(.kind == "ConfigMap" and (.metadata.name | test("sync-job-config$"))) | .data["config.yaml"]' "$1" \
      | yq -r '.rules.common.rules.KubeContainerWaiting.enabled // .rules.rules.KubeContainerWaiting.enabled'; }
    waiting_rule() { yq -N -o json -I0 'select(.kind == "VMRule" and .metadata.name == "infrared-kubernetes") | .spec.groups[0].rules[] | select(.alert == "KubeContainerWaiting")' "$1"; }
    waiting_right() { jq -e '(.expr | contains("unless on (platform, cluster, namespace, pod)") and contains("phase=~\"Failed|Succeeded\"")) and .for == "1h" and .labels.severity == "warning" and (.annotations.description | contains("{{ $labels.pod }}"))' <<<"$(waiting_rule "$1")" >/dev/null; }
    [ "$(waiting_off "$work/vmks-gke.yaml")" = false ] && [ "$(waiting_off "$work/vmks.yaml")" = false ] \
      && waiting_right "$work/vmks-gke.yaml" && waiting_right "$work/vmks.yaml" \
      && ok "gcs-gke: the chart's KubeContainerWaiting is off; infrared-kubernetes fires it for a pod that has not ended, on GKE and elsewhere" \
      || bad "gcs-gke: KubeContainerWaiting is not replaced: $(waiting_off "$work/vmks-gke.yaml") / $(waiting_rule "$work/vmks-gke.yaml")"
    # KubeContainerOOMKilled (workspace TODO 1487): three restarts in a day,
    # the last end OOMKilled, counted so that a move of kube-state-metrics is
    # none (no increase()), one alert for each container name of a namespace,
    # on this install's own series, for an org's route as for the install's.
    oom_rule() { yq -N -o json -I0 'select(.kind == "VMRule" and .metadata.name == "infrared-kubernetes") | .spec.groups[0].rules[] | select(.alert == "KubeContainerOOMKilled")' "$1"; }
    oom_right() { jq -e --arg p "$2" '(.expr | (startswith("max by (namespace, container) (") and contains("min_over_time(kube_pod_container_status_restarts_total{") and contains("[1d]")
        and contains(") >= 3\n") and contains("and on (namespace, pod, container)") and contains("reason=\"OOMKilled\"") and (contains("increase(") | not)
        and ([scan("platform=\"" + $p + "\"")] | length) == 3))
      and (has("for") | not) and .labels == {"severity": "warning"}
      and (.annotations.summary | contains("{{ $labels.namespace }}/{{ $labels.container }}"))
      and (.annotations.description | contains("kube_pod_container_resource_limits") and contains("humanize1024") and contains("{{ else }}"))' <<<"$(oom_rule "$1")" >/dev/null; }
    oom_platform() { yq -r '.vmagent.spec.externalLabels.platform' "$1"; }
    if oom_right "$work/vmks-gke.yaml" "$(oom_platform "$work/vmks-gke-values.yaml")" && oom_right "$work/vmks.yaml" "$(oom_platform "$work/vmks-values.yaml")"; then
      ok "gcs-gke: infrared-kubernetes alerts on a container killed for its memory three times in a day, one alert for each container name of a namespace, on GKE and elsewhere"
    else
      bad "gcs-gke: KubeContainerOOMKilled is missing or wrong: $(oom_rule "$work/vmks-gke.yaml") / $(oom_rule "$work/vmks.yaml")"
    fi
    # The chart's TooManyScrapeErrors is off everywhere, and the VMRule
    # infrared-kubernetes fires it for a target that is still there, was there
    # a quarter of an hour ago and failed most of its reads (workspace TODO
    # 1487): one alert for each job of a namespace, on this install's series.
    scrape_off() { yq -N -r 'select(.kind == "ConfigMap" and (.metadata.name | test("sync-job-config$"))) | .data["config.yaml"]' "$1" \
      | yq -r '.rules.common.rules.TooManyScrapeErrors.enabled // .rules.rules.TooManyScrapeErrors.enabled'; }
    scrape_rule() { yq -N -o json -I0 'select(.kind == "VMRule" and .metadata.name == "infrared-kubernetes") | .spec.groups[0].rules[] | select(.alert == "TooManyScrapeErrors")' "$1"; }
    scrape_right() { jq -e --arg p "$2" '("up{platform=\"" + $p + "\"}") as $up
      | (.expr | gsub("\\s+"; " ")) == "count by (namespace, job) ( avg_over_time(" + $up + "[30m]) < 0.5 and " + $up + " and " + $up + " offset 15m )"
      and (has("for") | not) and .labels == {"severity": "warning"}
      and (.annotations.summary | contains("{{ $labels.job }}")) and (.annotations.description | contains("{{ . | label \"instance\" }}"))' <<<"$(scrape_rule "$1")" >/dev/null; }
    if [ "$(scrape_off "$work/vmks-gke.yaml")" = false ] && [ "$(scrape_off "$work/vmks.yaml")" = false ] \
      && scrape_right "$work/vmks-gke.yaml" "$(oom_platform "$work/vmks-gke-values.yaml")" && scrape_right "$work/vmks.yaml" "$(oom_platform "$work/vmks-values.yaml")"; then
      ok "gcs-gke: the chart's TooManyScrapeErrors is off; infrared-kubernetes fires it for a target still there that failed most of its reads, on GKE and elsewhere"
    else
      bad "gcs-gke: TooManyScrapeErrors is not replaced: $(scrape_off "$work/vmks-gke.yaml") / $(scrape_rule "$work/vmks-gke.yaml")"
    fi
    # The chart's two alerts on Alertmanager's own messages are off everywhere,
    # and infrared-kubernetes fires one for each kind of receiver, which leaves
    # out a message cut off by a reload of the settings (workspace TODO 1487).
    delivery_off() { yq -N -r 'select(.kind == "ConfigMap" and (.metadata.name | test("sync-job-config$"))) | .data["config.yaml"]' "$1" \
      | yq -r '(.rules.rules // .rules.common.rules) as $r | [$r.AlertmanagerFailedToSendAlerts.enabled, $r.AlertmanagerClusterFailedToSendAlerts.enabled] | map(tostring) | join(" ")'; }
    delivery_rule() { yq -N -o json -I0 'select(.kind == "VMRule" and .metadata.name == "infrared-kubernetes") | .spec.groups[0].rules[] | select(.alert == "AlertmanagerFailedToSendAlerts")' "$1"; }
    delivery_right() { jq -e --arg p "$2" '(.expr | gsub("\\s+"; " ")) == "sum by (namespace, integration) (rate(alertmanager_notifications_failed_total{job=~\"vmalertmanager-.*\", reason!=\"contextCanceled\", platform=\"" + $p
        + "\"}[15m])) / sum by (namespace, integration) (rate(alertmanager_notifications_total{job=~\"vmalertmanager-.*\", platform=\"" + $p + "\"}[15m])) > 0.01"
      and .for == "5m" and .labels == {"severity": "warning"} and (.annotations.summary | contains("{{ $labels.integration }}"))
      and (.annotations.description | contains("sum by (reason)") and contains("platform=\\\"" + $p + "\\\"") and contains("{{ . | label \"reason\" }}"))' <<<"$(delivery_rule "$1")" >/dev/null; }
    if [ "$(delivery_off "$work/vmks-gke.yaml")" = "false false" ] && [ "$(delivery_off "$work/vmks.yaml")" = "false false" ] \
      && delivery_right "$work/vmks-gke.yaml" "$(oom_platform "$work/vmks-gke-values.yaml")" && delivery_right "$work/vmks.yaml" "$(oom_platform "$work/vmks-values.yaml")"; then
      ok "gcs-gke: the chart's two alerts on undelivered messages are off; infrared-kubernetes fires one, not for a message that a reload cut off, on GKE and elsewhere"
    else
      bad "gcs-gke: AlertmanagerFailedToSendAlerts is not replaced: $(delivery_off "$work/vmks-gke.yaml") / $(delivery_rule "$work/vmks-gke.yaml")"
    fi
    # Four of the chart's rules wait longer than upstream before firing; the
    # sync job puts spec.for over upstream's for.
    rule_for() { yq -N -r 'select(.kind == "ConfigMap" and (.metadata.name | test("sync-job-config$"))) | .data["config.yaml"]' "$1" \
      | yq -r '[.rules.rules["NodeSystemSaturation", "TooManyRemoteWriteErrors", "TooManyLogs", "ServiceDown"].spec.for] | join(" ")'; }
    [ "$(rule_for "$work/vmks-gke.yaml")" = "30m 30m 45m 15m" ] && [ "$(rule_for "$work/vmks.yaml")" = "30m 30m 45m 15m" ] \
      && ok "gcs-gke: NodeSystemSaturation, TooManyRemoteWriteErrors, TooManyLogs and ServiceDown wait 30m, 30m, 45m and 15m, on GKE and elsewhere" \
      || bad "gcs-gke: the chart rules' for is wrong: $(rule_for "$work/vmks-gke.yaml") / $(rule_for "$work/vmks.yaml")"
  else
    bad "gcs-gke: helm template victoria-metrics-k8s-stack $vmks_version: $(head -c 300 "$work/vmks-gke.err")"
  fi
  # Grafana's sign-in through Infrared (variant oidc): the grafana chart takes
  # the values (its assertNoLeakedSecrets passes, the secret being outside
  # grafana.ini), writes the generic OAuth section into Grafana's ConfigMap,
  # and gives Grafana the client's secret from infrared-oidc-grafana.
  yq '.spec.sources[1].helm.valuesObject' "$oidc_vm" >"$work/vmks-oidc-values.yaml"
  if helm template victoria-metrics-k8s-stack "$work/vmks-chart/victoria-metrics-k8s-stack" -n monitoring \
      -f "$work/vmks-oidc-values.yaml" >"$work/vmks-oidc.yaml" 2>"$work/vmks-oidc.err"; then
    ini="$(yq -N -r 'select(.kind == "ConfigMap" and .metadata.name == "victoria-metrics-k8s-stack-grafana") | .data["grafana.ini"]' "$work/vmks-oidc.yaml")"
    if grep -qx '\[auth.generic_oauth\]' <<<"$ini" && grep -qx "root_url = https://grafana.$gw_domain/" <<<"$ini" \
      && grep -qx "auth_url = https://$gw_host/api/v1/oidc/authorize" <<<"$ini" \
      && grep -qx 'login_maximum_lifetime_duration = 12h' <<<"$ini" && grep -qx 'disable_login_form = true' <<<"$ini" \
      && ! grep -qi 'client_secret' <<<"$ini" && ! grep -q '^\[auth.basic\]' <<<"$ini"; then
      ok "oidc: the grafana chart writes the generic OAuth section into Grafana's ConfigMap, the login form off and basic auth as it was, and no secret"
    else
      bad "oidc: Grafana's grafana.ini from the chart lacks the generic OAuth section or the login form's switch, changes basic auth, or holds a secret"
    fi
    [ "$(yq -N -o json -I0 'select(.kind == "Deployment" and .metadata.name == "victoria-metrics-k8s-stack-grafana")
        | .spec.template.spec.containers[] | select(.name == "grafana") | .env[] | select(.name == "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET") | .valueFrom' \
        "$work/vmks-oidc.yaml")" = '{"secretKeyRef":{"key":"client-secret","name":"infrared-oidc-grafana"}}' ] \
      && ok "oidc: the grafana chart gives Grafana the client's secret from infrared-oidc-grafana" \
      || bad "oidc: Grafana's container lacks GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET from infrared-oidc-grafana"
  else
    bad "oidc: helm template victoria-metrics-k8s-stack $vmks_version: $(head -c 300 "$work/vmks-oidc.err")"
  fi
  # Install telemetry (ADR 0069, variant telemetry-metrics) through the chart's
  # tpl: vmagent gets VMSingle's write and the plane's, with the token;
  # Alertmanager mounts the operator's token and its config Secret holds the
  # root route; VMSingle gets the caps beside the chart's own argument; the
  # platform rules' label templates survive.
  yq '.spec.sources[1].helm.valuesObject' "$tele_stack" >"$work/vmks-plane-values.yaml"
  if helm template victoria-metrics-k8s-stack "$work/vmks-chart/victoria-metrics-k8s-stack" -n monitoring \
      -f "$work/vmks-plane-values.yaml" >"$work/vmks-plane.yaml" 2>"$work/vmks-plane.err"; then
    [ "$(yq -N -o json -I0 'select(.kind == "VMAgent") | .spec.remoteWrite' "$work/vmks-plane.yaml" \
        | jq -r '[.[] | .url + (if .bearerTokenSecret then " token=" + .bearerTokenSecret.name + "/" + .bearerTokenSecret.key + " buffer=" + .maxDiskUsage + " queues=" + (.queues | tostring) + " relabels=" + (.inlineUrlRelabelConfig | length | tostring) else "" end)] | sort | join(" ")')" \
        = "http://vmsingle-victoria-metrics-k8s-stack.monitoring.svc.cluster.local.:8428/api/v1/write https://infrared.example.com/api/v1/telemetry/write token=telemetry-token/token buffer=800MiB queues=1 relabels=9" ] \
      && [ "$(yq -N -r 'select(.kind == "VMAgent") | .spec.externalLabels | .cluster + "," + .platform' "$work/vmks-plane.yaml")" = demo-te,demo-mac ] \
      && [ "$(yq -N -o json -I0 'select(.kind == "VMAgent") | .spec.remoteWriteSettings' "$work/vmks-plane.yaml" | jq -c -S .)" = '{"flushInterval":"15s","queues":4,"showURL":true}' ] \
      && ok "telemetry-metrics: the monitoring chart gives vmagent VMSingle's write and the plane's, with the token, the buffer, its one queue and the relabeling, as platform demo-mac, the URLs shown and a write every 15 s" \
      || bad "telemetry-metrics: the monitoring chart's VMAgent lacks the plane's write beside VMSingle's: $(yq -N -o json -I0 'select(.kind == "VMAgent") | .spec.remoteWrite' "$work/vmks-plane.yaml")"
    am_cfg="$(yq -N -r 'select(.kind == "Secret" and .metadata.name == "vmalertmanager-victoria-metrics-k8s-stack") | .stringData["alertmanager.yaml"]' "$work/vmks-plane.yaml")"
    [ "$(yq -r '.route.receiver + " " + .receivers[0].webhook_configs[0].url + " " + .receivers[0].webhook_configs[0].http_config.authorization.credentials_file + " " + (.receivers | length | tostring)' <<<"$am_cfg")" \
        = "infrared-platform http://infrared-api.infrared.svc:8080/v1/webhooks/alertmanager/_platform /etc/vm/secrets/infrared-alert-webhook/token 2" ] \
      && [ "$(yq -o json -I0 '[.route.routes[] | .receiver + " " + (.matchers | join(","))]' <<<"$am_cfg")" \
        = '["none alertname=~\"Watchdog|InfoInhibitor\"","none severity=~\"info|none\",infrared_product=\"\"","none alertname=~\"KubeContainerWaiting|KubePodNotReady\",namespace=~\"builds|builds-.*\"","none alertname=\"KubePersistentVolumeFillingUp\",namespace=~\"builds|builds-.*|infrared-builds\",persistentvolumeclaim=~\".+-cache\"","none alertname=\"ScrapePoolHasNoTargets\",scrape_job=~\"(serviceScrape|podScrape)/[^/]+/scrape-proof/.*\"","none alertname=\"ScrapePoolHasNoTargets\",scrape_job=~\"nodeScrape/monitoring/victoria-metrics-k8s-stack-cadvisor-spot|serviceScrape/monitoring/zone-apps/.*\"","infrared-platform namespace=~\"ir-org-.+\",infrared_product=\"\""]' ] \
      && [ "$(yq -r '.inhibit_rules | length' <<<"$am_cfg")" = 3 ] \
      && [ "$(yq -o json -I0 '.receivers[1]' <<<"$am_cfg")" = '{"name":"none"}' ] \
      && [ "$(yq -N -r 'select(.kind == "VMAlertmanager") | (.spec.secrets | join(",")) + " " + .spec.configSecret' "$work/vmks-plane.yaml")" = "infrared-alert-webhook vmalertmanager-victoria-metrics-k8s-stack" ] \
      && ok "telemetry-metrics: the monitoring chart writes the root route into Alertmanager's config Secret, and mounts the operator's token" \
      || bad "telemetry-metrics: Alertmanager's config from the chart lacks the platform receiver, or the token's Secret is not mounted"
    [ "$(yq -N -o json -I0 'select(.kind == "VMSingle") | .spec.extraArgs' "$work/vmks-plane.yaml" \
        | jq -r '[.maxLabelsPerTimeseries, .["storage.maxHourlySeries"], .["storage.maxDailySeries"], ((.["vmalert.proxyURL"] | length) > 0 | tostring)] | join(" ")')" = "40 2000000 5000000 true" ] \
      && ok "telemetry-metrics: VMSingle gets the caps beside the chart's own vmalert argument" \
      || bad "telemetry-metrics: VMSingle's caps are lost or replace the chart's own argument after tpl"
    # Fifteen summaries name a label (the operation the API fails on the
    # forge's answers, a reconcile's controller, the four
    # conformance alerts' template, the writes' URL, the object store's disk
    # that is low, a late certificate's issuer, the org whose model key or
    # federated access Anthropic refuses, the org whose audits failed and
    # the one whose workflows stopped themselves, the kind of Gitea setting set
    # back again and again, the org of a managed workstation that waits for a
    # person and of a home that is not saved) and nine descriptions
    # (the reconcile's controller, the four conformance alerts' suite, the copy
    # of Grype's database's repository, the refused model key's org, the
    # namespace of those two orgs), each as vmalert reads it, the escape gone.
    # Only the copy's
    # two actions, Slack's text, hold backticks: their commands, as Slack's
    # code, with no escape left.
    [ "$(yq -N -o json -I0 'select(.kind == "VMRule" and .metadata.name == "infrared-platform") | .spec.groups[0].rules' "$work/vmks-plane.yaml" \
        | jq -r '[([.[].annotations.summary | select(contains("{{ $labels."))] | length),
            ([.[].annotations.description // empty | select(contains("{{ $labels."))] | length),
            ([.[] | (.annotations // {}) | del(.action) | .[] | select(contains("`"))] | length),
            ([.[].annotations.action // empty | select(contains("{{ `") or contains("` }}"))] | length),
            ([.[].annotations.action // empty | select(contains("`kubectl "))] | length)] | map(tostring) | join(" ")')" = "15 9 0 0 2" ] \
      && ok "telemetry-metrics: the platform rules' label templates survive the chart's tpl" \
      || bad "telemetry-metrics: the platform rules' label templates are wrong after tpl"
  else
    bad "telemetry-metrics: helm template victoria-metrics-k8s-stack $vmks_version: $(head -c 300 "$work/vmks-plane.err")"
  fi
  # The metrics' door through the chart (variants door-gke, door-oidc, and
  # enforced on GKE with node-exporter behind its proxy): one VMAuth without
  # the chart's anonymous route; Grafana's datasources at the door alone; the
  # sync-job's config and vmalert's spec (the dashboards' uid, the alert
  # source) as without the door; the users and the policies through tpl;
  # Grafana's password beside its sign-in secret; vmagent's Role and binding;
  # node-exporter on the loopback behind the proxy by digest, scraped over HTTPS.
  door_gke "$work/enforced-ne-gke" "${enforced_flags[@]}" -node-exporter-auth
  door_chart_ok=true
  for v in door-gke-base:demo-gk door-gke:demo-gk door-oidc:demo-oi enforced-ne-gke:demo-gk; do
    yq '.spec.sources[1].helm.valuesObject' "$work/${v%%:*}/registry/clusters/${v#*:}/components/victoria-metrics-k8s-stack.yaml" >"$work/vmks-${v%%:*}-values.yaml"
    if ! helm template victoria-metrics-k8s-stack "$work/vmks-chart/victoria-metrics-k8s-stack" -n monitoring \
        -f "$work/vmks-${v%%:*}-values.yaml" >"$work/vmks-${v%%:*}.yaml" 2>"$work/vmks-${v%%:*}.err"; then
      bad "metrics' door (${v%%:*}): helm template victoria-metrics-k8s-stack $vmks_version: $(head -c 300 "$work/vmks-${v%%:*}.err")"
      door_chart_ok=false
    fi
  done
  if [ "$door_chart_ok" = true ]; then
    dc="$work/vmks-door-gke.yaml" db="$work/vmks-door-gke-base.yaml"
    [ "$(one_doc "$dc" VMAuth victoria-metrics-k8s-stack | yq -o json -I0 '[(.spec | has("unauthorizedUserAccessSpec")), .spec.userSelector.matchLabels, .spec.internalListenPort]')" \
        = '[false,{"infrared.darkshift.io/metrics-user":"true"},"8426"]' ] \
      && [ "$(yq -N -r 'select(.kind == "VMAuth") | .metadata.name' "$dc")" = victoria-metrics-k8s-stack ] \
      && ok "metrics' door: the chart makes one VMAuth with no anonymous route, selecting its users by label" \
      || bad "metrics' door: the chart's VMAuth is $(one_doc "$dc" VMAuth victoria-metrics-k8s-stack | yq -o json -I0 '.spec')"
    door_ds="$(yq -N -r 'select(.kind == "ConfigMap" and .metadata.name == "victoria-metrics-k8s-stack-grafana-ds") | .data["datasource.yaml"]' "$dc" \
      | yq -o json -I0 '[.datasources[] | .uid + " " + .url + " " + .basicAuthUser + " " + .secureJsonData.basicAuthPassword]')"
    [ "$door_ds" = "[\"VictoriaMetrics $door_url grafana \$VMAUTH_GRAFANA_PASSWORD\",\"Alertmanager $door_url grafana \$VMAUTH_GRAFANA_PASSWORD\"]" ] \
      && ok "metrics' door: the chart provisions Grafana's two datasources at the door, and no other" \
      || bad "metrics' door: the chart provisions Grafana's datasources $door_ds"
    same_obj() { [ "$(yq -N -o json -I0 "$1" "$db")" = "$(yq -N -o json -I0 "$1" "$dc")" ] && [ -n "$(yq -N -o json -I0 "$1" "$dc")" ]; }
    same_obj 'select(.kind == "ConfigMap" and .metadata.name == "victoria-metrics-k8s-stack-sync-job-config")' && same_obj 'select(.kind == "VMAlert") | .spec' \
      && ok "metrics' door: the dashboards' datasource uid and vmalert's alert source are as without the door" \
      || bad "metrics' door: the sync-job's config or vmalert's spec changed with the door"
    [ "$(yq -N -r 'select(.kind == "VMUser") | .metadata.name' "$dc" | sort | tr '\n' ' ')" = "grafana infrared-api infrared-operator " ] \
      && [ "$(yq -N -r 'select(.kind == "NetworkPolicy") | .metadata.name' "$dc" | sort | tr '\n' ' ')" = "infrared-fence metrics-door " ] \
      && [ "$(yq -N -r 'select(.kind == "NetworkPolicy") | .metadata.name' "$work/vmks-enforced-ne-gke.yaml" | wc -l | tr -d ' ')" = 8 ] \
      && ok "metrics' door: the users and the policies come through the chart's tpl" \
      || bad "metrics' door: the users or the policies are lost in the chart's tpl"
    [ "$(one_doc "$work/vmks-door-oidc.yaml" Deployment victoria-metrics-k8s-stack-grafana | yq -o json -I0 '[.spec.template.spec.containers[] | select(.name == "grafana") | .env[] | select(.name == "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET" or .name == "VMAUTH_GRAFANA_PASSWORD") | .name + "=" + .valueFrom.secretKeyRef.name + "/" + .valueFrom.secretKeyRef.key]')" \
        = '["GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET=infrared-oidc-grafana/client-secret","VMAUTH_GRAFANA_PASSWORD=vmuser-grafana/password"]' ] \
      && ok "metrics' door: the chart gives Grafana its door password beside its sign-in secret" \
      || bad "metrics' door: Grafana's container lacks VMAUTH_GRAFANA_PASSWORD from vmuser-grafana beside its sign-in secret"
    de="$work/vmks-enforced-ne-gke.yaml"
    [ "$(yq -N -o json -I0 'select(.kind == "Role" and .metadata.name == "vmagent-victoria-metrics-k8s-stack") | .rules' "$de")" \
        = '[{"apiGroups":[""],"resourceNames":["victoria-metrics-k8s-stack-prometheus-node-exporter"],"resources":["services/victoria-metrics-k8s-stack-prometheus-node-exporter"],"verbs":["get"]}]' ] \
      && [ "$(one_doc "$de" RoleBinding vmagent-victoria-metrics-k8s-stack | yq -o json -I0 '[.roleRef.name, .subjects[0].name]')" \
        = '["vmagent-victoria-metrics-k8s-stack","vmagent-victoria-metrics-k8s-stack"]' ] \
      && ok "node-exporter behind its proxy: the chart binds vmagent's ServiceAccount to the Role that gets the Service's subresource" \
      || bad "node-exporter behind its proxy: vmagent's Role or binding from the chart is wrong"
    ne_pod='select(.kind == "DaemonSet" and .metadata.name == "victoria-metrics-k8s-stack-prometheus-node-exporter") | .spec.template.spec'
    [ "$(yq -N -r "$ne_pod | .containers[] | select(.name == \"kube-rbac-proxy\") | .image" "$de" | grep -cE '^quay\.io/brancz/kube-rbac-proxy:v[0-9.]+@sha256:[0-9a-f]{64}$')" = 1 ] \
      && [ "$(yq -N -r "$ne_pod | .containers[] | select(.name == \"kube-rbac-proxy\") | .args[0]" "$de")" = "--secure-listen-address=:9100" ] \
      && [ "$(yq -N -r "$ne_pod | .containers[] | select(.name == \"node-exporter\") | (.env[] | select(.name == \"HOST_IP\") | .value)" "$de")" = 127.0.0.1 ] \
      && [ "$(one_doc "$de" VMServiceScrape victoria-metrics-k8s-stack-prometheus-node-exporter | yq -o json -I0 '.spec.endpoints[0] | [.scheme, .bearerTokenFile, .tlsConfig.insecureSkipVerify]')" \
        = '["https","/var/run/secrets/kubernetes.io/serviceaccount/token",true]' ] \
      && ok "node-exporter behind its proxy: node-exporter on the loopback, the proxy by digest on 9100, scraped over HTTPS with a token" \
      || bad "node-exporter behind its proxy: the chart's DaemonSet or scrape is wrong"
  fi
  # Slack through the chart (variant alerts-slack-gw; README "Slack"): the
  # VMAlertmanager reads infrared-slack.tmpl from the chart's ConfigMap of extra
  # templates beside monzo.tmpl, its text as in the values, and mounts the
  # webhook's Secret, optional, with spec.secrets as before; Alertmanager's
  # config, which the chart writes as it is, holds the receiver slack; the
  # ExternalSecret comes through tpl. The copy of Grype's database's rules come
  # through tpl as vmalert's own templates, no Helm escape left, on the gateway
  # and on Google Cloud (gcs-gke), and only there is the cost at Cloud NAT's price.
  yq '.spec.sources[1].helm.valuesObject' "$work/alerts-slack-gw/registry/clusters/demo-gw/components/victoria-metrics-k8s-stack.yaml" >"$work/vmks-slack-values.yaml"
  if helm template victoria-metrics-k8s-stack "$work/vmks-chart/victoria-metrics-k8s-stack" -n monitoring \
      -f "$work/vmks-slack-values.yaml" >"$work/vmks-slack.yaml" 2>"$work/vmks-slack.err"; then
    vs="$work/vmks-slack.yaml"
    slack_am="$(yq -N -r 'select(.kind == "Secret" and .metadata.name == "vmalertmanager-victoria-metrics-k8s-stack") | .stringData["alertmanager.yaml"]' "$vs")"
    want_slack_am='["/etc/vm/secrets/infrared-alerts-slack/url","{{ template \"infrared.slack.title\" . }}","Infrared on demo-gw | {{ .CommonLabels.alertname }}"]'
    if [ "$(one_doc "$vs" VMAlertmanager victoria-metrics-k8s-stack | yq -o json -I0 '.spec | [.templates, .secrets, .volumes, .volumeMounts]')" \
        = '[[{"key":"monzo.tmpl","name":"vmalertmanager-victoria-metrics-k8s-stack-monzo-tpl"},{"key":"infrared-slack.tmpl","name":"vmalertmanager-victoria-metrics-k8s-stack-extra-tpl"}],["infrared-alert-webhook"],[{"name":"infrared-alerts-slack","secret":{"optional":true,"secretName":"infrared-alerts-slack"}}],[{"mountPath":"/etc/vm/secrets/infrared-alerts-slack","name":"infrared-alerts-slack","readOnly":true}]]' ] \
      && [ "$(yq -N -r 'select(.kind == "ConfigMap" and .metadata.name == "vmalertmanager-victoria-metrics-k8s-stack-extra-tpl") | .data["infrared-slack.tmpl"]' "$vs")" = "$slack_tmpl" ] \
      && [ "$(yq -o json -I0 '[.receivers[] | select(.name == "slack") | .slack_configs[0] | (.api_url_file, .title, .footer)]' <<<"$slack_am")" = "$want_slack_am" ] \
      && [ "$(one_doc "$vs" ExternalSecret infrared-alerts-slack | yq -o json -I0 '[.metadata.namespace, .spec.data]')" \
        = '["monitoring",[{"remoteRef":{"key":"infrared-platform-tokens","property":"alerts-slack-webhook"},"secretKey":"url"}]]' ]; then
      ok "Slack through the chart: the VMAlertmanager reads infrared-slack.tmpl beside monzo.tmpl and mounts the webhook's Secret, optional; Alertmanager's config holds the receiver slack; the ExternalSecret comes through"
    else
      bad "Slack through the chart: the VMAlertmanager, its template, Alertmanager's config or the ExternalSecret is wrong: $(one_doc "$vs" VMAlertmanager victoria-metrics-k8s-stack | yq -o json -I0 '.spec | [.templates, .volumes]')"
    fi
  else
    bad "Slack: helm template victoria-metrics-k8s-stack $vmks_version: $(head -c 300 "$work/vmks-slack.err")"
  fi
  for v in vmks:false vmks-gke:true; do
    grype_tpl="$(yq ea -N -o json -I0 '[select(.kind == "VMRule" and .metadata.name == "infrared-platform") | .spec.groups[0].rules[] | select(.alert | test("^InfraredGrypeCopy"))]' "$work/${v%%:*}.yaml")"
    if [ "$(jq -r '[.[].alert] | join(" ")' <<<"$grype_tpl")" = "InfraredGrypeCopyStale InfraredGrypeCopyMissing" ] \
      && jq -e 'all(.[]; [.annotations[]] | all(contains("{{ `") or contains("` }}") | not))' <<<"$grype_tpl" >/dev/null \
      && jq -e '.[0].annotations.summary | contains("is {{ printf \"%.0f\" $value }} hours old")' <<<"$grype_tpl" >/dev/null \
      && jq -e 'all(.[]; (.annotations.since | startswith("{{ with query \"max(")) and (.annotations.cost | startswith("{{ with query \"sum(increase(")))' <<<"$grype_tpl" >/dev/null \
      && jq -e --argjson gcp "${v#*:}" 'all(.[]; (.annotations.cost | contains("Cloud NAT")) == $gcp)' <<<"$grype_tpl" >/dev/null; then
      ok "${v%%:*}: the copy of Grype's database's rules come through the chart's tpl as vmalert's templates$([ "${v#*:}" = true ] && echo ", the cost at Cloud NAT's price")"
    else
      bad "${v%%:*}: the copy of Grype's database's rules are wrong after tpl: $grype_tpl"
    fi
  done
else
  echo "skip: victoria-metrics-k8s-stack $vmks_version could not be fetched; its render is not checked"
fi

if [ "$fail" -ne 0 ]; then echo "verify: FAILED" >&2; exit 1; fi
echo "verify: all checks passed"
