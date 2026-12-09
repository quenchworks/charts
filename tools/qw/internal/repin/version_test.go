package repin

import "testing"

func TestNextVersion(t *testing.T) {
	today = func() int { return 20261209 }
	for _, c := range []struct {
		v    string
		k    bump
		want string
	}{
		{"0.0.32", patch, "1.0.2026120900"}, {"0.0.32", major, "1.0.2026120900"},
		{"1.0.0", patch, "1.0.2026120900"}, {"1.2.3", minor, "1.3.2026120900"}, {"1.2.3", major, "2.0.2026120900"},
		{"1.4.2026120900", patch, "1.4.2026120901"}, {"1.4.2026120801", patch, "1.4.2026120900"},
		{"1.4.2026120900", minor, "1.5.2026120900"},
	} {
		if got := nextVersion(c.v, c.k); got != c.want {
			t.Errorf("nextVersion(%s, %d) = %s, want %s", c.v, c.k, got, c.want)
		}
	}
	if appBump("1.21.4", "1.21.4") != patch || appBump("1.21.4", "1.21.5") != minor || appBump("1.21.4", "2.0.0") != major {
		t.Error("appBump")
	}
	if subBump("0.0.44", "1.0.0") != minor || subBump("1.0.0", "1.0.1") != patch || subBump("1.0.1", "1.1.0") != minor || subBump("1.4.0", "2.0.0") != major {
		t.Error("subBump")
	}
}
