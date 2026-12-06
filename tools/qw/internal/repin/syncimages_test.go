package repin

import "testing"

func TestSyncImages(t *testing.T) {
	old := "ghcr.io/quenchworks/images/tempo@sha256:" + string(make64('a'))
	other := "ghcr.io/quenchworks/images/grafana@sha256:" + string(make64('b'))
	parent := "  artifacthub.io/images: |\n    - name: tempo\n      image: " + old + "\n    - name: grafana\n      image: " + other + "\n"
	sub := "      image: ghcr.io/quenchworks/images/tempo@sha256:" + string(make64('c')) + "\n"
	got := syncImages(parent, sub)
	want := "  artifacthub.io/images: |\n    - name: tempo\n      image: ghcr.io/quenchworks/images/tempo@sha256:" + string(make64('c')) + "\n    - name: grafana\n      image: " + other + "\n"
	if got != want {
		t.Fatalf("got\n%s\nwant\n%s", got, want)
	}
	if syncImages(parent, "no images") != parent {
		t.Fatal("a subchart without images changed the parent")
	}
}

func make64(c byte) []byte {
	b := make([]byte, 64)
	for i := range b {
		b[i] = c
	}
	return b
}
