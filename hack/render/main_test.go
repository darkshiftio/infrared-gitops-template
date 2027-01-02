package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
)

func TestOutputPath(t *testing.T) {
	cases := map[string]string{
		"registry/clusters/__cluster__/registry.yaml.tmpl": "registry/clusters/demo/registry.yaml",
		"components/argocd/install.yaml":                   "components/argocd/install.yaml",
		"a/__cluster__x/b.tmpl":                            "a/__cluster__x/b",
	}
	for in, want := range cases {
		if got := OutputPath(in, "demo"); got != want {
			t.Errorf("OutputPath(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestRender(t *testing.T) {
	src := t.TempDir()
	out := filepath.Join(t.TempDir(), "out")
	write := func(rel, s string) {
		p := filepath.Join(src, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(s), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("x/__cluster__/a.yaml.tmpl", "name: [[ .ClusterName ]]\nhelm: {{ .Values.x }}\n")
	write("x/verbatim.yaml", "raw: [[ .ClusterName ]]\n")
	d := Data{ClusterName: "c1", ClusterFlavor: "k3s"}
	n, err := Render(src, out, d)
	if err != nil || n != 2 {
		t.Fatalf("Render = %d, %v", n, err)
	}
	a, _ := os.ReadFile(filepath.Join(out, "x/c1/a.yaml"))
	if string(a) != "name: c1\nhelm: {{ .Values.x }}\n" {
		t.Errorf("rendered a.yaml = %q", a)
	}
	v, _ := os.ReadFile(filepath.Join(out, "x/verbatim.yaml"))
	if !strings.Contains(string(v), "[[ .ClusterName ]]") {
		t.Errorf("verbatim file was rendered: %q", v)
	}
}

func TestMissingKeyErrors(t *testing.T) {
	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "a.tmpl"), []byte("[[ .NoSuchField ]]"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Render(src, filepath.Join(t.TempDir(), "out"), Data{}); err == nil {
		t.Fatal("expected an error for an unknown field")
	}
}

// The operator's JSON names the older fields in camelCase and the newer ones by
// their Go names; both load, and an unknown field is an error.
func TestDataFileNewFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "buildRegistry": "", "Edge": "gateway", "PlatformDomain": "preprod.example.com",
		"InfraredHost": "infrared.preprod.example.com", "ImageRegistry": "ghcr.io/acme",
		"Images": {"api": {"tag": "v1.2.3", "digest": "sha256:01"}}, "Cloud": "linode", "SubstrateCapable": true}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	want := Data{ClusterName: "c1", Edge: "gateway", PlatformDomain: "preprod.example.com",
		InfraredHost: "infrared.preprod.example.com", ImageRegistry: "ghcr.io/acme",
		Images: map[string]ImageRef{"api": {Tag: "v1.2.3", Digest: "sha256:01"}}, Cloud: "linode", SubstrateCapable: true}
	if d.ClusterName != want.ClusterName || d.Edge != want.Edge || d.PlatformDomain != want.PlatformDomain ||
		d.InfraredHost != want.InfraredHost || d.ImageRegistry != want.ImageRegistry || d.Cloud != want.Cloud ||
		d.SubstrateCapable != want.SubstrateCapable || d.Images["api"] != want.Images["api"] {
		t.Errorf("loaded %+v, want %+v", d, want)
	}
	if err := os.WriteFile(path, []byte(`{"Edges": "gateway"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := mergeDataFile(&Data{}, path); err == nil {
		t.Error("an unknown field loaded without an error")
	}
}

// Images is read with index, which a missing key or a nil map leaves at the
// zero ImageRef rather than failing the render (missingkey=error).
func TestImagesIndex(t *testing.T) {
	src := t.TempDir()
	tpl := `[[ with index .Images "api" ]][[ if or .Tag .Digest ]]api [[ .Tag ]]@[[ .Digest ]][[ else ]]none[[ end ]][[ end ]]`
	if err := os.WriteFile(filepath.Join(src, "a.tmpl"), []byte(tpl), 0o644); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		images map[string]ImageRef
		want   string
	}{
		{nil, "none"},
		{map[string]ImageRef{"ui": {Tag: "v1"}}, "none"},
		{map[string]ImageRef{"api": {Tag: "v1", Digest: "sha256:01"}}, "api v1@sha256:01"},
	} {
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(src, out, Data{ClusterName: "c1", Images: c.images}); err != nil {
			t.Fatal(err)
		}
		got, _ := os.ReadFile(filepath.Join(out, "a"))
		if string(got) != c.want {
			t.Errorf("Images %v rendered %q, want %q", c.images, got, c.want)
		}
	}
}

func TestImagesFlag(t *testing.T) {
	var m map[string]ImageRef
	f := imagesFlag{&m}
	if err := f.Set(`{"mcp": {"tag": "v2", "digest": "sha256:02"}}`); err != nil {
		t.Fatal(err)
	}
	if m["mcp"] != (ImageRef{Tag: "v2", Digest: "sha256:02"}) {
		t.Errorf("-images loaded %v", m)
	}
	if err := f.Set(`{"mcp": {"tags": "v2"}}`); err == nil {
		t.Error("-images took an unknown field")
	}
	if err := f.Set(""); err != nil || len(m) != 0 {
		t.Errorf("-images '' = %v, %v; want empty", m, err)
	}
}

func TestValidateNewFields(t *testing.T) {
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, edge := range Edges {
		for _, cloud := range Clouds {
			d := base
			d.Edge, d.Cloud = edge, cloud
			if err := validate(d); err != nil {
				t.Errorf("Edge %q, Cloud %q: %v", edge, cloud, err)
			}
		}
	}
	for name, mutate := range map[string]func(*Data){
		"edge":                func(d *Data) { d.Edge = "Gateway" },
		"cloud":               func(d *Data) { d.Cloud = "azure" },
		"domain with scheme":  func(d *Data) { d.PlatformDomain = "https://preprod.example.com" },
		"wildcard domain":     func(d *Data) { d.PlatformDomain = "*.preprod.example.com" },
		"host with a port":    func(d *Data) { d.InfraredHost = "infrared.example.com:8443" },
		"host with a dot end": func(d *Data) { d.InfraredHost = "infrared.example.com." },
	} {
		d := base
		mutate(&d)
		if err := validate(d); err == nil {
			t.Errorf("%s: validated", name)
		}
	}
}

func TestBuildRegistryHelpers(t *testing.T) {
	src := t.TempDir()
	tpl := `[[ if .BuildRegistry ]]registry: [[ .BuildRegistry | quote ]]` +
		`[[ if contains ".dkr.ecr." .BuildRegistry ]] ecr[[ end ]]` +
		`[[ if hasSuffix "/acme" .BuildRegistry ]] org[[ end ]][[ else ]]no builds[[ end ]]`
	if err := os.WriteFile(filepath.Join(src, "a.tmpl"), []byte(tpl), 0o644); err != nil {
		t.Fatal(err)
	}
	for reg, want := range map[string]string{
		"123456789012.dkr.ecr.us-east-1.amazonaws.com/acme": `registry: "123456789012.dkr.ecr.us-east-1.amazonaws.com/acme" ecr org`,
		"ghcr.io/acme": `registry: "ghcr.io/acme" org`,
		"":             "no builds",
	} {
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(src, out, Data{ClusterName: "c1", BuildRegistry: reg}); err != nil {
			t.Fatal(err)
		}
		got, _ := os.ReadFile(filepath.Join(out, "a"))
		if string(got) != want {
			t.Errorf("BuildRegistry %q rendered %q, want %q", reg, got, want)
		}
	}
}

// The one install's stores fields load from the operator's JSON by their Go
// names, Backup's keys as the operator's INFRARED_BACKUP spells them included.
func TestDataFileStoresFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Stores": true,
		"Backup": {"bucket": "acme-backups", "endpoint": "https://us-east-1.linodeobjects.com", "region": "us-east-1"},
		"Disabled": ["infisical"]}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	want := BackupTarget{Bucket: "acme-backups", Endpoint: "https://us-east-1.linodeobjects.com", Region: "us-east-1"}
	if !d.Stores || d.Backup != want || len(d.Disabled) != 1 || d.Disabled[0] != "infisical" {
		t.Errorf("loaded Stores %t, Backup %+v, Disabled %q", d.Stores, d.Backup, d.Disabled)
	}
}

// TestObjectStore: the operator's ObjectStore loads from the data file by its
// Go names and from -object-store by the chart's, needs Stores and both
// buckets, and takes no provider but gcs.
func TestObjectStore(t *testing.T) {
	want := ObjectStore{Provider: "gcs", Registry: "acme-registry", Media: "acme-media"}
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Stores": true,
		"ObjectStore": {"Provider": "gcs", "Registry": "acme-registry", "Media": "acme-media"}}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil || d.ObjectStore != want {
		t.Errorf("loaded ObjectStore %+v, %v; want %+v", d.ObjectStore, err, want)
	}
	var got ObjectStore
	if err := (jsonFlag[ObjectStore]{&got, "object-store"}).Set(`{"provider":"gcs","registry":"acme-registry","media":"acme-media"}`); err != nil || got != want {
		t.Errorf("-object-store = %+v, %v; want %+v", got, err, want)
	}
	for name, c := range map[string]struct {
		stores bool
		o      ObjectStore
		ok     bool
	}{
		"none":               {true, ObjectStore{}, true},
		"gcs":                {true, want, true},
		"without the stores": {false, want, false},
		"no registry bucket": {true, ObjectStore{Provider: "gcs", Media: "acme-media"}, false},
		"no media bucket":    {true, ObjectStore{Provider: "gcs", Registry: "acme-registry"}, false},
		"buckets alone":      {true, ObjectStore{Registry: "acme-registry", Media: "acme-media"}, false},
		"s3, reserved":       {true, ObjectStore{Provider: "s3", Registry: "acme-registry", Media: "acme-media"}, false},
	} {
		if errs := validateObjectStore(Data{Stores: c.stores, ObjectStore: c.o}); (len(errs) == 0) != c.ok {
			t.Errorf("%s: %v, want valid %t", name, errs, c.ok)
		}
	}
}

// One node's stores load from the operator's JSON by the Go name, and the
// flag wins over the file, as every other flag does.
func TestDataFileStoresSingleNode(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Stores": true, "StoresSingleNode": true}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if !d.Stores || !d.StoresSingleNode {
		t.Errorf("loaded Stores %t, StoresSingleNode %t; want both", d.Stores, d.StoresSingleNode)
	}
}

// The telemetry plane loads from the operator's JSON by the Go names (ADR 0044).
func TestDataFileTelemetry(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Telemetry": {"URL": "https://infrared.example.com/api/v1/telemetry/write", "Platform": "demo-mac"}}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if d.Telemetry.URL != "https://infrared.example.com/api/v1/telemetry/write" || d.Telemetry.Platform != "demo-mac" {
		t.Errorf("loaded Telemetry %+v; want the URL and platform demo-mac", d.Telemetry)
	}
}

func TestBackupAndDisabledFlags(t *testing.T) {
	var b BackupTarget
	bf := backupFlag{&b}
	if err := bf.Set(`{"bucket": "acme-backups", "region": "us-east-1"}`); err != nil {
		t.Fatal(err)
	}
	if b != (BackupTarget{Bucket: "acme-backups", Region: "us-east-1"}) {
		t.Errorf("-backup loaded %+v", b)
	}
	if err := bf.Set(`{"buckets": "x"}`); err == nil {
		t.Error("-backup took an unknown field")
	}
	// INFRARED_BACKUP's prefix, when the install sets one.
	if err := bf.Set(`{"bucket": "acme-google-backup", "provider": "gcs"}`); err != nil || b != (BackupTarget{Bucket: "acme-google-backup", Provider: "gcs"}) {
		t.Errorf("-backup with a provider: %v, %+v", err, b)
	}
	if err := bf.Set(`{"bucket": "acme-backups", "prefix": "acme-mgmt"}`); err != nil || b != (BackupTarget{Bucket: "acme-backups", Prefix: "acme-mgmt"}) {
		t.Errorf("-backup with a prefix loaded %+v, %v", b, err)
	}
	if err := bf.Set(""); err != nil || b != (BackupTarget{}) {
		t.Errorf("-backup '' = %+v, %v; want the zero value", b, err)
	}
	var d []string
	df := disabledFlag{&d}
	if err := df.Set(`["infisical", "victoria-metrics-k8s-stack"]`); err != nil || len(d) != 2 {
		t.Errorf("-disabled loaded %q, %v", d, err)
	}
	if err := df.Set(`infisical`); err == nil {
		t.Error("-disabled took a bare name, not a JSON array")
	}
	if err := df.Set(""); err != nil || d != nil {
		t.Errorf("-disabled '' = %q, %v; want none", d, err)
	}
}

func TestValidateStoresFields(t *testing.T) {
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for name, mutate := range map[string]func(*Data){
		"nothing": func(d *Data) {},
		"stores":  func(d *Data) { d.Stores = true },
		"backup on Linode": func(d *Data) {
			d.Backup = BackupTarget{Bucket: "acme-backups", Endpoint: "https://us-east-1.linodeobjects.com", Region: "us-east-1"}
		},
		"backup on AWS":     func(d *Data) { d.Backup = BackupTarget{Bucket: "acme.backups", Region: "us-east-1"} },
		"disabled":          func(d *Data) { d.Disabled = []string{"infisical", "victoria-metrics-k8s-stack"} },
		"endpoint, a slash": func(d *Data) { d.Backup = BackupTarget{Bucket: "b-1", Endpoint: "http://seaweedfs.example:8333/"} },
	} {
		d := base
		mutate(&d)
		if err := validate(d); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
	for name, mutate := range map[string]func(*Data){
		"required component": func(d *Data) { d.Disabled = []string{"infrared"} },
		"not a name":         func(d *Data) { d.Disabled = []string{"Infisical"} },
		"empty name":         func(d *Data) { d.Disabled = []string{""} },
		"bucket too short":   func(d *Data) { d.Backup = BackupTarget{Bucket: "ab"} },
		"bucket uppercase":   func(d *Data) { d.Backup = BackupTarget{Bucket: "Backups"} },
		"bucket with a path": func(d *Data) { d.Backup = BackupTarget{Bucket: "backups/linode"} },
		"endpoint no scheme": func(d *Data) { d.Backup = BackupTarget{Bucket: "backups", Endpoint: "us-east-1.linodeobjects.com"} },
		"endpoint path":      func(d *Data) { d.Backup = BackupTarget{Bucket: "backups", Endpoint: "https://x.example/bucket"} },
		"region a URL":       func(d *Data) { d.Backup = BackupTarget{Bucket: "backups", Region: "https://x"} },
		"no bucket":          func(d *Data) { d.Backup = BackupTarget{Endpoint: "https://x.example"} },
	} {
		d := base
		mutate(&d)
		if err := validate(d); err == nil {
			t.Errorf("%s: validated", name)
		}
	}
}

// Templates test Disabled with builtins only, as the components do: a range
// that sets a variable declared outside it. missingkey=error does not apply to
// a nil slice, so the zero value renders.
func TestDisabledIdiom(t *testing.T) {
	src := t.TempDir()
	tpl := `[[- $on := true ]][[ range .Disabled ]][[ if eq . "infisical" ]][[ $on = false ]][[ end ]][[ end ]]` +
		`[[ if $on ]]on[[ else ]]off[[ end ]]`
	if err := os.WriteFile(filepath.Join(src, "a.tmpl"), []byte(tpl), 0o644); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		disabled []string
		want     string
	}{
		{nil, "on"},
		{[]string{"kpack"}, "on"},
		{[]string{"kpack", "infisical"}, "off"},
	} {
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(src, out, Data{ClusterName: "c1", Disabled: c.disabled}); err != nil {
			t.Fatal(err)
		}
		got, _ := os.ReadFile(filepath.Join(out, "a"))
		if string(got) != c.want {
			t.Errorf("Disabled %q rendered %q, want %q", c.disabled, got, c.want)
		}
	}
}

// The forge fields load from the operator's JSON by their Go names. Gitea needs
// its URL, and GitHub, the empty Forge, has none.
func TestForgeFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Forge": "gitea", "ForgeURL": "http://gitea-http.infrared.svc.cluster.local:3000"}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if d.Forge != "gitea" || d.ForgeURL != "http://gitea-http.infrared.svc.cluster.local:3000" {
		t.Errorf("loaded Forge %q, ForgeURL %q", d.Forge, d.ForgeURL)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, c := range []struct{ forge, url string }{
		{"", ""},
		{"gitea", "http://gitea-http.infrared.svc.cluster.local:3000"},
		{"gitea", "https://git.example.com/gitea"},
	} {
		d := base
		d.Forge, d.ForgeURL = c.forge, c.url
		if err := validate(d); err != nil {
			t.Errorf("Forge %q, ForgeURL %q: %v", c.forge, c.url, err)
		}
	}
	for _, c := range []struct{ forge, url string }{
		{"github", ""},
		{"Gitea", "http://gitea-http:3000"},
		{"gitea", ""},
		{"gitea", "http://gitea-http:3000/"},
		{"gitea", "gitea-http:3000"},
		{"gitea", "http://user:secret@gitea-http:3000"},
		{"gitea", "http://gitea-http:3000?x=1"},
		{"", "http://gitea-http:3000"},
	} {
		d := base
		d.Forge, d.ForgeURL = c.forge, c.url
		if err := validate(d); err == nil {
			t.Errorf("Forge %q, ForgeURL %q: validated", c.forge, c.url)
		}
	}
}

// Registry loads from the operator's JSON by its Go name, and is a private
// IPv4 address and a port: the address Zot's Service is pinned to, which builds
// name the registry by.
func TestRegistryField(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Registry": "10.43.0.50:5000"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if d.Registry != "10.43.0.50:5000" {
		t.Errorf("loaded Registry %q", d.Registry)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, r := range []string{"", "10.43.0.50:5000", "172.20.0.10:80", "192.168.1.10:65535"} {
		d := base
		d.Registry = r
		if err := validate(d); err != nil {
			t.Errorf("Registry %q: %v", r, err)
		}
	}
	for _, r := range []string{
		"registry.infrared.internal:5000", // a name: builds would speak HTTPS to it
		"10.43.0.50",                      // no port
		"8.8.8.8:5000",                    // not a private address
		"10.43.0.50:0",
		"10.43.0.50:65536",
		"10.43.0.50:05000",
		"10.43.0.50:http",
		"http://10.43.0.50:5000",
		"10.43.0.50:5000/platform",
		"[::ffff:10.43.0.50]:5000",
		"[fd00::50]:5000",
	} {
		d := base
		d.Registry = r
		if err := validate(d); err == nil {
			t.Errorf("Registry %q: validated", r)
		}
	}
}

// The zot Application splits Registry into its Service's ClusterIP and port
// with builtins only: a range over the address's length finds the colon.
func TestRegistrySplitIdiom(t *testing.T) {
	src := t.TempDir()
	tpl := `[[- $ip := .Registry ]][[ $port := "" ]]` +
		`[[ range $i := len .Registry ]][[ if hasPrefix ":" (slice $.Registry $i) ]]` +
		`[[ $ip = slice $.Registry 0 $i ]][[ $port = trimPrefix ":" (slice $.Registry $i) ]][[ end ]][[ end ]]` +
		`[[ $ip ]] [[ $port ]]`
	if err := os.WriteFile(filepath.Join(src, "a.tmpl"), []byte(tpl), 0o644); err != nil {
		t.Fatal(err)
	}
	for registry, want := range map[string]string{
		"10.43.0.50:5000":  "10.43.0.50 5000",
		"192.168.1.10:80":  "192.168.1.10 80",
		"172.20.0.10:8080": "172.20.0.10 8080",
		"":                 " ",
	} {
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(src, out, Data{ClusterName: "c1", Registry: registry}); err != nil {
			t.Fatal(err)
		}
		got, _ := os.ReadFile(filepath.Join(out, "a"))
		if string(got) != want {
			t.Errorf("Registry %q rendered %q, want %q", registry, got, want)
		}
	}
}

// The copies, Postgres's archive, Zot's retention and a restore load through
// their flags (camelCase keys), refuse an unknown field, and an empty flag is
// the zero value.
func TestCopiesRetentionRestoreFlags(t *testing.T) {
	var c Copies
	cf := jsonFlag[Copies]{&c, "copies"}
	if err := cf.Set(`{"recipients": ["age1ql3z7hjy54pw3hyww5ayyfg7zqgvc7w3j2elw8zmrj2kg5sfn9aqmcac8p"],
		"mirror": {"schedule": "17 * * * *", "retention": "7d"}}`); err != nil {
		t.Fatal(err)
	}
	if len(c.Recipients) != 1 || c.Mirror != (CopySchedule{Schedule: "17 * * * *", Retention: "7d"}) {
		t.Errorf("-copies loaded %+v", c)
	}
	// The staging copies and Postgres's schedule are gone from Copies.
	for _, bad := range []string{`{"recipient": []}`, `{"mirror": {"when": "x"}}`, `{"objects": {"schedule": "5 * * * *"}}`,
		`{"gitea": {"schedule": "10 * * * *"}}`, `{"postgres": {"schedule": "0 0 3 * * *"}}`, `{} {}`} {
		if err := cf.Set(bad); err == nil {
			t.Errorf("-copies took %s", bad)
		}
	}
	if err := cf.Set(""); err != nil || c.Recipients != nil || c.Mirror != (CopySchedule{}) {
		t.Errorf("-copies '' = %+v, %v; want the zero value", c, err)
	}
	var a PostgresArchive
	af := jsonFlag[PostgresArchive]{&a, "postgres-archive"}
	if err := af.Set(`{"enabled": true, "schedule": "0 30 2 * * *", "retention": "14d"}`); err != nil {
		t.Fatal(err)
	}
	if a != (PostgresArchive{Enabled: true, Schedule: "0 30 2 * * *", Retention: "14d"}) {
		t.Errorf("-postgres-archive loaded %+v", a)
	}
	if err := af.Set(`{"archive": true}`); err == nil {
		t.Error("-postgres-archive took an unknown field")
	}
	var r RegistryRetention
	rf := jsonFlag[RegistryRetention]{&r, "registry-retention"}
	if err := rf.Set(`{"untaggedAfter": "48h", "keepTags": ["^v[0-9]", "^release-"], "keepNewest": 20}`); err != nil {
		t.Fatal(err)
	}
	if r.UntaggedAfter != "48h" || len(r.KeepTags) != 2 || r.KeepNewest != 20 || r.GCInterval != "" {
		t.Errorf("-registry-retention loaded %+v", r)
	}
	if err := rf.Set(`{"keepNewest": "20"}`); err == nil {
		t.Error("-registry-retention took a number as a string")
	}
	var x Restore
	xf := jsonFlag[Restore]{&x, "restore"}
	if err := xf.Set(`{"point": "20261006T010500Z", "artifact": "20261006T010500Z.irbackup", "mirrorRun": "20261006T011700Z"}`); err != nil {
		t.Fatal(err)
	}
	if x != (Restore{Point: "20261006T010500Z", Artifact: "20261006T010500Z.irbackup", MirrorRun: "20261006T011700Z"}) {
		t.Errorf("-restore loaded %+v", x)
	}
	if got := xf.String(); !strings.Contains(got, `"Point":"20261006T010500Z"`) {
		t.Errorf("-restore's String is %s", got)
	}
	// A restore's Postgres no longer comes from an archive.
	if err := xf.Set(`{"point": "20261006T010500Z", "postgres": {"source": "postgres"}}`); err == nil {
		t.Error("-restore took the archive's source")
	}
}

// The new fields load from the operator's Data JSON by their Go names, the
// backup's prefix and credentials among them.
func TestDataFileCopiesFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Copies": {"Recipients": ["age1x"], "Mirror": {"Schedule": "17 * * * *"}},
		"Backup": {"Bucket": "acme-backups", "Prefix": "acme-mgmt", "Credentials": {"Secret": "infrared-platform-tokens",
			"AccessKeyIDKey": "backup-access-key-id", "SecretKeyKey": "backup-secret-access-key", "Kind": "accessKey"}},
		"PostgresArchive": {"Enabled": true, "Retention": "7d"},
		"RegistryRetention": {"KeepNewest": 5},
		"Restore": {"Point": "20261006T010500Z", "Artifact": "20261006T010500Z.irbackup", "MirrorRun": "20261006T011700Z"},
		"PostgresServerName": "postgres-20261003T060000Z"}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if len(d.Copies.Recipients) != 1 || d.Copies.Mirror.Schedule != "17 * * * *" || d.RegistryRetention.KeepNewest != 5 ||
		d.Backup.Prefix != "acme-mgmt" || d.Backup.Credentials.Kind != "accessKey" ||
		d.PostgresArchive != (PostgresArchive{Enabled: true, Retention: "7d"}) ||
		d.Restore != (Restore{Point: "20261006T010500Z", Artifact: "20261006T010500Z.irbackup", MirrorRun: "20261006T011700Z"}) ||
		d.PostgresServerName != "postgres-20261003T060000Z" {
		t.Errorf("loaded Copies %+v, Backup %+v, PostgresArchive %+v, RegistryRetention %+v, Restore %+v, PostgresServerName %q",
			d.Copies, d.Backup, d.PostgresArchive, d.RegistryRetention, d.Restore, d.PostgresServerName)
	}
	for _, old := range []string{`{"Copies": {"Postgres": {"Schedule": "0 0 3 * * *"}}}`, `{"Copies": {"Objects": {}}}`,
		`{"Restore": {"Postgres": {"Source": "postgres"}}}`} {
		if err := os.WriteFile(path, []byte(old), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := mergeDataFile(&Data{}, path); err == nil {
			t.Errorf("a field that is gone loaded: %s", old)
		}
	}
}

func TestValidateCopiesRetentionRestore(t *testing.T) {
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	const recipient = "age1ql3z7hjy54pw3hyww5ayyfg7zqgvc7w3j2elw8zmrj2kg5sfn9aqmcac8p"
	stores := func(d *Data) { d.Stores, d.Backup = true, BackupTarget{Bucket: "acme-backups"} }
	for name, mutate := range map[string]func(*Data){
		"every setting": func(d *Data) {
			d.Copies = Copies{Recipients: []string{recipient}, Mirror: CopySchedule{"*/30 * * * *", "10d"}}
			d.PostgresArchive = PostgresArchive{Enabled: true, Schedule: "0 30 2 * * *", Retention: "365d"}
		},
		"retention": func(d *Data) {
			d.RegistryRetention = RegistryRetention{UntaggedAfter: "1h30m", KeepTags: []string{`^v\d+`, "^release-"}, KeepNewest: 1000, GCInterval: "2h", GCDelay: "30m"}
		},
		"server name": func(d *Data) { d.PostgresServerName = "postgres-20261003T060000Z" },
		"prefix":      func(d *Data) { stores(d); d.Backup.Prefix = "acme-mgmt.2" },
		// The operator sends day one's credential explicitly.
		"credentials, explicit": func(d *Data) {
			stores(d)
			d.Backup.Credentials = BackupCredentials{Secret: "infrared-platform-tokens", AccessKeyIDKey: "backup-access-key-id",
				SecretKeyKey: "backup-secret-access-key", Kind: "accessKey"}
		},
		"restore": func(d *Data) {
			stores(d)
			d.Restore = Restore{Point: "20261006T010500Z", Artifact: "20261006T010500Z.irbackup", MirrorRun: "20261006T011700Z"}
		},
		"restore, the artifact under its path": func(d *Data) {
			stores(d)
			d.Restore = Restore{Point: "20261006T010500Z", Artifact: "lke-tmp1/backups/20261006T010500Z.irbackup"}
		},
		"restore, the point alone": func(d *Data) { stores(d); d.Restore = Restore{Point: "20261006T010500Z"} },
		// Google Cloud Storage: no key; the endpoint and the kind may be given or left empty.
		"gcs": func(d *Data) {
			stores(d)
			d.Backup = BackupTarget{Bucket: "acme-google-backup", Provider: "gcs", Endpoint: "https://storage.googleapis.com", Region: "us-central1",
				Prefix: "acme-mgmt", Credentials: BackupCredentials{Kind: "serviceAccount"}}
		},
		"gcs, the provider alone": func(d *Data) { stores(d); d.Backup = BackupTarget{Bucket: "acme-google-backup", Provider: "gcs"} },
		"gcs, the operator's key names along": func(d *Data) {
			stores(d)
			d.Backup = BackupTarget{Bucket: "acme-google-backup", Provider: "gcs", Credentials: BackupCredentials{
				AccessKeyIDKey: "backup-access-key-id", SecretKeyKey: "backup-secret-access-key", Kind: "serviceAccount"}}
		},
		"linode, spelled out": func(d *Data) {
			stores(d)
			d.Backup = BackupTarget{Bucket: "acme-backups", Provider: "linode", Endpoint: "https://us-east-1.linodeobjects.com", Region: "us-east-1",
				Credentials: BackupCredentials{Kind: "accessKey"}}
		},
	} {
		d := base
		mutate(&d)
		if err := validate(d); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
	for name, mutate := range map[string]func(*Data){
		"five-field Postgres schedule": func(d *Data) { d.PostgresArchive.Schedule = "0 3 * * *" },
		"six-field mirror schedule":    func(d *Data) { d.Copies.Mirror.Schedule = "0 17 * * * *" },
		"retention in hours":           func(d *Data) { d.Copies.Mirror.Retention = "168h" },
		"retention of 0 days":          func(d *Data) { d.PostgresArchive.Retention = "0d" },
		"an SSH key as recipient":      func(d *Data) { d.Copies.Recipients = []string{"ssh-ed25519 AAAA"} },
		"recipient twice":              func(d *Data) { d.Copies.Recipients = []string{recipient, recipient} },
		"retention in days":            func(d *Data) { d.RegistryRetention.UntaggedAfter = "1d" },
		"a tag pattern that breaks":    func(d *Data) { d.RegistryRetention.KeepTags = []string{"^v[0-9"} },
		"a tag pattern not ASCII":      func(d *Data) { d.RegistryRetention.KeepTags = []string{"^vé"} },
		"keep newest negative":         func(d *Data) { d.RegistryRetention.KeepNewest = -1 },
		"server name upper case":       func(d *Data) { d.PostgresServerName = "Postgres" },
		"server name with a slash":     func(d *Data) { d.PostgresServerName = "postgres/x" },
		"prefix without a bucket":      func(d *Data) { d.Backup.Prefix = "acme" },
		"prefix with a slash":          func(d *Data) { stores(d); d.Backup.Prefix = "acme/mgmt" },
		"prefix upper case":            func(d *Data) { stores(d); d.Backup.Prefix = "Acme" },
		"credentials of another Secret": func(d *Data) {
			stores(d)
			d.Backup.Credentials.Secret = "acme-backup-key"
		},
		"credentials of another kind": func(d *Data) { stores(d); d.Backup.Credentials.Kind = "role" },
		"a key name with a space":     func(d *Data) { stores(d); d.Backup.Credentials.AccessKeyIDKey = "access key" },
		"credentials without a bucket": func(d *Data) {
			d.Backup.Credentials = BackupCredentials{Kind: "accessKey"}
		},
		"restore without stores": func(d *Data) { d.Restore.Point = "20261006T010500Z" },
		"restore point not a stamp": func(d *Data) {
			stores(d)
			d.Restore.Point = "2026-10-06T01:05:00Z"
		},
		"an artifact without a point":  func(d *Data) { stores(d); d.Restore.Artifact = "20261006T010500Z.irbackup" },
		"a mirror run without a point": func(d *Data) { stores(d); d.Restore.MirrorRun = "20261006T011700Z" },
		"another point's artifact": func(d *Data) {
			stores(d)
			d.Restore = Restore{Point: "20261006T010500Z", Artifact: "20261006T000500Z.irbackup"}
		},
		"an artifact of format 1": func(d *Data) {
			stores(d)
			d.Restore = Restore{Point: "20261006T010500Z", Artifact: "20261006T010500Z.tar.gz.age"}
		},
		"a mirror run before the point": func(d *Data) {
			stores(d)
			d.Restore = Restore{Point: "20261006T010500Z", MirrorRun: "20261006T001700Z"}
		},
		"a provider nobody offers": func(d *Data) { stores(d); d.Backup.Provider = "azure" },
		"gcs with a key":           func(d *Data) { stores(d); d.Backup.Provider = "gcs"; d.Backup.Credentials.Kind = "accessKey" },
		"gcs with another endpoint": func(d *Data) {
			stores(d)
			d.Backup.Provider, d.Backup.Endpoint = "gcs", "https://objects.example.com"
		},
		"gcs with the WAL archive": func(d *Data) {
			stores(d)
			d.Backup.Provider, d.PostgresArchive.Enabled = "gcs", true
		},
		"linode with a service account": func(d *Data) {
			stores(d)
			d.Backup.Provider, d.Backup.Credentials.Kind = "linode", "serviceAccount"
		},
		"a service account without gcs": func(d *Data) { stores(d); d.Backup.Credentials.Kind = "serviceAccount" },
	} {
		d := base
		mutate(&d)
		if err := validate(d); err == nil {
			t.Errorf("%s: validated", name)
		}
	}
}

// The registry token and Substrate's registry load from the operator's Data by
// their Go names and from their flags, and validate together: the token needs
// a Google service account, a registry host and the pull secret it writes.
func TestRegistryTokenAndSubstrateRegistry(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "imagePullSecret": "registry-token",
		"SubstrateRegistry": "us-central1-docker.pkg.dev/acme/infrared/substrate",
		"RegistryToken": {"GCPServiceAccount": "registry-reader@acme-preprod.iam.gserviceaccount.com", "Registry": "us-central1-docker.pkg.dev"}}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	want := RegistryToken{GCPServiceAccount: "registry-reader@acme-preprod.iam.gserviceaccount.com", Registry: "us-central1-docker.pkg.dev"}
	awsWant := RegistryToken{AWSRegion: "us-east-1", Registry: "123456789012.dkr.ecr.us-east-1.amazonaws.com"}
	if d.SubstrateRegistry != "us-central1-docker.pkg.dev/acme/infrared/substrate" || d.RegistryToken != want {
		t.Errorf("loaded SubstrateRegistry %q, RegistryToken %+v", d.SubstrateRegistry, d.RegistryToken)
	}
	var tok RegistryToken
	tf := jsonFlag[RegistryToken]{&tok, "registry-token"}
	if err := tf.Set(`{"gcpServiceAccount": "registry-reader@acme-preprod.iam.gserviceaccount.com", "registry": "us-central1-docker.pkg.dev"}`); err != nil || tok != want {
		t.Errorf("-registry-token loaded %+v, %v", tok, err)
	}
	var awsTok RegistryToken
	if err := (jsonFlag[RegistryToken]{&awsTok, "registry-token"}).Set(`{"awsRegion": "us-east-1", "registry": "123456789012.dkr.ecr.us-east-1.amazonaws.com"}`); err != nil || awsTok != awsWant {
		t.Errorf("-registry-token loaded the AWS form as %+v, %v", awsTok, err)
	}
	var ec2Tok RegistryToken
	if err := (jsonFlag[RegistryToken]{&ec2Tok, "registry-token"}).Set(`{"awsRegion": "us-east-1", "awsHostNetwork": true, "registry": "123456789012.dkr.ecr.us-east-1.amazonaws.com"}`); err != nil || !ec2Tok.AWSHostNetwork || ec2Tok.AWSRegion != "us-east-1" {
		t.Errorf("-registry-token loaded the EC2 form as %+v, %v", ec2Tok, err)
	}
	if err := tf.Set(`{"serviceAccount": "x"}`); err == nil {
		t.Error("-registry-token took an unknown field")
	}

	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "us-central1-docker.pkg.dev/acme/infrared/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for name, mutate := range map[string]func(*Data){
		"none":               func(*Data) {},
		"substrate registry": func(d *Data) { d.SubstrateRegistry = "us-central1-docker.pkg.dev/acme/infrared/substrate" },
		"a registry with a port": func(d *Data) {
			d.SubstrateRegistry = "registry.example.com:5000/substrate"
		},
		"token":     func(d *Data) { d.ImagePullSecret, d.RegistryToken = "registry-token", want },
		"aws token": func(d *Data) { d.ImagePullSecret, d.RegistryToken = "registry-token", awsWant },
		"aws token with an IRSA role": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", awsWant
			d.RegistryToken.AWSRoleARN = "arn:aws:iam::123456789012:role/infrared-registry-token"
		},
		"aws token on the node's network": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", awsWant
			d.RegistryToken.AWSHostNetwork = true
		},
	} {
		d := base
		mutate(&d)
		if err := validate(d); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
	for name, mutate := range map[string]func(*Data){
		"substrate registry with a scheme": func(d *Data) { d.SubstrateRegistry = "https://ghcr.io/acme/substrate" },
		"substrate registry with a slash":  func(d *Data) { d.SubstrateRegistry = "ghcr.io/acme/substrate/" },
		"substrate registry with a tag":    func(d *Data) { d.SubstrateRegistry = "ghcr.io/acme/substrate:v1" },
		"substrate registry, a host alone": func(d *Data) { d.SubstrateRegistry = "ghcr.io" },
		"token without a pull secret":      func(d *Data) { d.RegistryToken = want },
		"token without a registry": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{GCPServiceAccount: want.GCPServiceAccount}
		},
		"token without a service account": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{Registry: want.Registry}
		},
		"token with a registry path": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{GCPServiceAccount: want.GCPServiceAccount, Registry: "us-central1-docker.pkg.dev/acme"}
		},
		"aws token with a Google service account too": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", awsWant
			d.RegistryToken.GCPServiceAccount = want.GCPServiceAccount
		},
		"aws token for Artifact Registry": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{AWSRegion: "us-east-1", Registry: want.Registry}
		},
		"aws token for ECR in another region": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{AWSRegion: "us-west-2", Registry: awsWant.Registry}
		},
		"aws token without a region": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{AWSRoleARN: "arn:aws:iam::123456789012:role/r", Registry: awsWant.Registry}
		},
		"aws token with a user, not a role": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", awsWant
			d.RegistryToken.AWSRoleARN = "arn:aws:iam::123456789012:user/someone"
		},
		"aws token without a pull secret": func(d *Data) { d.RegistryToken = awsWant },
		"host network without a region": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{AWSHostNetwork: true, Registry: awsWant.Registry}
		},
		"Google token with host network": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", want
			d.RegistryToken.AWSHostNetwork = true
		},
		"token for a user, not a service account": func(d *Data) {
			d.ImagePullSecret, d.RegistryToken = "registry-token", RegistryToken{GCPServiceAccount: "someone@example.com", Registry: want.Registry}
		},
	} {
		d := base
		mutate(&d)
		if err := validate(d); err == nil {
			t.Errorf("%s: validated", name)
		}
	}
}

// Grafana's sign-in through Infrared (ADR 0053): OIDC and GrafanaURL load from
// the operator's Data by their Go names, absent is off, and GrafanaURL is
// Grafana's address in a browser with no trailing slash.
func TestOIDCFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "InfraredHost": "infrared.example.com", "OIDC": true,
		"GrafanaURL": "https://grafana.infrared-cp-google.private.darkshift.io"}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if !d.OIDC || d.GrafanaURL != "https://grafana.infrared-cp-google.private.darkshift.io" {
		t.Errorf("loaded OIDC %t, GrafanaURL %q", d.OIDC, d.GrafanaURL)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.OIDC || d.GrafanaURL != "" {
		t.Errorf("an operator's data without them loaded OIDC %t, GrafanaURL %q, %v; want off", d.OIDC, d.GrafanaURL, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, u := range []string{"", "https://grafana.example.com", "https://tools.example.com:8443/grafana", "http://localhost:3000"} {
		d := base
		d.OIDC, d.GrafanaURL = true, u
		if err := validate(d); err != nil {
			t.Errorf("GrafanaURL %q: %v", u, err)
		}
	}
	for _, u := range []string{
		"grafana.example.com",
		"https://grafana.example.com/",
		"ftp://grafana.example.com",
		"https://",
		"https://someone@grafana.example.com",
		"https://grafana.example.com/?orgId=1",
		"https://grafana.example.com/#x",
		"https://grafana.example.com/a b",
		`https://grafana.example.com/"`,
	} {
		d := base
		d.OIDC, d.GrafanaURL = true, u
		if err := validate(d); err == nil {
			t.Errorf("GrafanaURL %q: validated", u)
		}
	}
}

// Argo CD's sign-in through Infrared (ADR 0053, workspace TODO 364):
// ArgoCDURL loads from the operator's Data by its Go name, absent is none,
// and it is Argo CD's address in a browser with no trailing slash, by
// GrafanaURL's rules.
func TestArgoCDURLField(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "InfraredHost": "infrared.example.com", "OIDC": true,
		"ArgoCDURL": "https://argocd.infrared-cp-google.private.darkshift.io"}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if !d.OIDC || d.ArgoCDURL != "https://argocd.infrared-cp-google.private.darkshift.io" {
		t.Errorf("loaded OIDC %t, ArgoCDURL %q", d.OIDC, d.ArgoCDURL)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "OIDC": true}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.ArgoCDURL != "" {
		t.Errorf("an operator's data without it loaded ArgoCDURL %q, %v; want none", d.ArgoCDURL, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, u := range []string{"", "https://argocd.example.com", "https://tools.example.com:8443/argocd", "http://localhost:8080"} {
		d := base
		d.OIDC, d.ArgoCDURL = true, u
		if err := validate(d); err != nil {
			t.Errorf("ArgoCDURL %q: %v", u, err)
		}
	}
	for _, u := range []string{
		"argocd.example.com",
		"https://argocd.example.com/",
		"ftp://argocd.example.com",
		"https://",
		"https://someone@argocd.example.com",
		"https://argocd.example.com/?sso=1",
		"https://argocd.example.com/#x",
		"https://argocd.example.com/a b",
		`https://argocd.example.com/"`,
	} {
		d := base
		d.OIDC, d.ArgoCDURL = true, u
		if err := validate(d); err == nil || !strings.Contains(err.Error(), "ArgoCDURL must be Argo CD's address") {
			t.Errorf("ArgoCDURL %q: %v, want it refused", u, err)
		}
	}
}

func TestValidateCloudIdentity(t *testing.T) {
	gsa := "infrared-cloud@acme-preprod.iam.gserviceaccount.com"
	role := "arn:aws:iam::123456789012:role/infrared-cloud"
	for _, tc := range []struct {
		name string
		c    *CloudIdentity
		ok   bool
	}{
		{"none", nil, true},
		{"google", &CloudIdentity{GCPServiceAccount: gsa}, true},
		{"google and web identity", &CloudIdentity{GCPServiceAccount: gsa, AWSWebIdentity: true}, true},
		{"irsa", &CloudIdentity{AWSRoleARN: role}, true},
		{"host network", &CloudIdentity{AWSHostNetwork: true}, true},
		{"empty", &CloudIdentity{}, false},
		{"two aws modes", &CloudIdentity{AWSRoleARN: role, AWSHostNetwork: true}, false},
		{"bad google account", &CloudIdentity{GCPServiceAccount: "nobody@example.com"}, false},
		{"bad role", &CloudIdentity{AWSRoleARN: "arn:aws:iam::1:user/x"}, false},
	} {
		if errs := validateCloudIdentity(tc.c); (len(errs) == 0) != tc.ok {
			t.Errorf("%s: errors %v, want ok=%v", tc.name, errs, tc.ok)
		}
	}
}

// The platform domain on a Cloudflare token of its own (infrared-docs-internal
// ADR 0063): the operator hands DomainTokenKey by its Go name, only on a
// gateway edge with a platform domain, and leaves it out otherwise.
func TestDomainTokenKey(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Edge": "gateway", "PlatformDomain": "darkshift.cloud", "InfraredHost": "saas1.darkshift.io",
		"DomainTokenKey": "cloudflare-domain-api-token"}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if d.DomainTokenKey != "cloudflare-domain-api-token" {
		t.Errorf("loaded DomainTokenKey %q", d.DomainTokenKey)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.DomainTokenKey != "" {
		t.Errorf("an operator's data without it loaded DomainTokenKey %q, %v; want none", d.DomainTokenKey, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, c := range []struct {
		name          string
		edge, domain  string
		key           string
		wantValidated bool
	}{
		{"none, any edge", "", "", "", true},
		{"a gateway edge with a platform domain", "gateway", "darkshift.cloud", "cloudflare-domain-api-token", true},
		{"a key of dots, underscores and digits", "gateway", "darkshift.cloud", "cloudflare_domain.api-token2", true},
		{"no gateway edge", "traefik", "darkshift.cloud", "cloudflare-domain-api-token", false},
		{"the default edge, Traefik", "", "darkshift.cloud", "cloudflare-domain-api-token", false},
		{"no platform domain", "gateway", "", "cloudflare-domain-api-token", false},
		{"a key with a space", "gateway", "darkshift.cloud", "cloudflare domain token", false},
		{"a key with a slash", "gateway", "darkshift.cloud", "tokens/cloudflare", false},
		{"a key no Secret takes", "gateway", "darkshift.cloud", "..", false},
		{"a key past 253 characters", "gateway", "darkshift.cloud", strings.Repeat("k", 254), false},
	} {
		d := base
		d.Edge, d.PlatformDomain, d.InfraredHost, d.DomainTokenKey = c.edge, c.domain, "saas1.darkshift.io", c.key
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}
}

// The network fence (ADR 0066 D1): NetworkPolicies loads from the operator's
// Data by its Go name, and absent is off, as an operator from before it
// leaves it out.
func TestNetworkPoliciesField(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	for body, want := range map[string]bool{
		`{"clusterName": "c1", "NetworkPolicies": true}`: true,
		`{"clusterName": "c1"}`:                          false,
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil || d.NetworkPolicies != want {
			t.Errorf("%s: loaded NetworkPolicies %t, %v; want %t", body, d.NetworkPolicies, err, want)
		}
	}
}

// The registry by identity and the stores' own security (ADR 0066 D3): each
// loads from the operator's Data by its Go name, absent is off, as an
// operator from before them leaves them out, and a flag beside -data wins
// over the file.
func TestRegistryPullsAndStoresSecurityFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	for body, want := range map[string][2]bool{
		`{"clusterName": "c1", "RegistryPulls": true, "StoresSecurity": true}`: {true, true},
		`{"clusterName": "c1", "StoresSecurity": true}`:                        {false, true},
		`{"clusterName": "c1"}`:                                                {false, false},
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil || d.RegistryPulls != want[0] || d.StoresSecurity != want[1] {
			t.Errorf("%s: loaded RegistryPulls %t, StoresSecurity %t, %v; want %v", body, d.RegistryPulls, d.StoresSecurity, err, want)
		}
	}
}

// The rest of the tenancy (ADR 0066 D4, D5, D6, D10): each loads from the
// operator's Data by its Go name, absent is off, as an operator from before
// them leaves them out, and the two JSON carries are refused unless they are
// one line of JSON the chart's block takes.
func TestTenancyFields(t *testing.T) {
	const pods = `{"enabled":true,"placement":{"runtimeClassName":"gvisor"}}`
	const quotas = `{"enabled":true,"zones":{"cpu":"2","memory":"4Gi","storage":"10Gi","pods":20,"volumes":4},"builds":{"concurrency":2,"memory":"4Gi"}}`
	path := filepath.Join(t.TempDir(), "data.json")
	full, err := json.Marshal(map[string]any{"clusterName": "c1", "TenantPods": pods, "TenantQuotas": quotas,
		"AdmissionPolicies": true, "DenyLogging": true, "ArgoCDRestrictDefaultProject": true, "ArgoCDOrgClusterMemory": "4Gi"})
	if err != nil {
		t.Fatal(err)
	}
	for body, want := range map[string]Data{
		string(full): {TenantPods: pods, TenantQuotas: quotas, AdmissionPolicies: true, DenyLogging: true, ArgoCDRestrictDefaultProject: true, ArgoCDOrgClusterMemory: "4Gi"},
		`{"clusterName": "c1", "DenyLogging": true}`: {DenyLogging: true},
		`{"clusterName": "c1"}`:                      {},
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil {
			t.Fatalf("%s: %v", body, err)
		}
		got := Data{TenantPods: d.TenantPods, TenantQuotas: d.TenantQuotas, AdmissionPolicies: d.AdmissionPolicies,
			DenyLogging: d.DenyLogging, ArgoCDRestrictDefaultProject: d.ArgoCDRestrictDefaultProject,
			ArgoCDOrgClusterMemory: d.ArgoCDOrgClusterMemory}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("%s: loaded %+v, want %+v", body, got, want)
		}
	}

	for _, c := range []struct {
		name, v string
		keys    []string
		ok      bool
	}{
		{"TenantPods", "", []string{"placement"}, true},
		{"TenantPods", pods, []string{"placement"}, true},
		{"TenantQuotas", quotas, []string{"zones", "builds"}, true},
		{"TenantPods", `{"placement":{}}`, []string{"placement"}, false},
		{"TenantPods", `{"enabled":false,"placement":{}}`, []string{"placement"}, false},
		{"TenantPods", "{\"enabled\":true,\n\"placement\":{}}", []string{"placement"}, false},
		{"TenantPods", `{"enabled":true,"resources":{}}`, []string{"placement"}, false},
		{"TenantQuotas", `not json`, []string{"zones", "builds"}, false},
	} {
		if err := validateTenancyCarry(c.name, c.v, c.keys...); (err == nil) != c.ok {
			t.Errorf("validateTenancyCarry(%s, %q) = %v, want ok %v", c.name, c.v, err, c.ok)
		}
	}
}

// The Cloudflare Tunnel (infrared-docs-internal ADR 0064): the operator hands
// TunnelID and TunnelCredentialsKey by their Go names, only on a gateway edge,
// and leaves them out otherwise; the id is a lower-case UUID, the key a
// Secret's, and either needs a gateway edge.
func TestTunnel(t *testing.T) {
	id := "6ff42ae2-765d-4adf-8112-31c55c1551ef"
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Edge": "gateway", "PlatformDomain": "darkshift.cloud", "InfraredHost": "saas2.darkshift.io",
		"TunnelID": "` + id + `", "TunnelCredentialsKey": "cloudflare-tunnel-credentials"}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if d.TunnelID != id || d.TunnelCredentialsKey != "cloudflare-tunnel-credentials" {
		t.Errorf("loaded TunnelID %q, TunnelCredentialsKey %q", d.TunnelID, d.TunnelCredentialsKey)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.TunnelID != "" || d.TunnelCredentialsKey != "" {
		t.Errorf("an operator's data without a tunnel loaded TunnelID %q, TunnelCredentialsKey %q, %v; want none",
			d.TunnelID, d.TunnelCredentialsKey, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, c := range []struct {
		name          string
		edge, id, key string
		wantValidated bool
	}{
		{"none, any edge", "", "", "", true},
		{"none, the flag's default key", "", "", defaultTunnelCredentialsKey, true},
		{"a gateway edge with a tunnel and the default key", "gateway", id, defaultTunnelCredentialsKey, true},
		{"a key the operator never leaves empty, empty", "gateway", id, "", true},
		{"a key of dots, underscores and digits", "gateway", id, "tunnel_saas2.json", true},
		{"no gateway edge", "traefik", id, defaultTunnelCredentialsKey, false},
		{"the default edge, Traefik", "", id, defaultTunnelCredentialsKey, false},
		{"an upper-case id", "gateway", strings.ToUpper(id), defaultTunnelCredentialsKey, false},
		{"an id without hyphens", "gateway", strings.ReplaceAll(id, "-", ""), defaultTunnelCredentialsKey, false},
		{"the tunnel's name for its id", "gateway", "saas2", defaultTunnelCredentialsKey, false},
		{"a key with a slash", "gateway", id, "tokens/tunnel", false},
		{"a key no Secret takes", "gateway", id, "..", false},
		{"a key past 253 characters", "gateway", id, strings.Repeat("k", 254), false},
		{"a key of its own without a tunnel", "gateway", "", "tunnel-saas2", false},
	} {
		d := base
		d.Edge, d.PlatformDomain, d.InfraredHost = c.edge, "darkshift.cloud", "saas2.darkshift.io"
		d.TunnelID, d.TunnelCredentialsKey = c.id, c.key
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}
}

// A tunnel beside the nodes' own ports and Infrared's name kept off the edge
// (infrared-docs-internal ADR 0090): the operator hands TunnelMode,
// TunnelPublish and SignInPrivate by their Go names, absent is off, as an
// operator from before them leaves them out; TunnelMode is beside, with a
// tunnel, or empty, TunnelPublish needs it beside, SignInPrivate needs a
// gateway edge with Infrared's host and a platform domain, and the edge's
// proof takes no SignInPrivate.
func TestTunnelBesideAndSignInPrivate(t *testing.T) {
	id := "6ff42ae2-765d-4adf-8112-31c55c1551ef"
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Edge": "gateway", "PlatformDomain": "google.internal.darkshift.io",
		"InfraredHost": "infrared.internal.darkshift.io", "TunnelID": "` + id + `", "TunnelMode": "beside",
		"TunnelPublish": true, "SignInPrivate": true}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if d.TunnelMode != "beside" || !d.TunnelPublish || !d.SignInPrivate {
		t.Errorf("loaded TunnelMode %q, TunnelPublish %t, SignInPrivate %t", d.TunnelMode, d.TunnelPublish, d.SignInPrivate)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway", "TunnelID": "`+id+`"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.TunnelMode != "" || d.TunnelPublish || d.SignInPrivate {
		t.Errorf("an operator's data without them loaded TunnelMode %q, TunnelPublish %t, SignInPrivate %t, %v; want none",
			d.TunnelMode, d.TunnelPublish, d.SignInPrivate, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "google.internal.darkshift.io",
		InfraredHost: "infrared.internal.darkshift.io"}
	for _, c := range []struct {
		name          string
		change        func(*Data)
		wantValidated bool
	}{
		{"none", func(*Data) {}, true},
		{"beside, with a tunnel", func(d *Data) { d.TunnelID, d.TunnelMode = id, "beside" }, true},
		{"beside, publishing", func(d *Data) { d.TunnelID, d.TunnelMode, d.TunnelPublish = id, "beside", true }, true},
		{"the private sign-in", func(d *Data) { d.SignInPrivate = true }, true},
		{"the private sign-in behind a tunnel alone", func(d *Data) { d.TunnelID, d.SignInPrivate = id, true }, true},
		{"all three", func(d *Data) { d.TunnelID, d.TunnelMode, d.TunnelPublish, d.SignInPrivate = id, "beside", true, true }, true},
		{"beside without a tunnel", func(d *Data) { d.TunnelMode = "beside" }, false},
		{"mode only, which the operator hands as empty", func(d *Data) { d.TunnelID, d.TunnelMode = id, "only" }, false},
		{"a mode of neither", func(d *Data) { d.TunnelID, d.TunnelMode = id, "both" }, false},
		{"publish behind a tunnel alone", func(d *Data) { d.TunnelID, d.TunnelPublish = id, true }, false},
		{"publish without a tunnel", func(d *Data) { d.TunnelPublish = true }, false},
		{"the private sign-in on Traefik", func(d *Data) { d.Edge, d.SignInPrivate = "traefik", true }, false},
		{"the private sign-in without Infrared's host", func(d *Data) { d.InfraredHost, d.SignInPrivate = "", true }, false},
		{"the private sign-in without a platform domain", func(d *Data) { d.PlatformDomain, d.SignInPrivate = "", true }, false},
		{"the private sign-in with the edge's proof", func(d *Data) { d.SignInPrivate, d.EdgeProofSecret = true, "infrared-edge-proof" }, false},
	} {
		d := base
		c.change(&d)
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}
}

// The tunnel's hostnames (infrared-docs-internal ADR 0090, workspace TODO
// 745): the operator hands TunnelHostnames by its Go name, absent is none, as
// an operator from before it leaves it out; -tunnel-hostnames takes a JSON
// array and overrides the data file; and they need a tunnel, lower-case DNS
// names with no wildcard, each once, never InfraredHost, at most 100, alone
// or beside.
func TestTunnelHostnames(t *testing.T) {
	id := "6ff42ae2-765d-4adf-8112-31c55c1551ef"
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Edge": "gateway", "PlatformDomain": "google.internal.darkshift.io",
		"TunnelID": "` + id + `", "TunnelMode": "beside", "TunnelHostnames": ["hooks.darkshift.io", "support.darkshift.io"]}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(d.TunnelHostnames, []string{"hooks.darkshift.io", "support.darkshift.io"}) {
		t.Errorf("loaded TunnelHostnames %q", d.TunnelHostnames)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway", "TunnelID": "`+id+`"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.TunnelHostnames != nil {
		t.Errorf("an operator's data without them loaded TunnelHostnames %q, %v; want none", d.TunnelHostnames, err)
	}
	var names []string
	f := namesFlag{&names, "tunnel-hostnames"}
	if err := f.Set(`["hive.football"]`); err != nil || !slices.Equal(names, []string{"hive.football"}) || f.String() != `["hive.football"]` {
		t.Errorf("-tunnel-hostnames [\"hive.football\"]: %q, %v, %q", names, err, f.String())
	}
	if err := f.Set(""); err != nil || names != nil || f.String() != "" {
		t.Errorf("-tunnel-hostnames empty: %q, %v", names, err)
	}
	if err := f.Set("hive.football"); err == nil || !strings.Contains(err.Error(), "-tunnel-hostnames") {
		t.Errorf("-tunnel-hostnames that is no JSON array: %v, want an error naming the flag", err)
	}
	many := make([]string, 101)
	for i := range many {
		many[i] = fmt.Sprintf("h%d.example.com", i)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "google.internal.darkshift.io",
		InfraredHost: "infrared.internal.darkshift.io", TunnelID: id}
	for _, c := range []struct {
		name          string
		change        func(*Data)
		wantValidated bool
	}{
		{"none", func(*Data) {}, true},
		{"an empty list", func(d *Data) { d.TunnelHostnames = []string{} }, true},
		{"behind the tunnel alone", func(d *Data) { d.TunnelHostnames = []string{"shop.example.com"} }, true},
		{"beside", func(d *Data) {
			d.TunnelMode, d.TunnelHostnames = "beside", []string{"hive.football", "hooks.darkshift.io", "xn--bcher-kva.example"}
		}, true},
		{"one hundred", func(d *Data) { d.TunnelHostnames = many[:100] }, true},
		{"without a tunnel", func(d *Data) { d.TunnelID, d.TunnelHostnames = "", []string{"hooks.darkshift.io"} }, false},
		{"in capitals", func(d *Data) { d.TunnelHostnames = []string{"Hooks.darkshift.io"} }, false},
		{"a wildcard", func(d *Data) { d.TunnelHostnames = []string{"*.darkshift.io"} }, false},
		{"one label", func(d *Data) { d.TunnelHostnames = []string{"localhost"} }, false},
		{"a trailing dot", func(d *Data) { d.TunnelHostnames = []string{"hooks.darkshift.io."} }, false},
		{"a port", func(d *Data) { d.TunnelHostnames = []string{"hooks.darkshift.io:443"} }, false},
		{"an empty name", func(d *Data) { d.TunnelHostnames = []string{""} }, false},
		{"a name twice", func(d *Data) { d.TunnelHostnames = []string{"hooks.darkshift.io", "hooks.darkshift.io"} }, false},
		{"Infrared's own host", func(d *Data) { d.TunnelHostnames = []string{"infrared.internal.darkshift.io"} }, false},
		{"a label past 63", func(d *Data) { d.TunnelHostnames = []string{strings.Repeat("a", 64) + ".example.com"} }, false},
		{"past 253", func(d *Data) {
			d.TunnelHostnames = []string{strings.Repeat(strings.Repeat("a", 60)+".", 4) + "example.com"}
		}, false},
		{"more than 100", func(d *Data) { d.TunnelHostnames = many }, false},
	} {
		d := base
		c.change(&d)
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}
}

// The edge's proof (workspace TODO 473, F4; ADR 0066 D2): EdgeProofSecret
// loads from the operator's Data by its Go name, absent is none, as an
// operator from before it leaves it out, and it is refused unless it is a
// Secret's name on a gateway edge with an InfraredHost.
func TestEdgeProof(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Edge": "gateway", "InfraredHost": "saas2.darkshift.io", "EdgeProofSecret": "infrared-edge-proof"}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil || d.EdgeProofSecret != "infrared-edge-proof" {
		t.Errorf("loaded EdgeProofSecret %q, %v", d.EdgeProofSecret, err)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.EdgeProofSecret != "" {
		t.Errorf("an operator's data without it loaded EdgeProofSecret %q, %v; want none", d.EdgeProofSecret, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, c := range []struct {
		name               string
		edge, host, secret string
		wantValidated      bool
	}{
		{"none, any edge", "", "", "", true},
		{"a gateway edge with Infrared's host", "gateway", "saas2.darkshift.io", "infrared-edge-proof", true},
		{"a name with dots", "gateway", "saas2.darkshift.io", "infrared.edge-proof", true},
		{"no gateway edge", "traefik", "saas2.darkshift.io", "infrared-edge-proof", false},
		{"the default edge, Traefik", "", "saas2.darkshift.io", "infrared-edge-proof", false},
		{"no Infrared host", "gateway", "", "infrared-edge-proof", false},
		{"an upper-case name", "gateway", "saas2.darkshift.io", "Infrared-Edge-Proof", false},
		{"a name with a slash", "gateway", "saas2.darkshift.io", "infrared/edge-proof", false},
		{"a name with an underscore", "gateway", "saas2.darkshift.io", "infrared_edge_proof", false},
		{"a name past 253 characters", "gateway", "saas2.darkshift.io", strings.Repeat("a", 254), false},
	} {
		d := base
		d.Edge, d.PlatformDomain, d.InfraredHost, d.EdgeProofSecret = c.edge, "darkshift.cloud", c.host, c.secret
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}
}

// How often one visitor may ask: VisitorLimit loads from the operator's Data by
// its Go name, absent is none, and it is refused unless both figures and the
// header's name are there, on a gateway edge visitors reach from outside.
// Rendered, the edge's policy holds the limit, Infrared's own name has one of
// its own, a zone edge has the zones', and each Envoy counts before the
// sign-in check.
func TestVisitorLimit(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	load := func(body string) VisitorLimit {
		t.Helper()
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil {
			t.Fatal(err)
		}
		return d.VisitorLimit
	}
	limit := VisitorLimit{Header: "CF-Connecting-IP", Infrared: 600, Zones: 1200, Spare: "192[.]0[.]2[.][0-9]+"}
	if got := load(`{"clusterName": "c1", "VisitorLimit": {"Header": "CF-Connecting-IP", "Infrared": 600, "Zones": 1200, "Spare": "192[.]0[.]2[.][0-9]+"}}`); got != limit {
		t.Errorf("loaded %+v, want %+v", got, limit)
	}
	if got := load(`{"clusterName": "c1"}`); got != (VisitorLimit{}) {
		t.Errorf("an operator's data without it loaded %+v, want none", got)
	}

	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "darkshift.cloud",
		InfraredHost: "infrared.darkshift.io", TunnelID: "6ff42ae2-765d-4adf-8112-31c55c1551ef",
		ZoneEdges: []ZoneEdge{{Cluster: "zone-a", TunnelID: "0a1b2c3d-1111-4222-8333-444455556666"}}, VisitorLimit: limit}
	for _, c := range []struct {
		name          string
		change        func(*Data)
		wantValidated bool
	}{
		{"none", func(d *Data) { d.VisitorLimit = VisitorLimit{} }, true},
		{"on a gateway edge", func(*Data) {}, true},
		{"counted alone, with no address spared", func(d *Data) { d.VisitorLimit.Count, d.VisitorLimit.Spare = true, "" }, true},
		{"no header", func(d *Data) { d.VisitorLimit.Header = "" }, false},
		{"a header with a space", func(d *Data) { d.VisitorLimit.Header = "CF Connecting" }, false},
		{"no figure for Infrared", func(d *Data) { d.VisitorLimit.Infrared = 0 }, false},
		{"no figure for the zones", func(d *Data) { d.VisitorLimit.Zones = 0 }, false},
		{"an expression that does not compile", func(d *Data) { d.VisitorLimit.Spare = "192[.]0[" }, false},
		{"an expression past 1024 characters", func(d *Data) { d.VisitorLimit.Spare = strings.Repeat("a", 1025) }, false},
		{"an expression of two lines", func(d *Data) { d.VisitorLimit.Spare = "a\nb" }, false},
		{"on Traefik", func(d *Data) { d.Edge, d.TunnelID, d.ZoneEdges = "traefik", "", nil }, false},
		{"on the private edge", func(d *Data) { d.TunnelID, d.PrivateEdge, d.ZoneEdges = "", true, nil }, false},
	} {
		d := base
		c.change(&d)
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}

	const edge, zoneEdge, first = "components/edge/gateway.yaml", "components/zone-edge/gateway.yaml",
		"  filterOrder:\n    - name: envoy.filters.http.local_ratelimit\n      before: envoy.filters.http.ext_authz\n"
	render := func(d Data) (string, string) {
		t.Helper()
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(filepath.Join("..", "..", "template"), out, d); err != nil {
			t.Fatal(err)
		}
		var got []string
		for _, f := range []string{edge, zoneEdge} {
			b, err := os.ReadFile(filepath.Join(out, f))
			if err != nil {
				t.Fatal(err)
			}
			got = append(got, string(b))
		}
		return got[0], got[1]
	}
	// policy is the BackendTrafficPolicy name of file, "" where there is none.
	policy := func(file, name string) string {
		for doc := range strings.SplitSeq(file, "\n---\n") {
			if strings.Contains(doc, "\nkind: BackendTrafficPolicy\n") && strings.Contains(doc, "\n  name: "+name+"\n") {
				return doc
			}
		}
		return ""
	}
	onEdge, onZone := render(base)
	for what, c := range map[string]struct {
		policy string
		wants  []string
	}{
		"the edge":            {policy(onEdge, "edge"), []string{"requests: 1200\n", "requestTimeout: 0s\n"}},
		"Infrared's own name": {policy(onEdge, "edge-infrared"), []string{"requests: 600\n", "requestTimeout: 0s\n", "sectionName: infrared-https\n"}},
		"a zone edge":         {policy(onZone, "edge"), []string{"requests: 1200\n"}},
	} {
		for _, want := range append(c.wants, "- name: CF-Connecting-IP\n                  type: Distinct\n",
			"value: \"192[.]0[.]2[.][0-9]+\"\n                  invert: true\n", "shadowMode: false\n", "unit: Minute\n") {
			if !strings.Contains(c.policy, want) {
				t.Errorf("%s: its policy lacks %q:\n%s", what, want, c.policy)
			}
		}
	}
	for what, file := range map[string]string{edge: onEdge, zoneEdge: onZone} {
		if !strings.Contains(file, first) {
			t.Errorf("%s: Envoy does not count before the sign-in check", what)
		}
	}
	counted := base
	counted.VisitorLimit.Count, counted.VisitorLimit.Spare, counted.SignInPrivate = true, "", true
	countedEdge, _ := render(counted)
	if p := policy(countedEdge, "edge"); !strings.Contains(p, "shadowMode: true\n") || strings.Contains(p, "RegularExpression") {
		t.Errorf("counted alone, with no address spared:\n%s", p)
	}
	if p := policy(countedEdge, "edge-infrared"); p != "" {
		t.Errorf("Infrared's own name is kept off the edge and has a limit there:\n%s", p)
	}
	off := base
	off.VisitorLimit = VisitorLimit{}
	offEdge, offZone := render(off)
	for what, file := range map[string]string{edge: offEdge, zoneEdge: offZone} {
		if strings.Contains(file, "rateLimit") || strings.Contains(file, "filterOrder") {
			t.Errorf("%s: a limit renders without VisitorLimit", what)
		}
	}
}

// The caps (workspace TODO 473): each loads from the operator's Data by its Go
// name, absent is off, as an operator from before them leaves them out, and
// each is refused unless it is one line of JSON the chart's block takes.
func TestCapsFields(t *testing.T) {
	const caps = `{"enabled":true,"deadlineMinutes":20,"minutesPerOrgPerDay":60}`
	const storage = `{"enabled":true,"capGi":400,"minDiskGi":10}`
	path := filepath.Join(t.TempDir(), "data.json")
	full, err := json.Marshal(map[string]any{"clusterName": "c1", "BuildCaps": caps, "TenantStorage": storage})
	if err != nil {
		t.Fatal(err)
	}
	for body, want := range map[string]Data{
		string(full):            {BuildCaps: caps, TenantStorage: storage},
		`{"clusterName": "c1"}`: {},
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil {
			t.Fatalf("%s: %v", body, err)
		}
		if got := (Data{BuildCaps: d.BuildCaps, TenantStorage: d.TenantStorage}); !reflect.DeepEqual(got, want) {
			t.Errorf("%s: loaded %+v, want %+v", body, got, want)
		}
	}
	for _, c := range []struct {
		name, v string
		ok      bool
	}{
		{"BuildCaps", caps, true},
		{"TenantStorage", storage, true},
		{"BuildCaps", `{"deadlineMinutes":20}`, false},
		{"BuildCaps", `{"enabled":true,"minutes":60}`, false},
		{"TenantStorage", `{"enabled":true,"capGB":400}`, false},
		{"TenantStorage", "{\"enabled\":true,\n\"capGi\":400}", false},
	} {
		keys := map[string][]string{"BuildCaps": {"deadlineMinutes", "minutesPerOrgPerDay"}, "TenantStorage": {"capGi", "minDiskGi"}}[c.name]
		if err := validateTenancyCarry(c.name, c.v, keys...); (err == nil) != c.ok {
			t.Errorf("validateTenancyCarry(%s, %q) = %v, want ok %v", c.name, c.v, err, c.ok)
		}
	}
	d := Data{BuildCaps: `{"enabled":true,"minutes":60}`}
	if err := validate(d); err == nil || !strings.Contains(err.Error(), "BuildCaps") {
		t.Errorf("validate took BuildCaps %q: %v", d.BuildCaps, err)
	}
}

// The metrics store's size (infrared-docs-internal ADR 0075, lane H): it loads
// from the operator's Data by its Go name, absent is the template's own 10Gi,
// as an operator from before it leaves it out, and only a size the operator
// hands over validates: the canonical form of a whole number above zero of
// Mi, Gi or Ti.
func TestMetricsStorage(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	for body, want := range map[string]string{
		`{"clusterName": "c1", "MetricsStorage": "40Gi"}`: "40Gi",
		`{"clusterName": "c1"}`:                           "",
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil || d.MetricsStorage != want {
			t.Errorf("%s: loaded MetricsStorage %q, %v; want %q", body, d.MetricsStorage, err, want)
		}
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for size, ok := range map[string]bool{
		"": true, "40Gi": true, "10Gi": true, "512Mi": true, "1536Mi": true, "2Ti": true, "1Pi": true,
		"0Gi": false, "040Gi": false, "-40Gi": false, "1.5Gi": false, "40": false, "40G": false, "40Ki": false,
		"40gi": false, "40 Gi": false, "40e9": false, `"40Gi"`: false, "40Gi\n": false,
	} {
		d := base
		d.MetricsStorage = size
		if err := validate(d); (err == nil) != ok {
			t.Errorf("MetricsStorage %q: validate = %v, want validated %t", size, err, ok)
		}
	}
}

// The metrics' door (infrared-docs-internal docs/home-defense.md, step 5): the
// four fields load from the operator's Data by their Go names, absent is off,
// as an operator from before them leaves them out, and validate refuses what
// the operator never hands over.
func TestMetricsAuthFields(t *testing.T) {
	issuer := "https://container.googleapis.com/v1/projects/darkshift-preprod/locations/us-central1-a/clusters/infrared-cp-google"
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "MetricsAuth": "door", "MetricsAuthIssuer": "` + issuer +
		`", "MetricsAuthAudience": "infrared-metrics", "NodeExporterAuth": true}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil || d.MetricsAuth != "door" || d.MetricsAuthIssuer != issuer ||
		d.MetricsAuthAudience != "infrared-metrics" || !d.NodeExporterAuth {
		t.Fatalf("loaded %+v, %v", d, err)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.MetricsAuth != "" || d.MetricsAuthIssuer != "" || d.MetricsAuthAudience != "" || d.NodeExporterAuth {
		t.Fatalf("absent: %+v, %v", d, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	for _, c := range []struct {
		auth, issuer, audience string
		ok                     bool
	}{
		{"", "", "", true},
		{"door", "", "", true},
		{"door", issuer, "infrared-metrics", true},
		{"enforced", issuer, "infrared-metrics", true},
		{"enforced", "https://oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B71EXAMPLE", "metrics", true},
		{"clients", issuer, "infrared-metrics", false},
		{"off", "", "", false},
		{"Door", "", "", false},
		{"", issuer, "", false},
		{"", "", "infrared-metrics", false},
		{"door", "http://container.googleapis.com/v1/projects/p", "infrared-metrics", false},
		{"door", "container.googleapis.com", "infrared-metrics", false},
		{"door", issuer + "?x=1", "infrared-metrics", false},
		{"door", issuer, "infrared.metrics", false},
		{"door", issuer, "Infrared", false},
		{"door", issuer, "metrics|other", false},
	} {
		d := base
		d.MetricsAuth, d.MetricsAuthIssuer, d.MetricsAuthAudience = c.auth, c.issuer, c.audience
		if err := validate(d); (err == nil) != c.ok {
			t.Errorf("MetricsAuth %q, issuer %q, audience %q: validate = %v, want validated %t", c.auth, c.issuer, c.audience, err, c.ok)
		}
	}
}

// The bucket media (infrared-docs-internal ADR 0087, D4): MediaStore loads from
// the operator's Data by its Go name, absent is the chart's volume, as an
// operator from before it leaves it out, and only both and objectStore are
// taken.
func TestMediaStore(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	for body, want := range map[string]string{
		`{"clusterName": "c1", "Stores": true, "MediaStore": "both"}`:        "both",
		`{"clusterName": "c1", "Stores": true, "MediaStore": "objectStore"}`: "objectStore",
		`{"clusterName": "c1"}`: "",
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil || d.MediaStore != want {
			t.Errorf("%s: loaded MediaStore %q, %v; want %q", body, d.MediaStore, err, want)
		}
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Stores: true}
	for store, ok := range map[string]bool{
		"": true, "both": true, "objectStore": true,
		"volume": false, "objectstore": false, "Both": false, "bucket": false, " both": false,
	} {
		d := base
		d.MediaStore = store
		err := validate(d)
		if (err == nil) != ok || (err != nil && !strings.Contains(err.Error(), "summaryvideo.store")) {
			t.Errorf("MediaStore %q: validate = %v, want validated %t", store, err, ok)
		}
	}
}

// The stores' org layout and the registry's pause (infrared-docs-internal ADR
// 0087 D2, D7): each loads from the operator's Data by its Go name, as the
// operator's gitopstemplate.Data names it, absent is off, as an operator from
// before them leaves them out, and the zero value is left out of the JSON, so
// a Data file written before them reads the same.
func TestStoresLayoutFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	for body, want := range map[string][2]bool{
		`{"clusterName": "c1", "Stores": true, "StoresOrgLayout": true, "RegistryPaused": true}`: {true, true},
		`{"clusterName": "c1", "Stores": true, "RegistryPaused": true}`:                          {false, true},
		`{"clusterName": "c1", "Stores": true, "StoresOrgLayout": true}`:                         {true, false},
		`{"clusterName": "c1"}`: {false, false},
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil || d.StoresOrgLayout != want[0] || d.RegistryPaused != want[1] {
			t.Errorf("%s: loaded StoresOrgLayout %t, RegistryPaused %t, %v; want %v", body, d.StoresOrgLayout, d.RegistryPaused, err, want)
		}
	}
	b, err := json.Marshal(Data{ClusterName: "c1"})
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"StoresOrgLayout", "RegistryPaused"} {
		if strings.Contains(string(b), `"`+name+`"`) {
			t.Errorf("the zero Data carries %s: %s", name, b)
		}
	}
}

// The stores' applier (infrared-docs-internal ADR 0087 D10): StorePaths, the
// policies on, and StoresMigration, a migration that runs, each load from the
// operator's Data by its Go name, absent is off, as an operator from before
// them leaves them out, and the zero value is left out of the JSON.
func TestStoreApplierFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	for body, want := range map[string][2]bool{
		`{"clusterName": "c1", "Stores": true, "StorePaths": true, "StoresMigration": true}`: {true, true},
		`{"clusterName": "c1", "Stores": true, "StoresMigration": true}`:                     {false, true},
		`{"clusterName": "c1", "Stores": true, "StorePaths": true}`:                          {true, false},
		`{"clusterName": "c1"}`: {false, false},
	} {
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		var d Data
		if err := mergeDataFile(&d, path); err != nil || d.StorePaths != want[0] || d.StoresMigration != want[1] {
			t.Errorf("%s: loaded StorePaths %t, StoresMigration %t, %v; want %v", body, d.StorePaths, d.StoresMigration, err, want)
		}
	}
	b, err := json.Marshal(Data{ClusterName: "c1"})
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"StorePaths", "StoresMigration"} {
		if strings.Contains(string(b), `"`+name+`"`) {
			t.Errorf("the zero Data carries %s: %s", name, b)
		}
	}
}

// The agents' WorkerPool, elastic (runner.actors.maxWorkers; infrared-docs-internal
// ADR 0089, slice 2): its floor and ceiling load by their Go names, a fixed
// pool's data carries neither, and only a floor under a ceiling of at most 64
// with the workers between them validates; a fixed pool still needs 1 to 64.
func TestAgentPoolElastic(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "AgentPool": {"Workers": 2, "MinWorkers": 1, "MaxWorkers": 10, "CPU": "2500m", ` +
		`"Memory": "9Gi", "RequestCPU": "625m", "RequestMemory": "2304Mi"}}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil || d.AgentPool == nil || d.AgentPool.MinWorkers != 1 || d.AgentPool.MaxWorkers != 10 {
		t.Fatalf("loaded %+v, %v", d.AgentPool, err)
	}
	fixed := AgentPool{Workers: 4, CPU: "2500m", Memory: "9Gi", RequestCPU: "625m", RequestMemory: "2304Mi"}
	b, err := json.Marshal(fixed)
	if err != nil || strings.Contains(string(b), "MinWorkers") || strings.Contains(string(b), "MaxWorkers") {
		t.Errorf("a fixed pool's data = %s, %v", b, err)
	}
	for _, c := range []struct {
		name                    string
		workers, floor, ceiling int32
		ok                      bool
	}{
		{"fixed", 4, 0, 0, true},
		{"fixed, no workers", 0, 0, 0, false},
		{"elastic from none", 0, 0, 10, true},
		{"elastic, workers at its ceiling", 10, 2, 10, true},
		{"a floor without a ceiling", 2, 1, 0, false},
		{"a floor over its ceiling", 4, 5, 4, false},
		{"a ceiling over 64", 4, 0, 65, false},
		{"workers under the floor", 1, 2, 10, false},
		{"workers over the ceiling", 12, 0, 10, false},
	} {
		p := fixed
		p.Workers, p.MinWorkers, p.MaxWorkers = c.workers, c.floor, c.ceiling
		if errs := validateAgentPool(&p); (len(errs) == 0) != c.ok {
			t.Errorf("%s: %v, want ok %t", c.name, errs, c.ok)
		}
	}
}

// The orgs' labels (infrared-docs-internal ADR 0097): the operator hands
// OrgLabels by its Go name, absent is none; -org-labels takes a JSON array;
// they need a gateway edge with a platform domain, and each is one DNS label,
// lower case, of 3 to 32 characters, listed once. Rendered, the certificate
// that names the platform domain's wildcard names each label's wildcard too,
// behind a tunnel, on the nodes' own ports and with the domain's own token,
// and without labels every file is what it was.
func TestOrgLabels(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway", "PlatformDomain": "darkshift.cloud", "OrgLabels": ["acme", "k7m2xq4d"]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil || !slices.Equal(d.OrgLabels, []string{"acme", "k7m2xq4d"}) {
		t.Fatalf("loaded OrgLabels %q, %v", d.OrgLabels, err)
	}
	var names []string
	f := namesFlag{&names, "org-labels"}
	if err := f.Set(`["acme"]`); err != nil || !slices.Equal(names, []string{"acme"}) {
		t.Errorf("-org-labels [\"acme\"]: %q, %v", names, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "darkshift.cloud",
		InfraredHost: "infrared.darkshift.io"}
	for _, c := range []struct {
		name          string
		change        func(*Data)
		wantValidated bool
	}{
		{"none", func(*Data) {}, true},
		{"an empty list", func(d *Data) { d.OrgLabels = []string{} }, true},
		{"two", func(d *Data) { d.OrgLabels = []string{"acme", "k7m2xq4d"} }, true},
		{"32 characters", func(d *Data) { d.OrgLabels = []string{strings.Repeat("a", 32)} }, true},
		{"on Traefik", func(d *Data) { d.Edge, d.OrgLabels = "traefik", []string{"acme"} }, false},
		{"without a platform domain", func(d *Data) { d.PlatformDomain, d.OrgLabels = "", []string{"acme"} }, false},
		{"in capitals", func(d *Data) { d.OrgLabels = []string{"Acme"} }, false},
		{"two labels", func(d *Data) { d.OrgLabels = []string{"a.cme"} }, false},
		{"a wildcard", func(d *Data) { d.OrgLabels = []string{"*"} }, false},
		{"too short", func(d *Data) { d.OrgLabels = []string{"ab"} }, false},
		{"past 32", func(d *Data) { d.OrgLabels = []string{strings.Repeat("a", 33)} }, false},
		{"a trailing dash", func(d *Data) { d.OrgLabels = []string{"acme-"} }, false},
		{"twice", func(d *Data) { d.OrgLabels = []string{"acme", "acme"} }, false},
	} {
		d := base
		c.change(&d)
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}

	src, err := os.ReadFile(filepath.Join("..", "..", "template", "components", "edge", "certificate.yaml.tmpl"))
	if err != nil {
		t.Fatal(err)
	}
	// renderCert renders the edge's certificates alone, as Render does.
	renderCert := func(d Data) string {
		t.Helper()
		in, out := t.TempDir(), t.TempDir()
		if err := os.WriteFile(filepath.Join(in, "certificate.yaml.tmpl"), src, 0o644); err != nil {
			t.Fatal(err)
		}
		if _, err := Render(in, out, d); err != nil {
			t.Fatal(err)
		}
		b, err := os.ReadFile(filepath.Join(out, "certificate.yaml"))
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	const tunnel = "6ff42ae2-765d-4adf-8112-31c55c1551ef"
	wildcards := "    - \"*.darkshift.cloud\"\n    - \"*.acme.darkshift.cloud\"\n    - \"*.k7m2xq4d.darkshift.cloud\"\n"
	for _, c := range []struct {
		name   string
		change func(*Data)
		// certificate is the Secret of the certificate that takes the labels.
		certificate string
	}{
		{"behind a tunnel, the cluster's own authority", func(d *Data) { d.TunnelID = tunnel }, "edge-tls"},
		{"on the nodes' own ports", func(*Data) {}, "edge-tls"},
		{"beside a tunnel", func(d *Data) { d.TunnelID, d.TunnelMode = tunnel, "beside" }, "edge-tls"},
		{"the domain on a token of its own", func(d *Data) { d.DomainTokenKey = "cloudflare-domain-api-token" }, "edge-domain-tls"},
		{"the private edge, the cluster's own authority", func(d *Data) { d.PrivateEdge = true }, "edge-tls"},
	} {
		without := base
		c.change(&without)
		with := without
		with.OrgLabels = []string{"acme", "k7m2xq4d"}
		plain, labelled := renderCert(without), renderCert(with)
		if strings.Contains(plain, ".acme.") || strings.Count(plain, "\"*.darkshift.cloud\"\n") != 1 {
			t.Errorf("%s: without labels the certificates name:\n%s", c.name, plain)
		}
		// One certificate takes the labels, right after the domain's own
		// wildcard, and nothing else in the file changes.
		if strings.Count(labelled, wildcards) != 1 || strings.Replace(labelled, wildcards, "    - \"*.darkshift.cloud\"\n", 1) != plain {
			t.Errorf("%s: with labels the file is not the plain one plus the labels' wildcards:\n%s", c.name, labelled)
		}
		i := strings.Index(labelled, wildcards)
		if j := strings.LastIndex(labelled[:i], "secretName: "); j < 0 || !strings.HasPrefix(labelled[j:], "secretName: "+c.certificate+"\n") {
			t.Errorf("%s: the labels are not on %s", c.name, c.certificate)
		}
	}
}

// The private edge (infrared-docs-internal ADR 0100): the operator hands
// PrivateEdge by its Go name, absent is off, as an operator from before it
// leaves it out; it needs a gateway edge, and takes no tunnel and no custom
// hostnames, which reach an edge from outside. Were either there all the
// same, the private edge wins: every file renders as with the private edge
// alone, so no cloudflared, tunnel or Let's Encrypt issuer renders.
func TestPrivateEdge(t *testing.T) {
	const tunnel = "6ff42ae2-765d-4adf-8112-31c55c1551ef"
	path := filepath.Join(t.TempDir(), "data.json")
	body := `{"clusterName": "c1", "Edge": "gateway", "PlatformDomain": "conformance.example.com",
		"InfraredHost": "conf-irgke-1127-1600.conformance.example.com", "PrivateEdge": true}`
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	var d Data
	if err := mergeDataFile(&d, path); err != nil || !d.PrivateEdge {
		t.Errorf("loaded PrivateEdge %t, %v", d.PrivateEdge, err)
	}
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	d = Data{}
	if err := mergeDataFile(&d, path); err != nil || d.PrivateEdge {
		t.Errorf("an operator's data without it loaded PrivateEdge %t, %v; want off", d.PrivateEdge, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "conformance.example.com",
		InfraredHost: "conf-irgke-1127-1600.conformance.example.com", PrivateEdge: true}
	for _, c := range []struct {
		name          string
		change        func(*Data)
		wantValidated bool
	}{
		{"on a gateway edge", func(*Data) {}, true},
		{"with no name to serve", func(d *Data) { d.PlatformDomain, d.InfraredHost = "", "" }, true},
		{"with Infrared's name kept off it", func(d *Data) {
			d.InfraredHost, d.SignInPrivate = "infrared.demo.private.example.com", true
		}, true},
		{"with the platform domain's own token, unread", func(d *Data) { d.DomainTokenKey = "cloudflare-domain-api-token" }, true},
		{"with the edge's proof", func(d *Data) { d.EdgeProofSecret = "infrared-edge-proof" }, true},
		{"with the network fence", func(d *Data) { d.NetworkPolicies = true }, true},
		{"on Traefik", func(d *Data) { d.Edge = "traefik" }, false},
		{"on the default edge, Traefik", func(d *Data) { d.Edge = "" }, false},
		{"behind a tunnel", func(d *Data) { d.TunnelID = tunnel }, false},
		{"beside a tunnel", func(d *Data) { d.TunnelID, d.TunnelMode = tunnel, "beside" }, false},
		{"with custom hostnames", func(d *Data) { d.CustomHostnames = true }, false},
	} {
		d := base
		c.change(&d)
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}

	// tree renders the whole template, as Render does and without validate's
	// refusals: each file's path and bytes.
	tree := func(d Data) map[string]string {
		t.Helper()
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(filepath.Join("..", "..", "template"), out, d); err != nil {
			t.Fatal(err)
		}
		files := map[string]string{}
		if err := filepath.Walk(out, func(p string, info os.FileInfo, err error) error {
			if err != nil || info.IsDir() {
				return err
			}
			b, err := os.ReadFile(p)
			files[strings.TrimPrefix(p, out+string(filepath.Separator))] = string(b)
			return err
		}); err != nil {
			t.Fatal(err)
		}
		return files
	}
	alone := tree(base)
	// Each file: what it holds, and what it must not.
	for f, want := range map[string][2]string{
		"components/edge/certificate.yaml":                      {"  name: edge-self-signed\n", "kind: OriginIssuer"},
		"components/edge/gateway.yaml":                          {"        type: ClusterIP\n", "hostPort"},
		"components/edge/kustomization.yaml":                    {"  - routes.yaml\n", "tunnel.yaml"},
		"components/edge/tunnel.yaml":                           {"no cloudflared", "kind:"},
		"registry/clusters/c1/components/external-dns.yaml":     {"spec.privateEdge", "kind:"},
		"registry/clusters/c1/components/origin-ca-issuer.yaml": {"spec.privateEdge", "kind:"},
		"registry/clusters/c1/components/infrared.yaml":         {"            privateEdge: true\n", "            tunnel:\n"},
	} {
		if !strings.Contains(alone[f], want[0]) || strings.Contains(alone[f], want[1]) {
			t.Errorf("the private edge alone: %s holds no %q, or holds %q:\n%s", f, want[0], want[1], alone[f])
		}
	}
	for _, c := range []struct {
		name   string
		change func(*Data)
	}{
		{"a tunnel of its own", func(d *Data) { d.TunnelID, d.TunnelCredentialsKey = tunnel, "tunnel-saas2" }},
		{"a tunnel beside the nodes' ports, publishing, with hostnames", func(d *Data) {
			d.TunnelID, d.TunnelMode, d.TunnelPublish, d.TunnelHostnames = tunnel, "beside", true, []string{"support.example.org"}
		}},
		{"custom hostnames", func(d *Data) { d.CustomHostnames, d.ACMEEmail = true, "alerts@example.com" }},
	} {
		d := base
		c.change(&d)
		got := tree(d)
		if len(got) != len(alone) {
			t.Errorf("the private edge with %s renders %d files, alone %d", c.name, len(got), len(alone))
		}
		for f, want := range alone {
			if got[f] != want {
				t.Errorf("the private edge with %s: %s is not what the private edge alone renders", c.name, f)
			}
		}
	}
}

// The tenants' store (infrared-docs-internal ADR 0120): off, no file of it
// holds an object; on, this cluster gets it only where it runs CloudNativePG
// for the platform's stores, and each workload cluster with an edge of its own
// gets CloudNativePG and the store, in the AppProject zone-edges.
func TestTenantStores(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "TenantStores": true}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var loaded Data
	if err := mergeDataFile(&loaded, path); err != nil || !loaded.TenantStores {
		t.Fatalf("loaded TenantStores %t, %v", loaded.TenantStores, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "darkshift.cloud",
		InfraredHost: "infrared.darkshift.io", TunnelID: "6ff42ae2-765d-4adf-8112-31c55c1551ef"}
	const apps = "registry/clusters/c1/components/tenant-stores.yaml"
	files := []string{apps, "components/tenant-stores/kustomization.yaml", "components/tenant-stores/cluster.yaml",
		"components/tenant-stores/fence.yaml"}
	render := func(change func(*Data)) map[string]string {
		t.Helper()
		d := base
		change(&d)
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(filepath.Join("..", "..", "template"), out, d); err != nil {
			t.Fatal(err)
		}
		got := map[string]string{}
		for _, f := range append(files, "components/appprojects/appprojects.yaml") {
			b, err := os.ReadFile(filepath.Join(out, f))
			if err != nil {
				t.Fatal(err)
			}
			got[f] = string(b)
		}
		return got
	}
	objects := func(s string) bool {
		for l := range strings.SplitSeq(s, "\n") {
			if l = strings.TrimSpace(l); l != "" && !strings.HasPrefix(l, "#") {
				return true
			}
		}
		return false
	}
	zone := []ZoneEdge{{Cluster: "zone-a", TunnelID: "0a1b2c3d-1111-4222-8333-444455556666"}}

	off := render(func(d *Data) { d.Stores, d.ZoneEdges = true, zone })
	for _, f := range files {
		if objects(off[f]) {
			t.Errorf("with the tenants' store off %s holds an object", f)
		}
	}
	if strings.Contains(off["components/appprojects/appprojects.yaml"], "tenant-stores") {
		t.Error("with the tenants' store off the AppProjects name it")
	}

	// On, with neither the platform's stores nor a workload cluster's edge: the
	// component is there, and no Application points at it.
	if alone := render(func(d *Data) { d.TenantStores = true }); objects(alone[apps]) || !objects(alone["components/tenant-stores/cluster.yaml"]) {
		t.Error("the tenants' store with nowhere to run: want the component and no Application")
	}

	// On this cluster, with the platform's stores; not with CloudNativePG disabled.
	here := render(func(d *Data) { d.TenantStores, d.Stores = true, true })
	if strings.Count(here[apps], "kind: Application") != 1 || !strings.Contains(here[apps], "project: platform\n") ||
		!strings.Contains(here[apps], "path: components/tenant-stores\n") || strings.Contains(here[apps], "finalizers") {
		t.Errorf("on this cluster: %s", here[apps])
	}
	if disabled := render(func(d *Data) { d.TenantStores, d.Stores, d.Disabled = true, true, []string{"cloudnative-pg"} }); objects(disabled[apps]) {
		t.Error("with CloudNativePG disabled the tenants' store is still rendered on this cluster")
	}
	cluster := here["components/tenant-stores/cluster.yaml"]
	for _, want := range []string{"namespace: tenant-stores\n", "- host sameuser all all scram-sha-256\n", "- host all all all reject\n", "instances: 1\n"} {
		if !strings.Contains(cluster, want) {
			t.Errorf("the Cluster lacks %q", want)
		}
	}
	if strings.Contains(cluster, "namespace: stores\n") {
		t.Error("the tenants' Cluster is in the platform's namespace")
	}
	fence := here["components/tenant-stores/fence.yaml"]
	if !strings.Contains(fence, "key: infrared.darkshift.io/zone\n") || strings.Count(fence, "port: 5432\n") != 1 {
		t.Errorf("the fence: %s", fence)
	}

	// On a workload cluster with an edge of its own, without the platform's stores here.
	zones := render(func(d *Data) { d.TenantStores, d.ZoneEdges = true, zone })
	if strings.Count(zones[apps], "kind: Application") != 2 || strings.Count(zones[apps], "project: zone-edges\n") != 2 ||
		strings.Count(zones[apps], "    name: zone-a\n") != 2 || strings.Contains(zones[apps], "kubernetes.default.svc") {
		t.Errorf("on a workload cluster: %s", zones[apps])
	}
	projects := zones["components/appprojects/appprojects.yaml"]
	for _, want := range []string{"      namespace: cnpg-system\n", "      namespace: tenant-stores\n", "https://cloudnative-pg.github.io/charts"} {
		if !strings.Contains(projects, want) {
			t.Errorf("the AppProject zone-edges lacks %q", want)
		}
	}
	// Both: three Applications.
	if both := render(func(d *Data) { d.TenantStores, d.Stores, d.ZoneEdges = true, true, zone }); strings.Count(both[apps], "kind: Application") != 3 {
		t.Errorf("on both: %d Applications", strings.Count(both[apps], "kind: Application"))
	}
}

// The budget of a cluster's own DNS (workspace TODO 1455): GKE runs two kube-dns
// pods with none, so replacing machines can end both at once. This cluster gets
// it where its nodes are Google Cloud's, and each workload cluster with an edge
// of its own whatever the cloud here. It never takes in EKS's CoreDNS, which has
// a budget already: a pod under two can never be evicted.
func TestClusterDNS(t *testing.T) {
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "darkshift.cloud",
		InfraredHost: "infrared.darkshift.io", TunnelID: "6ff42ae2-765d-4adf-8112-31c55c1551ef"}
	zones := []ZoneEdge{{Cluster: "zone-a", TunnelID: "0a1b2c3d-1111-4222-8333-444455556666"},
		{Cluster: "zone-b", TunnelID: "0b1b2c3d-1111-4222-8333-444455556666"}}
	// What render returns: the Applications, the budget and the AppProjects.
	render := func(change func(*Data)) (apps, budget, projects string) {
		t.Helper()
		d := base
		change(&d)
		if err := validate(d); err != nil {
			t.Fatal(err)
		}
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(filepath.Join("..", "..", "template"), out, d); err != nil {
			t.Fatal(err)
		}
		read := func(f string) string {
			b, err := os.ReadFile(filepath.Join(out, f))
			if err != nil {
				t.Fatal(err)
			}
			return string(b)
		}
		return read("registry/clusters/c1/components/cluster-dns.yaml"), read("components/cluster-dns/budget.yaml"),
			read("components/appprojects/appprojects.yaml")
	}
	here := "  project: platform\n"
	there := func(cluster string) string { return "    name: " + cluster + "\n    namespace: kube-system\n" }
	for _, c := range []struct {
		name     string
		change   func(*Data)
		here     int
		clusters []string
	}{
		{"no cloud", func(*Data) {}, 0, nil},
		{"AWS", func(d *Data) { d.Cloud = "aws" }, 0, nil},
		{"Google Cloud", func(d *Data) { d.Cloud = "gcp" }, 1, nil},
		{"Google Cloud, disabled", func(d *Data) { d.Cloud, d.ZoneEdges, d.Disabled = "gcp", zones, []string{"cluster-dns"} }, 0, nil},
		{"zone edges alone", func(d *Data) { d.ZoneEdges = zones }, 0, []string{"zone-a", "zone-b"}},
		{"Google Cloud with zone edges", func(d *Data) { d.Cloud, d.ZoneEdges = "gcp", zones }, 1, []string{"zone-a", "zone-b"}},
	} {
		apps, _, projects := render(c.change)
		if n := strings.Count(apps, "kind: Application\n"); n != c.here+len(c.clusters) || strings.Count(apps, "path: components/cluster-dns\n") != n {
			t.Errorf("%s: %d Applications, want %d, each of components/cluster-dns", c.name, n, c.here+len(c.clusters))
		}
		if strings.Count(apps, here) != c.here || strings.Count(apps, "    server: https://kubernetes.default.svc\n    namespace: kube-system\n") != c.here {
			t.Errorf("%s: this cluster's Application is there %d times, want %d", c.name, strings.Count(apps, here), c.here)
		}
		for _, cluster := range c.clusters {
			if !strings.Contains(apps, there(cluster)) {
				t.Errorf("%s: no Application puts the budget on %s", c.name, cluster)
			}
			// Without this Argo CD refuses the Application.
			if !strings.Contains(projects, "    - name: "+cluster+"\n      namespace: kube-system\n") {
				t.Errorf("%s: the AppProject zone-edges does not let it onto %s", c.name, cluster)
			}
		}
	}
	_, budget, _ := render(func(*Data) {})
	for _, want := range []string{"kind: PodDisruptionBudget\n", "  namespace: kube-system\n", "  maxUnavailable: 1\n", "      k8s-app: kube-dns\n",
		"  unhealthyPodEvictionPolicy: AlwaysAllow\n", "      - key: eks.amazonaws.com/component\n        operator: DoesNotExist\n"} {
		if !strings.Contains(budget, want) {
			t.Errorf("the budget lacks %q", want)
		}
	}
}

// Each workload cluster's own edge (infrared-docs-internal ADR 0104 D2): the
// operator hands ZoneEdges by its Go name, absent is none; they need a gateway
// edge with a platform domain and Infrared's own name, and no private edge;
// each names a workload cluster once, in order, never the management cluster,
// with a tunnel of its own. Rendered, each cluster gets Envoy Gateway and
// components/zone-edge on it by name, in the AppProject zone-edges, with its
// tunnel patched into cloudflared; edge-auth asks Infrared's API at its own
// name; and without them no file of it holds an object.
func TestZoneEdges(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Edge": "gateway", "PlatformDomain": "darkshift.cloud", "InfraredHost": "infrared.darkshift.io", "ZoneEdges": [{"Cluster": "zone-a", "TunnelID": "0a1b2c3d-1111-4222-8333-444455556666"}]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var loaded Data
	if err := mergeDataFile(&loaded, path); err != nil || len(loaded.ZoneEdges) != 1 || loaded.ZoneEdges[0].Cluster != "zone-a" {
		t.Fatalf("loaded ZoneEdges %+v, %v", loaded.ZoneEdges, err)
	}
	const (
		tunnelA = "0a1b2c3d-1111-4222-8333-444455556666"
		tunnelB = "0b1b2c3d-1111-4222-8333-444455556666"
		mgmt    = "6ff42ae2-765d-4adf-8112-31c55c1551ef"
	)
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0", Edge: "gateway", PlatformDomain: "darkshift.cloud",
		InfraredHost: "infrared.darkshift.io", TunnelID: mgmt}
	two := []ZoneEdge{{Cluster: "zone-a", TunnelID: tunnelA}, {Cluster: "zone-b", TunnelID: tunnelB}}
	for _, c := range []struct {
		name          string
		change        func(*Data)
		wantValidated bool
	}{
		{"none", func(*Data) {}, true},
		{"two", func(d *Data) { d.ZoneEdges = two }, true},
		{"on Traefik", func(d *Data) { d.Edge, d.TunnelID, d.ZoneEdges = "traefik", "", two }, false},
		{"without a platform domain", func(d *Data) { d.PlatformDomain, d.ZoneEdges = "", two }, false},
		{"without Infrared's name", func(d *Data) { d.InfraredHost, d.ZoneEdges = "", two }, false},
		{"with the private edge", func(d *Data) { d.TunnelID, d.PrivateEdge, d.ZoneEdges = "", true, two }, false},
		{"out of order", func(d *Data) { d.ZoneEdges = []ZoneEdge{two[1], two[0]} }, false},
		{"twice", func(d *Data) { d.ZoneEdges = []ZoneEdge{two[0], two[0]} }, false},
		{"the management cluster", func(d *Data) { d.ZoneEdges = []ZoneEdge{{Cluster: "c1", TunnelID: tunnelA}} }, false},
		{"a name past 24", func(d *Data) { d.ZoneEdges = []ZoneEdge{{Cluster: strings.Repeat("a", 25), TunnelID: tunnelA}} }, false},
		{"a tunnel in capitals", func(d *Data) { d.ZoneEdges = []ZoneEdge{{Cluster: "zone-a", TunnelID: strings.ToUpper(tunnelA)}} }, false},
		{"the management cluster's tunnel", func(d *Data) { d.ZoneEdges = []ZoneEdge{{Cluster: "zone-a", TunnelID: mgmt}} }, false},
	} {
		d := base
		c.change(&d)
		if err := validate(d); (err == nil) != c.wantValidated {
			t.Errorf("%s: validate = %v, want validated %t", c.name, err, c.wantValidated)
		}
	}

	files := []string{"registry/clusters/c1/components/zone-edges.yaml", "components/zone-edge/kustomization.yaml",
		"components/zone-edge/gateway.yaml", "components/zone-edge/tunnel.yaml", "components/zone-edge/auth.yaml",
		"components/zone-edge/edge-auth.conf",
		"components/zone-edge-critical/kustomization.yaml", "components/zone-edge-critical/quota.yaml",
		"components/zone-metrics/kustomization.yaml", "components/zone-metrics/reader.yaml"}
	render := func(d Data) map[string]string {
		t.Helper()
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(filepath.Join("..", "..", "template"), out, d); err != nil {
			t.Fatal(err)
		}
		got := map[string]string{}
		for _, f := range append(files, "components/appprojects/appprojects.yaml") {
			b, err := os.ReadFile(filepath.Join(out, f))
			if err != nil {
				t.Fatal(err)
			}
			got[f] = string(b)
		}
		return got
	}
	plain := render(base)
	for _, f := range files {
		for l := range strings.SplitSeq(plain[f], "\n") {
			if l = strings.TrimSpace(l); l != "" && !strings.HasPrefix(l, "#") {
				t.Errorf("without zone edges %s holds %q", f, l)
				break
			}
		}
	}
	if strings.Contains(plain["components/appprojects/appprojects.yaml"], "zone-edges") {
		t.Error("without zone edges the AppProject zone-edges is rendered")
	}
	with := base
	with.ZoneEdges = two
	got := render(with)
	apps := got["registry/clusters/c1/components/zone-edges.yaml"]
	for _, z := range two {
		for _, want := range []string{
			"name: zone-edge-" + z.Cluster + "-envoy-gateway\n",
			"name: zone-edge-" + z.Cluster + "\n",
			"    name: " + z.Cluster + "\n    namespace: envoy-gateway-system\n",
			"              value: " + z.TunnelID + "\n",
			// Its kube-state-metrics, read from here (workspace TODO 972).
			"name: zone-metrics-" + z.Cluster + "\n",
			"    name: " + z.Cluster + "\n    namespace: infrared-metrics\n",
		} {
			if !strings.Contains(apps, want) {
				t.Errorf("zone-edges.yaml lacks %q", want)
			}
		}
		if !strings.Contains(got["components/appprojects/appprojects.yaml"], "    - name: "+z.Cluster+"\n      namespace: infrared-metrics\n") {
			t.Errorf("the AppProject zone-edges lacks %s's infrared-metrics", z.Cluster)
		}
		if !strings.Contains(got["components/appprojects/appprojects.yaml"], "    - name: "+z.Cluster+"\n      namespace: envoy-gateway-system\n") {
			t.Errorf("the AppProject zone-edges lacks %s", z.Cluster)
		}
	}
	// Rollouts that fit on the cluster's system nodes (workspace TODO 1123): the controller's and the proxy's add no
	// pod, and the proxy keeps two replicas with a budget of one, so one serves through a rollout or a drain.
	surge0 := "type: RollingUpdate\n%[1]srollingUpdate:\n%[1]s  maxSurge: 0\n%[1]s  maxUnavailable: 1\n"
	if want := "deployment:\n            priorityClassName: system-cluster-critical\n            envoyGateway:\n              strategy:\n                " +
		fmt.Sprintf(surge0, "                "); strings.Count(apps, want) != len(two) {
		t.Errorf("zone-edges.yaml: each cluster's Envoy Gateway controller rolls with maxSurge 0, maxUnavailable 1 (%q):\n%s", want, apps)
	}
	if gw, want := got["components/zone-edge/gateway.yaml"], "replicas: 2\n        strategy:\n          "+
		fmt.Sprintf(surge0, "          ")+"        pod:\n"; !strings.Contains(gw, want) || !strings.Contains(gw, "      envoyPDB:\n        minAvailable: 1\n") {
		t.Errorf("gateway.yaml: the EnvoyProxy keeps 2 replicas, rolls with maxSurge 0, maxUnavailable 1, and a budget of 1 (%q):\n%s", want, gw)
	}
	// Nothing that empties one node takes both proxies, nor both of cloudflared's pods: each of the two asks for a node
	// without the other.
	apart := func(indent string, labels ...string) string {
		s := indent + "affinity:\n" + indent + "  podAntiAffinity:\n" + indent + "    requiredDuringSchedulingIgnoredDuringExecution:\n" +
			indent + "      - labelSelector:\n" + indent + "          matchLabels:\n"
		for _, l := range labels {
			s += indent + "            " + l + "\n"
		}
		return s + indent + "        topologyKey: kubernetes.io/hostname\n"
	}
	for f, want := range map[string]string{
		"components/zone-edge/gateway.yaml": apart("          ", "gateway.envoyproxy.io/owning-gateway-name: edge",
			"gateway.envoyproxy.io/owning-gateway-namespace: envoy-gateway-system"),
		"components/zone-edge/tunnel.yaml": apart("      ", "app.kubernetes.io/name: cloudflared"),
	} {
		if !strings.Contains(got[f], want) {
			t.Errorf("%s: the two replicas never share a node (%q):\n%s", f, want, got[f])
		}
	}
	// The cloud's own pods, replaced on every node by an upgrade, do not take the edge's room first: each of its workloads
	// has the critical class, and the quota without which GKE refuses it there is in place before the first of them.
	for _, f := range []string{"components/zone-edge/gateway.yaml", "components/zone-edge/tunnel.yaml", "components/zone-edge/auth.yaml"} {
		if strings.Count(got[f], " priorityClassName: system-cluster-critical\n") != 1 {
			t.Errorf("%s: its pods are system-cluster-critical:\n%s", f, got[f])
		}
	}
	for app := range strings.SplitSeq(apps, "\n---\n") {
		if controller := strings.Contains(app, "chart: gateway-helm\n"); controller != strings.Contains(app, "      path: components/zone-edge-critical\n") {
			t.Errorf("zone-edges.yaml: the controller's Application, and no other, applies components/zone-edge-critical:\n%s", app)
		}
	}
	if q := got["components/zone-edge-critical/quota.yaml"]; !strings.Contains(q, "kind: ResourceQuota\n") || !strings.Contains(q, "  namespace: envoy-gateway-system\n") ||
		!strings.Contains(q, "    argocd.argoproj.io/sync-wave: \"-1\"\n") ||
		!strings.Contains(q, "      - scopeName: PriorityClass\n        operator: In\n        values: [system-cluster-critical]\n") {
		t.Errorf("quota.yaml: admits the class in the edge's namespace, before the controller:\n%s", q)
	}
	if strings.Count(apps, "project: zone-edges\n") != 6 || strings.Contains(apps, mgmt) {
		t.Errorf("zone-edges.yaml: every Application in zone-edges, and never the management cluster's tunnel:\n%s", apps)
	}
	// The reader may read kube-state-metrics through the proxy, and nothing else.
	if r := got["components/zone-metrics/reader.yaml"]; !strings.Contains(r, `resources: ["services/proxy"]`) ||
		!strings.Contains(r, `resourceNames: ["kube-state-metrics:http"]`) || !strings.Contains(r, `verbs: ["get"]`) ||
		strings.Count(r, "resources:") != 1 {
		t.Errorf("reader.yaml: one rule, get on kube-state-metrics' proxy:\n%s", r)
	}
	if !strings.Contains(got["components/zone-edge/tunnel.yaml"], "            - ZONE_EDGE_TUNNEL\n") ||
		!strings.Contains(got["components/zone-edge/tunnel.yaml"], "service: http://edge.envoy-gateway-system.svc.cluster.local:80") {
		t.Errorf("tunnel.yaml: cloudflared's fifth argument is the placeholder, and it reaches Envoy's Service:\n%s", got["components/zone-edge/tunnel.yaml"])
	}
	if !strings.Contains(got["components/zone-edge/gateway.yaml"], "hostname: \"*.darkshift.cloud\"") {
		t.Error("gateway.yaml: the listener takes *.darkshift.cloud")
	}
	// The one ClientTrafficPolicy, for the Gateway as a whole: a client's own X-Infrared-Checked goes before routing.
	if gw, want := got["components/zone-edge/gateway.yaml"], "  targetRefs:\n    - group: gateway.networking.k8s.io\n      kind: Gateway\n"+
		"      name: edge\n  headers:\n    earlyRequestHeaders:\n      remove:\n        - X-Infrared-Checked\n"; !strings.HasSuffix(gw, want) ||
		strings.Count(gw, "kind: ClientTrafficPolicy\n") != 1 {
		t.Errorf("gateway.yaml: the ClientTrafficPolicy edge drops a client's X-Infrared-Checked, and nothing else (%q):\n%s", want, gw)
	}
	// edge-auth's ConfigMap is kustomize's, named by its contents, so a change to nginx.conf rolls the pods.
	if k := got["components/zone-edge/kustomization.yaml"]; !strings.Contains(k, "configMapGenerator:\n  - name: edge-auth\n") ||
		!strings.Contains(k, "      - nginx.conf=edge-auth.conf\n") || strings.Contains(got["components/zone-edge/auth.yaml"], "kind: ConfigMap") {
		t.Errorf("zone-edge: edge-auth's ConfigMap comes from configMapGenerator alone:\n%s", k)
	}
	// A drain takes one of edge-auth's two pods at a time.
	if a, want := got["components/zone-edge/auth.yaml"], "kind: PodDisruptionBudget\nmetadata:\n  name: edge-auth\n"; !strings.Contains(a, "  replicas: 2\n") ||
		!strings.Contains(a, want) || !strings.Contains(a, "  minAvailable: 1\n  unhealthyPodEvictionPolicy: AlwaysAllow\n") {
		t.Errorf("auth.yaml: edge-auth keeps 2 replicas and a budget of 1 (%q):\n%s", want, a)
	}
	auth := got["components/zone-edge/edge-auth.conf"]
	for _, want := range []string{"proxy_set_header X-Forwarded-Host $host;", "rewrite ^ /api/v1/auth/preview? break;",
		"proxy_set_header Authorization \"\";", "proxy_ssl_verify on;", "proxy_ssl_verify_depth 4;"} {
		if !strings.Contains(auth, want) {
			t.Errorf("edge-auth.conf lacks %q", want)
		}
	}
	// Every check goes over connections to the API that stay open. An address in a variable, or a location without HTTP/1.1
	// and an empty Connection, opens one for each check. The API's address is nginx's to follow then, and a lookup that failed
	// as it started is asked again after resolver_timeout, 30s by default.
	for _, want := range []string{"server infrared.darkshift.io:443 resolve max_fails=0;", "    keepalive 64;\n", "proxy_http_version 1.1;",
		"proxy_set_header Connection \"\";", "proxy_pass https://infrared_api;", "  resolver_timeout 2s;\n"} {
		if !strings.Contains(auth, want) {
			t.Errorf("edge-auth.conf keeps no connection open for the checks: it lacks %q", want)
		}
	}
}

// Valkey, Infrared's API's shared cache (infrared-docs-internal ADR 0122): the
// operator hands Valkey by its Go name, absent is off. Off, no file of it holds
// an object; on, its Application in the layer infrared at wave 41, in the
// namespace infrared-cache under Pod Security restricted; Valkey with no
// persistence, bounded, its password read from a mount and never on its
// command line or in its environment; the fence that admits the API's pods
// alone, on 6379, and lets Valkey out nowhere; and the password copied to the
// API's namespace alone. Disabled leaves out the Application alone.
func TestValkey(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "Valkey": true}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var loaded Data
	if err := mergeDataFile(&loaded, path); err != nil || !loaded.Valkey {
		t.Fatalf("loaded Valkey %t, %v", loaded.Valkey, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	const (
		app   = "registry/clusters/c1/components/valkey.yaml"
		comp  = "components/valkey/"
		creds = comp + "credentials.yaml"
	)
	files := []string{app, comp + "kustomization.yaml", comp + "prepare.yaml", comp + "fence.yaml", comp + "valkey.yaml", creds}
	render := func(change func(*Data)) map[string]string {
		t.Helper()
		d := base
		change(&d)
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(filepath.Join("..", "..", "template"), out, d); err != nil {
			t.Fatal(err)
		}
		got := map[string]string{}
		for _, f := range files {
			b, err := os.ReadFile(filepath.Join(out, f))
			if err != nil {
				t.Fatal(err)
			}
			got[f] = string(b)
		}
		return got
	}
	objects := func(s string) bool {
		for l := range strings.SplitSeq(s, "\n") {
			if l = strings.TrimSpace(l); l != "" && !strings.HasPrefix(l, "#") {
				return true
			}
		}
		return false
	}

	off := render(func(*Data) {})
	for _, f := range files {
		if objects(off[f]) {
			t.Errorf("with Valkey off %s holds an object", f)
		}
	}

	on := render(func(d *Data) { d.Valkey = true })
	for _, f := range files {
		if !objects(on[f]) {
			t.Errorf("with Valkey on %s holds no object", f)
		}
	}
	for _, want := range []string{"  name: valkey\n", "infrared.darkshift.io/layer: infrared\n", `argocd.argoproj.io/sync-wave: "41"`,
		"project: platform\n", "path: components/valkey\n", "namespace: infrared-cache\n",
		"pod-security.kubernetes.io/enforce: restricted\n", "- resources-finalizer.argocd.argoproj.io\n", "- CreateNamespace=true\n"} {
		if !strings.Contains(on[app], want) {
			t.Errorf("the valkey Application lacks %q", want)
		}
	}
	valkey := on[comp+"valkey.yaml"]
	for _, want := range []string{
		"image: docker.io/valkey/valkey:9.2.2-alpine@sha256:", "type: Recreate\n", "replicas: 1\n",
		"--save '' \\\n", "--appendonly no \\\n", "--maxmemory 256mb \\\n", "--maxmemory-policy allkeys-lru\n",
		"printf 'requirepass %s\\n' \"$password\" >/run/valkey/auth.conf\n", "exec valkey-server /run/valkey/auth.conf \\\n",
		"secretName: valkey-auth\n", "medium: Memory\n", "readOnlyRootFilesystem: true\n", "runAsNonRoot: true\n",
		"automountServiceAccountToken: false\n", "name: valkey\n      port: 6379\n",
	} {
		if !strings.Contains(valkey, want) {
			t.Errorf("Valkey lacks %q", want)
		}
	}
	// The password from a mount alone: never an argument, never the environment.
	for _, refused := range []string{"--requirepass", "secretKeyRef", "env:"} {
		if strings.Contains(valkey, refused) {
			t.Errorf("Valkey's password reaches it through %q", refused)
		}
	}
	// Nothing on a disk: no volume at Valkey's working directory.
	if strings.Contains(valkey, "mountPath: /data") {
		t.Error("Valkey has a volume to persist to")
	}
	fence := on[comp+"fence.yaml"]
	if strings.Count(fence, "port: 6379\n") != 1 || !strings.Contains(fence, "kubernetes.io/metadata.name: infrared\n") ||
		!strings.Contains(fence, "app.kubernetes.io/component: api\n") || strings.Count(fence, "kind: NetworkPolicy\n") != 2 ||
		strings.Contains(fence, "\n  egress:") {
		t.Errorf("the fence: %s", fence)
	}
	prepare := on[comp+"prepare.yaml"]
	if !strings.Contains(prepare, "argocd.argoproj.io/hook: PreSync\n") || !strings.Contains(prepare, `resourceNames: ["valkey-auth"]`) ||
		!strings.Contains(prepare, "external-secrets/external-secrets-webhook") {
		t.Errorf("the hook: %s", prepare)
	}
	if !strings.Contains(on[creds], "name: infrared-valkey\n") || !strings.Contains(on[creds], "property: password\n") {
		t.Errorf("the copy: %s", on[creds])
	}

	// The copy lands in Infrared's own namespace alone, whatever it is.
	other := render(func(d *Data) { d.Valkey, d.InfraredNamespace = true, "ir" })
	if !strings.Contains(other[creds], "        - ir\n") || !strings.Contains(other[creds], "  name: infrared-valkey\n  namespace: ir\n") ||
		!strings.Contains(other[comp+"fence.yaml"], "kubernetes.io/metadata.name: ir\n") {
		t.Errorf("in the namespace ir: %s", other[creds])
	}

	// Disabled: the Application alone is left out.
	disabled := render(func(d *Data) { d.Valkey, d.Disabled = true, []string{"valkey"} })
	if objects(disabled[app]) || !objects(disabled[comp+"valkey.yaml"]) {
		t.Error("with valkey disabled: want no Application, and the component still rendered")
	}
}

// Slack for the install's own alerts (workspace TODO 1117): AlertsSlack from a
// data file; off, no receiver, template, copy or store for it; on, the
// receiver slack from the webhook's file, its routes, its template, the copy
// of the key into monitoring and the store admitting monitoring, the message
// linked to the platform org's Incidents with an InfraredHost alone; on with
// the metrics stack left out, no store for it.
func TestAlertsSlack(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data.json")
	if err := os.WriteFile(path, []byte(`{"clusterName": "c1", "AlertsSlack": true}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var loaded Data
	if err := mergeDataFile(&loaded, path); err != nil || !loaded.AlertsSlack {
		t.Fatalf("loaded AlertsSlack %t, %v", loaded.AlertsSlack, err)
	}
	base := Data{ClusterName: "c1", ClusterFlavor: "k3s", OrgName: "platform", GitopsRepoURL: "https://github.com/acme/gitops",
		DefaultBranch: "main", InfraredChartRepo: "ghcr.io/darkshiftio/charts", InfraredChartVersion: "0.1.0",
		InfraredNamespace: "infrared", TemplateVersion: "v0.1.0"}
	const (
		vm    = "registry/clusters/c1/components/victoria-metrics-k8s-stack.yaml"
		store = "components/platform-tokens/store.yaml"
	)
	render := func(change func(*Data)) map[string]string {
		t.Helper()
		d := base
		change(&d)
		out := filepath.Join(t.TempDir(), "out")
		if _, err := Render(filepath.Join("..", "..", "template"), out, d); err != nil {
			t.Fatal(err)
		}
		got := map[string]string{}
		for _, f := range []string{vm, store} {
			b, err := os.ReadFile(filepath.Join(out, f))
			if err != nil {
				t.Fatal(err)
			}
			got[f] = string(b)
		}
		return got
	}
	objects := func(s string) bool {
		for l := range strings.SplitSeq(s, "\n") {
			if l = strings.TrimSpace(l); l != "" && !strings.HasPrefix(l, "#") {
				return true
			}
		}
		return false
	}
	slack := []string{"- name: slack\n", "api_url_file: /etc/vm/secrets/infrared-alerts-slack/url\n", "- infrared_slack=\"true\"\n",
		"infrared-slack.tmpl: |-\n", "secretName: infrared-alerts-slack\n", "property: alerts-slack-webhook\n"}

	off := render(func(*Data) {})
	for _, s := range slack {
		if strings.Contains(off[vm], s) {
			t.Errorf("with Slack off the stack's Application holds %q", s)
		}
	}
	if objects(off[store]) {
		t.Error("with Slack off, on k3s with nothing else, the store holds an object")
	}
	// The rules are every install's: labelled for Slack, they fire nowhere
	// the copy is off.
	for _, want := range []string{"- alert: InfraredGrypeCopyStale\n", "- alert: InfraredGrypeCopyMissing\n"} {
		if !strings.Contains(off[vm], want) {
			t.Errorf("with Slack off the stack's Application lacks %q", want)
		}
	}

	on := render(func(d *Data) { d.AlertsSlack = true })
	for _, s := range slack {
		if !strings.Contains(on[vm], s) {
			t.Errorf("with Slack on the stack's Application lacks %q", s)
		}
	}
	if !objects(on[store]) || !strings.Contains(on[store], "        - monitoring\n") {
		t.Errorf("with Slack on the store does not admit monitoring:\n%s", on[store])
	}
	if strings.Contains(on[vm], "title_link:") {
		t.Error("with no InfraredHost the message links somewhere")
	}

	linked := render(func(d *Data) { d.AlertsSlack, d.InfraredHost = true, "infrared.example.com" })
	if !strings.Contains(linked[vm], "title_link: https://infrared.example.com/incidents?org=platform\n") {
		t.Error("with an InfraredHost the message does not link the platform org's Incidents")
	}

	noVM := render(func(d *Data) { d.AlertsSlack, d.Disabled = true, []string{"victoria-metrics-k8s-stack"} })
	if objects(noVM[store]) {
		t.Error("with Slack on and the metrics stack left out, the store holds an object")
	}
}
