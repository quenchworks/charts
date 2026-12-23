// Package restart finds charts whose pods keep an old configuration after helm upgrade.
package restart

import (
	"fmt"
	"path/filepath"
	"regexp"
	"sort"

	"github.com/quenchworks/charts/tools/qw/internal/core"
)

var (
	configMap = regexp.MustCompile(`(?m)^kind: ConfigMap\s*$`)
	longLived = regexp.MustCompile(`(?m)^kind: (Deployment|StatefulSet|DaemonSet)\s*$`)
	uses      = regexp.MustCompile(`configMap:|configMapRef:|configMapKeyRef:`)
	checksum  = regexp.MustCompile(`checksum/`)

	// charts that are right without a checksum, and why
	fine = map[string]string{
		"argocd":                 "watches it",
		"argo-workflows":         "watches it",
		"ingress-nginx":          "watches it",
		"kyverno":                "watches it",
		"metallb":                "watches it",
		"tekton":                 "watches it",
		"clickhouse":             "a fixed TLS proxy config",
		"couchdb":                "a fixed TLS proxy config",
		"elasticsearch":          "a fixed TLS proxy config",
		"excalidraw":             "a fixed TLS proxy config",
		"httpd":                  "a fixed TLS proxy config",
		"it-tools":               "a fixed TLS proxy config",
		"it-tools-sharevb":       "a fixed TLS proxy config",
		"opensearch":             "a fixed TLS proxy config",
		"quickwit":               "a fixed TLS proxy config",
		"tika":                   "a fixed TLS proxy config",
		"dragonfly":              "a fixed script",
		"forgejo":                "a fixed script",
		"mariadb":                "scripts that form the cluster once",
		"mongodb":                "scripts that form the cluster once",
		"mysql":                  "scripts that form the cluster once",
		"postgresql":             "settings of a new HA cluster, and a restart fails over",
		"timescaledb":            "settings of a new HA cluster, and a restart fails over",
		"vault":                  "a restart seals it, so that is the operator's call",
		"knative-operator":       "no values in it",
		"kubeflow-trainer":       "no values in it",
		"kueue":                  "no values in it",
		"node-feature-discovery": "no values in it",
		"volcano":                "no values in it",
	}
)

// Run fails when a chart renders a ConfigMap that its own long-lived pods use, and nothing in the pod template changes
// with it: helm upgrade then reports success while the old configuration keeps running.
// ponytail: reads the templates as text, so one checksum covers a chart with several ConfigMaps. Render with a changed
// value per ConfigMap when a chart gets that half right.
func Run() int {
	dirs, _ := filepath.Glob(filepath.Join(core.ChartsRoot, "quench", "*", "templates"))
	sort.Strings(dirs)
	bad := 0
	for _, d := range dirs {
		chart := filepath.Base(filepath.Dir(d))
		var has, long, use, sum bool
		files, _ := filepath.Glob(filepath.Join(d, "*"))
		more, _ := filepath.Glob(filepath.Join(d, "*", "*"))
		for _, f := range append(files, more...) {
			t := core.ReadFile(f)
			has = has || configMap.MatchString(t)
			long = long || longLived.MatchString(t)
			use = use || uses.MatchString(t)
			sum = sum || checksum.MatchString(t)
		}
		if has && long && use && !sum && fine[chart] == "" {
			fmt.Printf("  %s: a changed ConfigMap does not restart its pods\n", chart)
			bad++
		}
	}
	fmt.Printf("%d charts, %d keep an old configuration\n", len(dirs), bad)
	if bad > 0 {
		return 1
	}
	return 0
}
