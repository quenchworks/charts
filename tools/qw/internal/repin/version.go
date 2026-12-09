package repin

import (
	"fmt"
	"strconv"
	"strings"
	"time"
)

// Chart versions carry meaning (charts README, "Versioning"): major when the app's major
// version moves or values break, minor when the app version moves, patch for a re-pin or a
// fix. The patch is the release date plus a same-day counter, YYYYMMDDNN (1.4.2026120900),
// so a version also tells how fresh its pinned images are. A chart still on 0.x graduates
// to 1.0.<date> on its next release, whatever the change.
type bump int

const (
	patch bump = iota
	minor
	major
)

// today is the release date as YYYYMMDD; a var so tests can pin it.
var today = func() int {
	t := time.Now().UTC()
	return t.Year()*10000 + int(t.Month())*100 + t.Day()
}

func nextVersion(v string, k bump) string {
	n := [3]int{}
	for i, s := range strings.SplitN(strings.TrimSpace(v), ".", 3) {
		n[i], _ = strconv.Atoi(s)
	}
	d := today() * 100
	switch {
	case n[0] == 0:
		return fmt.Sprintf("1.0.%d", d)
	case k == major:
		return fmt.Sprintf("%d.0.%d", n[0]+1, d)
	case k == minor:
		return fmt.Sprintf("%d.%d.%d", n[0], n[1]+1, d)
	}
	// a second release the same day counts up; max keeps it above any older patch
	return fmt.Sprintf("%d.%d.%d", n[0], n[1], max(d, n[2]+1))
}

// appBump classifies an app version move: a new major is major, any other new release minor.
func appBump(old, cur string) bump {
	switch {
	case old == cur:
		return patch
	case part(old, 0) != part(cur, 0):
		return major
	}
	return minor
}

// subBump classifies a subchart move by the subchart's own version: its major is a values
// break under our alias, its minor a new app release. Leaving 0.x is not a break.
func subBump(old, cur string) bump {
	switch {
	case part(old, 0) == "0" && part(cur, 0) != "0":
		return minor
	case part(old, 0) != part(cur, 0):
		return major
	case part(old, 1) != part(cur, 1):
		return minor
	}
	return patch
}

// part is the i-th dot-separated field of a version, "" when it has fewer.
func part(v string, i int) string {
	if f := strings.Split(strings.TrimPrefix(v, "v"), "."); i < len(f) {
		return f[i]
	}
	return ""
}
