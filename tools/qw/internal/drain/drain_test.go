package drain

import (
	"fmt"
	"testing"

	"github.com/quenchworks/charts/tools/qw/internal/core"
)

func TestBlocked(t *testing.T) {
	for _, c := range []struct {
		replicas, limit string
		want            int
	}{
		{"replicas: 1", "minAvailable: 1", 1},
		{"", "minAvailable: 1", 1}, // no replicas means one
		{"replicas: 1", "maxUnavailable: 1", 0},
		{"replicas: 2", "minAvailable: 1", 0},
		{"replicas: 3", "minAvailable: 2", 0},
		{"replicas: 3", "minAvailable: 67%", 1}, // rounds up to 3
		{"replicas: 3", "maxUnavailable: 0", 1},
		{"replicas: 3", "maxUnavailable: 10%", 0},
		{"replicas: 0", "minAvailable: 1", 0},
	} {
		docs := core.Docs(fmt.Sprintf(`
kind: PodDisruptionBudget
metadata: {name: b}
spec: {%s, selector: {matchLabels: {app: a}}}
---
kind: Deployment
spec:
  %s
  template: {metadata: {labels: {app: a, x: y}}}
---
kind: Deployment
spec: {replicas: 5, template: {metadata: {labels: {app: other}}}}
`, c.limit, c.replicas))
		if got := len(blocked(docs)); got != c.want {
			t.Errorf("%q with %q: %d blocked, want %d", c.limit, c.replicas, got, c.want)
		}
	}
}
