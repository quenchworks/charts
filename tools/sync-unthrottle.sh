#!/usr/bin/env bash
# Sync quench/<project> from a release of one of our own projects: chart files from the tag, the catalog image
# pinned by digest, and the ArtifactHub changes from that release's CHANGELOG.md section. The project is the
# script's own name: sync-unoom.sh is a link to this file.
# Usage: tools/sync-<project>.sh <version> [upstream clone, default ../<project>]
set -euo pipefail

name=$(basename "$0" .sh); name=${name#sync-}
ver=${1:?usage: tools/sync-$name.sh <version> [upstream clone]}
up=${2:-../$name}
dst=quench/$name
img=ghcr.io/quenchworks/images/$name

git -C "$up" fetch -q --tags origin main
digest=$(docker buildx imagetools inspect "$img:$ver" --format '{{.Manifest.Digest}}')
[[ $digest == sha256:* ]] || { echo "no catalog image $img:$ver yet"; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "$up" archive "v$ver" "charts/$name" | tar -x -C "$tmp"
# CHANGELOG.md from main: older tags predate it, and a section is dated only after its release
git -C "$up" show origin/main:CHANGELOG.md > "$tmp/CHANGELOG.md"
src=$tmp/charts/$name

# chart files come from upstream as they are; Chart.yaml, README, ci/ and artifacthub-repo.yml stay catalog-owned
rm -rf "$dst/templates" "$dst/crds" "$dst/dashboards"
cp -r "$src/templates" "$src/crds" "$src/dashboards" "$dst/"
cp "$src/values.schema.json" "$dst/"
sed -e "0,/^  tag: .*/s//  tag: \"$ver\"/" \
    -e "0,/^  digest: .*/s//  digest: \"$digest\"   # pinned by the catalog release/" \
    "$src/values.yaml" > "$dst/values.yaml"

changes=$(awk -v h="## ${ver%.*} " 'index($0, h) == 1 {f = 1; next} f && /^## / {exit} f' "$tmp/CHANGELOG.md" |
  awk '/^- /{if (e) print e; e = $0; next} /^  /{sub(/^ +/, " "); e = e $0} END {if (e) print e}' |
  sed -E 's/^- //; s/\*\*//g; s/`//g; s/"/\x27/g; s/^/    - kind: changed\n      description: "/; s/$/"/')
[[ -n $changes ]] || { echo "CHANGELOG.md on main has no '## ${ver%.*} ' section"; exit 1; }

CHANGES="$changes" VER="$ver" DIGEST="$digest" IMG="$img" python3 - "$dst/Chart.yaml" <<'PY'
import os, re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r'(?m)^version: .*', f"version: {os.environ['VER']}", s, count=1)
s = re.sub(r'(?m)^appVersion: .*', f'appVersion: "{os.environ["VER"]}"', s, count=1)
s = re.sub(r'(?m)^(\s+image: ' + re.escape(os.environ['IMG']) + r')@sha256:[0-9a-f]{64}', r'\1@' + os.environ['DIGEST'], s)
s = re.sub(r'(?m)^(  artifacthub\.io/changes: \|\n)(?:    .*\n)+', lambda m: m.group(1) + os.environ['CHANGES'] + '\n', s, count=1)
open(p, 'w').write(s)
PY
echo "$dst -> $ver ($digest)"
