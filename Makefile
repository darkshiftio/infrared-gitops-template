CLUSTER ?= demo
FLAVOR  ?= k3s
REGION  ?= us-east-1
OUT     ?= out
# BUILD_REGISTRY: the registry prefix product images are built into (defaults to
# $INFRARED_BUILD_REGISTRY); empty leaves the builds component out. E.g.
# make render BUILD_REGISTRY=123456789012.dkr.ecr.us-east-1.amazonaws.com/acme
BUILD_REGISTRY ?= $(INFRARED_BUILD_REGISTRY)
# EDGE: "" or traefik (as before), or gateway; PLATFORM_DOMAIN and INFRARED_HOST
# are the names a gateway edge serves. E.g.
# make render EDGE=gateway PLATFORM_DOMAIN=preprod.example.com INFRARED_HOST=infrared.preprod.example.com
EDGE            ?=
PLATFORM_DOMAIN ?=
INFRARED_HOST   ?=
# DOMAIN_TOKEN_KEY: with EDGE=gateway and a PLATFORM_DOMAIN in another
# Cloudflare zone than INFRARED_HOST, the key of infrared-platform-tokens that
# holds that zone's own token (infrared-docs-internal ADR 0063). E.g.
# make render EDGE=gateway PLATFORM_DOMAIN=darkshift.cloud INFRARED_HOST=saas1.darkshift.io \
#   DOMAIN_TOKEN_KEY=cloudflare-domain-api-token
DOMAIN_TOKEN_KEY ?=
# TUNNEL_ID: with EDGE=gateway, the UUID of the Cloudflare Tunnel the edge is
# reached through (infrared-docs-internal ADR 0064): cloudflared in the
# cluster, no host ports, no external-dns or origin issuer; and
# TUNNEL_CREDENTIALS_KEY, the key of infrared-platform-tokens that holds its
# credentials file. E.g.
# make render EDGE=gateway PLATFORM_DOMAIN=darkshift.cloud INFRARED_HOST=saas2.darkshift.io \
#   TUNNEL_ID=6ff42ae2-765d-4adf-8112-31c55c1551ef
TUNNEL_ID              ?=
TUNNEL_CREDENTIALS_KEY ?= cloudflare-tunnel-credentials
# EDGE_PROOF_SECRET: with EDGE=gateway and an INFRARED_HOST, the Secret whose
# key credential the edge stamps on every request for Infrared's API (as
# INFRARED_EDGE_PROOF_SECRET; workspace TODO 473, F4). E.g.
# make render EDGE=gateway INFRARED_HOST=infrared.example.com EDGE_PROOF_SECRET=infrared-edge-proof
EDGE_PROOF_SECRET ?=
# VISITOR_LIMIT: with EDGE=gateway, how often one visitor may ask at the edge (as
# INFRARED_EDGE_VISITOR_LIMIT hands it), as JSON. E.g.
# make render EDGE=gateway INFRARED_HOST=infrared.example.com \
#   VISITOR_LIMIT='{"Header": "CF-Connecting-IP", "Infrared": 600, "Zones": 1200}'
VISITOR_LIMIT ?=
# PRIVATE_EDGE: true, with EDGE=gateway, keeps the edge inside the cluster
# alone (the Installation's spec.privateEdge, infrared-docs-internal ADR 0100):
# the tunnel's Envoy and certificate authority with no tunnel, no cloudflared,
# no external-dns and no origin issuer. E.g.
# make render EDGE=gateway PLATFORM_DOMAIN=conformance.example.com \
#   INFRARED_HOST=conf-irgke-1127-1600.conformance.example.com PRIVATE_EDGE=true
PRIVATE_EDGE ?= false
# STORES: true renders CloudNativePG, one Postgres Cluster and SeaweedFS; BACKUP
# (JSON, as INFRARED_BACKUP) copies them to a bucket outside the cluster;
# DISABLED (a JSON array, as INFRARED_DISABLED_COMPONENTS) leaves components out.
# CLOUD is "", aws or linode. E.g.
# make render STORES=true CLOUD=linode DISABLED='["infisical"]' \
#   BACKUP='{"bucket": "acme-backups", "endpoint": "https://us-east-1.linodeobjects.com", "region": "us-east-1"}'
STORES   ?= false
# STORES_SINGLE_NODE: true, with STORES=true, runs SeaweedFS on the cluster's
# one node, every file written once (as INFRARED_STORES_SINGLE_NODE). E.g.
# make render STORES=true STORES_SINGLE_NODE=true
STORES_SINGLE_NODE ?= false
# OBJECT_STORE (JSON): with STORES=true, the stores' objects in two buckets on
# Google Cloud Storage instead of SeaweedFS (as INFRARED_OBJECT_STORE_PROVIDER
# and INFRARED_OBJECT_STORE_BUCKET_*). E.g.
# make render STORES=true REGISTRY=10.43.0.50:5000 \
#   OBJECT_STORE='{"provider": "gcs", "registry": "acme-registry", "media": "acme-media"}'
OBJECT_STORE ?=
# TENANT_STORES: true renders the tenants' store, a Postgres apart from the
# platform's own for the databases zones ask for: on this cluster with
# STORES=true, and on each workload cluster with an edge of its own (as
# INFRARED_TENANT_STORES, infrared-docs-internal ADR 0120). E.g.
# make render STORES=true TENANT_STORES=true
TENANT_STORES ?= false
# VALKEY: true renders Valkey, Infrared's API's shared cache, in the namespace
# infrared-cache, fenced to the API's pods, with no persistence (as
# INFRARED_CACHE_VALKEY, infrared-docs-internal ADR 0122). E.g.
# make render VALKEY=true
VALKEY ?= false
# ALERTS_SLACK: true sends the install's own alerts labelled infrared_slack, the
# copy of Grype's database's, to Slack too, through the incoming webhook in
# the platform's tokens (as INFRARED_ALERTS_SLACK, workspace TODO 1117). E.g.
# make render ALERTS_SLACK=true
ALERTS_SLACK ?= false
BACKUP   ?=
DISABLED ?=
CLOUD    ?=
# FORGE: "" (GitHub, as before) or gitea, with FORGE_URL, the forge's root as the
# cluster reaches it. E.g.
# make render FORGE=gitea FORGE_URL=http://gitea-http.infrared.svc.cluster.local:3000
FORGE     ?=
FORGE_URL ?=
# REGISTRY: the address of the registry inside the cluster, <IPv4>:<port> (as
# INFRARED_REGISTRY); with STORES=true the template runs Zot there, and builds
# push their builder to it. E.g.
# make render STORES=true REGISTRY=10.43.0.50:5000 BUILD_REGISTRY=10.43.0.50:5000
REGISTRY ?=
# SUBSTRATE_CAPABLE: the operator's preflight; true, with STORES=true and a
# REGISTRY, runs Agent Substrate. E.g.
# make render STORES=true REGISTRY=10.43.0.50:5000 SUBSTRATE_CAPABLE=true PULL_SECRET=ghcr-pull
SUBSTRATE_CAPABLE ?= false
# PULL_SECRET: the install's image pull Secret in the infrared namespace, which
# Substrate's namespaces copy; empty for none.
PULL_SECRET ?=
# SUBSTRATE_REGISTRY: where Substrate's images come from (empty: ghcr); and
# REGISTRY_TOKEN (JSON, as INFRARED_REGISTRY_TOKEN): the pull secret is a Google
# access token the chart rewrites every 30 minutes. E.g.
# make render STORES=true REGISTRY=10.43.0.50:5000 SUBSTRATE_CAPABLE=true PULL_SECRET=registry-token \
#   SUBSTRATE_REGISTRY=us-central1-docker.pkg.dev/darkshift-preprod/infrared/substrate \
#   REGISTRY_TOKEN='{"gcpServiceAccount": "registry-reader@darkshift-preprod.iam.gserviceaccount.com", "registry": "us-central1-docker.pkg.dev"}'
SUBSTRATE_REGISTRY ?=
REGISTRY_TOKEN     ?=
# OIDC: true, with GRAFANA_URL (Grafana's address in a browser) and INFRARED_HOST,
# signs people in to Grafana through Infrared (as INFRARED_OIDC and
# INFRARED_OIDC_GRAFANA_URL; infrared-docs-internal ADR 0053), and with
# ARGOCD_URL (Argo CD's address in a browser) to Argo CD (as
# INFRARED_OIDC_ARGOCD_URL; workspace TODO 364). E.g.
# make render OIDC=true GRAFANA_URL=https://grafana.example.com INFRARED_HOST=infrared.example.com
# make render OIDC=true ARGOCD_URL=https://argocd.example.com INFRARED_HOST=infrared.example.com
OIDC        ?= false
GRAFANA_URL ?=
ARGOCD_URL  ?=
# NETWORK_POLICIES: true renders the network fence (as INFRARED_NETWORK_POLICIES;
# infrared-docs-internal ADR 0066 D1), every platform namespace's ingress policy.
NETWORK_POLICIES ?= false
# REGISTRY_PULLS: true renders the registry reading for no one without a login
# (as INFRARED_REGISTRY_PULLS); STORES_SECURITY: true renders SeaweedFS under its
# own security (as INFRARED_STORES_SECURITY). infrared-docs-internal ADR 0066 D3.
REGISTRY_PULLS  ?= false
STORES_SECURITY ?= false
# The rest of the tenancy, which the operator does and the infrared Application
# carries (infrared-docs-internal ADR 0066 D4, D5, D6, D10): TENANT_PODS and
# TENANT_QUOTAS are the chart's tenancy.tenantPods and tenancy.quotas as one line
# of JSON with "enabled":true (as INFRARED_TENANT_PODS and INFRARED_TENANT_QUOTAS),
# empty for none; the three switches as INFRARED_ADMISSION_POLICIES,
# INFRARED_DENY_LOGGING and INFRARED_ARGOCD_RESTRICT_DEFAULT_PROJECT; and
# ARGOCD_ORG_CLUSTER_MEMORY as INFRARED_ARGOCD_ORG_CLUSTER_MEMORY, a quantity
# such as 4Gi, empty for one application controller.
TENANT_PODS                     ?=
TENANT_QUOTAS                   ?=
ADMISSION_POLICIES              ?= false
DENY_LOGGING                    ?= false
ARGOCD_RESTRICT_DEFAULT_PROJECT ?= false
ARGOCD_ORG_CLUSTER_MEMORY       ?=
# The caps (workspace TODO 473), which the operator keeps and the infrared
# Application carries: BUILD_CAPS and TENANT_STORAGE are the chart's
# tenancy.buildCaps and tenancy.tenantStorage as one line of JSON with
# "enabled":true (as INFRARED_BUILD_CAPS and INFRARED_TENANT_STORAGE), empty
# for none.
BUILD_CAPS     ?=
TENANT_STORAGE ?=
# METRICS_STORAGE: the size of the install's own metrics store, VMSingle's claim
# or on k3s with the stores its emptyDir (as INFRARED_METRICS_STORAGE,
# infrared-docs-internal ADR 0075); empty is 10Gi. E.g.
# make render CLOUD=gcp METRICS_STORAGE=40Gi
METRICS_STORAGE ?=
# MEDIA_STORE: "" (the chart's volume, as before), both or objectStore: the API's
# videos and pictures in SeaweedFS's bucket media, with its identities, the
# fence's door for the API and media in the copies (as INFRARED_MEDIA_STORE,
# infrared-docs-internal ADR 0087). E.g.
# make render STORES=true MEDIA_STORE=both
MEDIA_STORE ?=
# STORES_ORG_LAYOUT: true renders the registry in the stores' org layout (the
# Installation's status.storage.layout org): Zot at the bucket's root, the
# platform's repositories under platform/images/, and Substrate's test actors
# counter-v2 and sandbox-v2; REGISTRY_PAUSED: true stops Zot while a migration
# between the layouts moves its files (as the operator's StoresOrgLayout and
# RegistryPaused; infrared-docs-internal ADR 0087 D2, D7). E.g.
# make render STORES=true REGISTRY=10.43.0.50:5000 STORES_ORG_LAYOUT=true
STORES_ORG_LAYOUT ?= false
REGISTRY_PAUSED   ?= false
# STORE_PATHS: true renders the stores' applier, the CronJob
# stores/seaweedfs-paths, which applies the operator's path rules
# (INFRARED_STORES_POLICIES); STORES_MIGRATION: true renders it while a
# migration between the stores' layouts runs, its schedule suspended (as the
# operator's StorePaths and StoresMigration; ADR 0087 D7, D10). E.g.
# make render STORES=true STORE_PATHS=true
STORE_PATHS      ?= false
STORES_MIGRATION ?= false

