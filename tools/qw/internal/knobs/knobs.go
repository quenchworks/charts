// Package knobs finds charts that offer a common setting in values.yaml and then drop it, or fail to render with it.
package knobs

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"

	"github.com/quenchworks/charts/tools/qw/internal/core"
	"gopkg.in/yaml.v3"
)

// setting -> a value for it, and the text that must then be in a rendered pod
var settings = map[string]struct {
	value any
	mark  string
}{
	"extraArgs":                     {[]any{"--zz.args=1"}, "zz.args"},
	"extraEnvVars":                  {[]any{m{"name": "ZZ_ENV", "value": "1"}}, "ZZ_ENV"},
	"extraEnvVarsCM":                {"zz-env-cm", "zz-env-cm"},
	"extraEnvVarsSecret":            {"zz-env-secret", "zz-env-secret"},
	"extraVolumes":                  {[]any{m{"name": "zz-volume", "emptyDir": m{}}}, "zz-volume"},
	"extraVolumeMounts":             {[]any{m{"name": "zz-volume", "mountPath": "/zz-mount"}}, "/zz-mount"},
	"initContainers":                {[]any{m{"name": "zz-init", "image": "x"}}, "zz-init"},
	"sidecars":                      {[]any{m{"name": "zz-sidecar", "image": "x"}}, "zz-sidecar"},
	"podAnnotations":                {m{"zz-annotation": "1"}, "zz-annotation"},
	"podLabels":                     {m{"zz-label": "1"}, "zz-label"},
	"nodeSelector":                  {m{"zz-node": "1"}, "zz-node"},
	"affinity":                      {m{"podAntiAffinity": m{"requiredDuringSchedulingIgnoredDuringExecution": []any{m{"topologyKey": "zz-affinity"}}}}, "zz-affinity"},
	"tolerations":                   {[]any{m{"key": "zz-toleration", "operator": "Exists"}}, "zz-toleration"},
	"topologySpreadConstraints":     {[]any{m{"maxSkew": 1, "topologyKey": "zz-spread", "whenUnsatisfiable": "ScheduleAnyway"}}, "zz-spread"},
	"priorityClassName":             {"zz-priority", "zz-priority"},
	"schedulerName":                 {"zz-scheduler", "zz-scheduler"},
	"imagePullSecrets":              {[]any{m{"name": "zz-pull"}}, "zz-pull"},
	"terminationGracePeriodSeconds": {54321, "54321"},
	"podSecurityContext":            {m{"fsGroup": 54322}, "54322"},
	"containerSecurityContext":      {m{"runAsUser": 54323}, "54323"},
}

type m = map[string]any

// dropped on purpose: chart -> setting -> why
var allow = map[string]map[string]string{
	"vllm":         {"extraArgs": "its ci values replace the whole command line"},
	"cilium-stack": {"global": "it renders only for kube-system"},
	"mesh-stack":   {"global": "it renders only for istio-system"},
}

func render(chart string, set m) (string, error) {
	d := filepath.Join("quench", chart)
	f, err := os.CreateTemp("", "knobs-*.yaml")
	if err != nil {
		return "", err
	}
	defer os.Remove(f.Name())
	b, _ := yaml.Marshal(set)
	if _, err := f.Write(b); err != nil {
		return "", err
	}
	f.Close()
	args := []string{"template", "t", d}
	if core.FileExists(filepath.Join(core.ChartsRoot, d, "ci", "default-values.yaml")) {
		args = append(args, "-f", filepath.Join(d, "ci", "default-values.yaml"))
	}
	out, errs, err := core.Helm(append(args, "-f", f.Name())...)
	if err != nil {
		return "", fmt.Errorf("%s", strings.TrimSpace(errs))
	}
	return out, nil
}

func check(chart string) (bad []string) {
	var vals m
	_ = yaml.Unmarshal([]byte(core.ReadFile(core.ChartsRoot, "quench", chart, "values.yaml")), &vals)
	core.DepBuild(chart)
	// Helm passes `global` to every subchart, so a schema that refuses it makes the chart unusable as a dependency
	if _, err := render(chart, m{"global": m{}}); err != nil && allow[chart]["global"] == "" {
		bad = append(bad, fmt.Sprintf("%s: global fails: %.200s", chart, strings.ReplaceAll(err.Error(), "\n", " ")))
	}
	all := m{}
	for k, s := range settings {
		def, offered := vals[k]
		_, isMap := def.(m)
		_, wantMap := s.value.(m)
		if offered && allow[chart][k] == "" && (def == nil || isMap == wantMap) {
			all[k] = s.value
			if chart == "cratedb" && k == "extraArgs" {
				all[k] = []any{"-Czz.args=1"} // its schema takes -C only
			}
		}
	}
	if len(all) == 0 {
		return bad
	}
	out, err := render(chart, all)
	for k := range all {
		o := out
		if err != nil { // find the setting that breaks it
			var e error
			if o, e = render(chart, m{k: all[k]}); e != nil {
				bad = append(bad, fmt.Sprintf("%s: %s fails: %.200s", chart, k, strings.ReplaceAll(e.Error(), "\n", " ")))
				continue
			}
		}
		if !strings.Contains(o, settings[k].mark) {
			bad = append(bad, fmt.Sprintf("%s: %s is ignored", chart, k))
		}
	}
	sort.Strings(bad)
	return bad
}

// Run renders every chart with each common setting that its values.yaml offers.
// ponytail: the setting has to reach one pod of the chart, not each of them. Compare per workload when a chart with
// several gets that half right.
func Run(charts []string) int {
	if len(charts) == 0 {
		dirs, _ := filepath.Glob(filepath.Join(core.ChartsRoot, "quench", "*", "values.yaml"))
		for _, d := range dirs {
			charts = append(charts, filepath.Base(filepath.Dir(d)))
		}
	}
	n := 0
	var mu sync.Mutex
	slots := make(chan struct{}, 4)
	var wg sync.WaitGroup
	for _, c := range charts {
		wg.Add(1)
		slots <- struct{}{}
		go func() {
			defer func() { <-slots; wg.Done() }()
			bad := check(c)
			mu.Lock()
			defer mu.Unlock()
			for _, l := range bad {
				fmt.Println("  " + l)
				n++
			}
		}()
	}
	wg.Wait()
	fmt.Printf("%d charts, %d settings that fail or do nothing\n", len(charts), n)
	if n > 0 {
		return 1
	}
	return 0
}
