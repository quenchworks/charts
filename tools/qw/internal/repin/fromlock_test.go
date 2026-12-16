package repin

import (
	"strings"
	"testing"
)

func TestLineAndVersionLess(t *testing.T) {
	for _, c := range []struct{ v, want string }{{"1.9.6", "1.9"}, {"v2.50.10", "2.50"}, {"19", "19"}, {"2026.10.2", "2026.10"}, {"18.6", "18"}, {"17.12", "17"}} {
		if got := line(c.v); got != c.want {
			t.Errorf("line(%q) = %q, want %q", c.v, got, c.want)
		}
	}
	if !versionLess("1.9.6", "1.9.10") || versionLess("1.10.0", "1.9.9") || !versionLess("4.12.27", "4.12.29") {
		t.Error("versionLess compares parts numerically")
	}
}

func TestScanLock(t *testing.T) {
	m := map[string]built{}
	scanLock(`apps:
  flux-helm-controller:
    image: x
    versions:
      - version: 1.6.5
        digest: sha256:`+zeros+`
`, m)
	if b := m["sha256:"+zeros]; b.app != "flux-helm-controller" || b.version != "1.6.5" {
		t.Errorf("scanLock = %+v", b)
	}
}

const zeros = "0000000000000000000000000000000000000000000000000000000000000000"

func TestFollowAppVersion(t *testing.T) {
	c := "name: fleetbase\nversion: 1.1.1\nappVersion: \"0.9.4\"\n"
	if got := followAppVersion(c, "0.9.4", "0.9.5"); !strings.Contains(got, "appVersion: \"0.9.5\"\n") {
		t.Fatalf("not moved: %q", got)
	}
	if got := followAppVersion("appVersion: 2.9.5\n", "1.9.5", "1.9.6"); got != "appVersion: 2.9.5\n" {
		t.Fatalf("moved a product appVersion: %q", got)
	}
}

func TestMainImageInlineMapValues(t *testing.T) {
	values := `image: { repository: ghcr.io/quenchworks/images/suricata, digest: "sha256:` + zeros + `" }` + "\n"
	chart := "artifacthub.io/images: |\n    - name: suricata\n      image: ghcr.io/quenchworks/images/suricata@sha256:" + zeros + "\n"
	if got := mainImage(values, chart); got != "suricata" {
		t.Fatalf("mainImage = %q, want suricata", got)
	}
}