.PHONY: render verify test vendor-argocd vendor-kpack clean

## render: render template/ into $(OUT)/ (make render CLUSTER=demo FLAVOR=k3s)
render:
	rm -rf $(OUT)
	go run ./hack/render -template template -out $(OUT) -cluster $(CLUSTER) -flavor $(FLAVOR) -region $(REGION) -build-registry "$(BUILD_REGISTRY)" \
		-edge "$(EDGE)" -platform-domain "$(PLATFORM_DOMAIN)" -infrared-host "$(INFRARED_HOST)" -domain-token-key "$(DOMAIN_TOKEN_KEY)" \
		-tunnel-id "$(TUNNEL_ID)" -tunnel-credentials-key "$(TUNNEL_CREDENTIALS_KEY)" -edge-proof-secret "$(EDGE_PROOF_SECRET)" \
		-private-edge=$(PRIVATE_EDGE) -visitor-limit '$(VISITOR_LIMIT)' \
		-stores=$(STORES) -stores-single-node=$(STORES_SINGLE_NODE) -object-store '$(OBJECT_STORE)' -tenant-stores=$(TENANT_STORES) -valkey=$(VALKEY) -alerts-slack=$(ALERTS_SLACK) -backup '$(BACKUP)' -disabled '$(DISABLED)' -cloud "$(CLOUD)" \
		-forge "$(FORGE)" -forge-url "$(FORGE_URL)" -registry "$(REGISTRY)" \
		-substrate-capable=$(SUBSTRATE_CAPABLE) -pull-secret "$(PULL_SECRET)" \
		-substrate-registry "$(SUBSTRATE_REGISTRY)" -registry-token '$(REGISTRY_TOKEN)' \
		-oidc=$(OIDC) -grafana-url "$(GRAFANA_URL)" -argocd-url "$(ARGOCD_URL)" -network-policies=$(NETWORK_POLICIES) \
		-registry-pulls=$(REGISTRY_PULLS) -stores-security=$(STORES_SECURITY) \
		-tenant-pods '$(TENANT_PODS)' -tenant-quotas '$(TENANT_QUOTAS)' \
		-admission-policies=$(ADMISSION_POLICIES) -deny-logging=$(DENY_LOGGING) \
		-argocd-restrict-default-project=$(ARGOCD_RESTRICT_DEFAULT_PROJECT) -argocd-org-cluster-memory "$(ARGOCD_ORG_CLUSTER_MEMORY)" \
		-build-caps '$(BUILD_CAPS)' -tenant-storage '$(TENANT_STORAGE)' -metrics-storage "$(METRICS_STORAGE)" \
		-media-store "$(MEDIA_STORE)" -stores-org-layout=$(STORES_ORG_LAYOUT) -registry-paused=$(REGISTRY_PAUSED) \
		-store-paths=$(STORE_PATHS) -stores-migration=$(STORES_MIGRATION)

## verify: the gate CI runs
verify:
	scripts/verify.sh

test:
	go test ./...

vendor-argocd:
	scripts/vendor-argocd.sh

vendor-kpack:
	scripts/vendor-kpack.sh

clean:
	rm -rf $(OUT)
