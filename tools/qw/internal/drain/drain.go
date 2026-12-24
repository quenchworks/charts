// Package drain finds PodDisruptionBudgets that no Pod may leave: `kubectl drain`, and with it a cluster upgrade,
// would then wait for ever.
package drain

import (
	"fmt"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"

	"github.com/quenchworks/charts/tools/qw/internal/core"
)

// count turns a budget's number or percentage into Pods; Kubernetes rounds a percentage up.
func count(v any, pods int) int {
	s := fmt.Sprint(v)
	if p, ok := strings.CutSuffix(s, "%"); ok {
		n, _ := strconv.Atoi(p)
		return (pods*n + 99) / 100
	}
	n, _ := strconv.Atoi(s)
	return n
}

// blocked lists the budgets in a rendered chart that let no Pod leave.
func blocked(docs []map[string]any) []string {
	var bad []string
	for _, pdb := range docs {
		if pdb["kind"] != "PodDisruptionBudget" {
			continue
		}
		want, _ := core.Get(pdb, "spec", "selector", "matchLabels").(map[string]any)
		pods := 0
		for _, w := range docs {
			if w["kind"] != "Deployment" && w["kind"] != "StatefulSet" {
				continue
			}
			labels, _ := core.Get(w, "spec", "template", "metadata", "labels").(map[string]any)
			match := true
			for k, v := range want {
				match = match && labels[k] == v
			}
			if !match {
				continue
			}
			if r, ok := core.Get(w, "spec", "replicas").(int); ok {
				pods += r
			} else {
				pods++
			}
		}
		if pods == 0 {
			continue
		}
		free := 1
		if v := core.Get(pdb, "spec", "minAvailable"); v != nil {
			free = pods - count(v, pods)
		} else if v := core.Get(pdb, "spec", "maxUnavailable"); v != nil {
			free = count(v, pods)
		}
		if free < 1 {
			bad = append(bad, fmt.Sprintf("%s: %d Pod(s), none may leave", core.Str(core.Get(pdb, "metadata", "name")), pods))
		}
	}
	return bad
}

// Run renders each chart with its default values.
func Run(charts []string) int {
	if len(charts) == 0 {
		files, _ := filepath.Glob(filepath.Join(core.ChartsRoot, "quench", "*", "Chart.yaml"))
		for _, f := range files {
			charts = append(charts, filepath.Base(filepath.Dir(f)))
		}
	}
	var (
		mu    sync.Mutex
		wg    sync.WaitGroup
		bad   []string
		slots = make(chan struct{}, 8)
	)
	for _, c := range charts {
		wg.Go(func() {
			slots <- struct{}{}
			defer func() { <-slots }()
			core.DepBuild(c)
			dir := filepath.Join("quench", c)
			// some charts need input, or refuse any namespace but their own
			var out, msg string
			var err error
			for _, args := range [][]string{
				nil,
				{"-f", filepath.Join(dir, "ci", "default-values.yaml")},
				{"-n", "kube-system"},
				{"-n", "istio-system"},
				nil, // again: a dropped download leaves the subcharts out
			} {
				if err != nil && args == nil {
					core.DepBuild(c)
				}
				if out, msg, err = core.Helm(append([]string{"template", "r", dir}, args...)...); err == nil {
					break
				}
			}
			mu.Lock()
			defer mu.Unlock()
			if err != nil {
				bad = append(bad, "  "+c+": does not render, so it is not checked: "+strings.Join(strings.Fields(msg), " "))
				return
			}
			for _, b := range blocked(core.Docs(out)) {
				bad = append(bad, "  "+c+": "+b)
			}
		})
	}
	wg.Wait()
	sort.Strings(bad)
	for _, b := range bad {
		fmt.Println(b)
	}
	if len(bad) > 0 {
		fmt.Printf("\n%d problem(s). A budget that blocks kubectl drain: use quench-common.pdb or pdbLimit and leave minAvailable unset.\n", len(bad))
		return 1
	}
	fmt.Printf("%d charts: kubectl drain can end on every one\n", len(charts))
	return 0
}
