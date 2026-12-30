#!/bin/bash
# Runs inside the image build as `runner`: bake Go, Atlas, modules and build/lint caches.
# Paths must match what jobs use, or the caches miss.
set -euo pipefail
work=~/actions/_work
repo=$work/TubeFlow/TubeFlow
mkdir -p "$repo" && tar -xzf "$1" -C "$repo" --strip-components=1 && cd "$repo"

# Install a toolchain where actions/setup-go looks before downloading.
install_go() {
  local dir=$work/_tool/go/$1
  [[ -e $dir/x64.complete ]] && return
  mkdir -p "$dir/x64"
  curl -fsSL --retry 5 --retry-all-errors -o /tmp/go.tgz "https://dl.google.com/go/go$1.linux-amd64.tar.gz"
  echo "$(curl -fsSL --retry 5 --retry-all-errors "https://dl.google.com/go/go$1.linux-amd64.tar.gz.sha256")  /tmp/go.tgz" | sha256sum -c -
  tar -xzf /tmp/go.tgz -C "$dir/x64" --strip-components=1
  touch "$dir/x64.complete"
  rm /tmp/go.tgz
}
# The latest release, so a version bump finds it already there; and the one
# go.mod pins, which is what jobs run and therefore what gets the warm caches.
latest=$(curl -fsSL --retry 5 --retry-all-errors 'https://go.dev/VERSION?m=text' | sed -n '1s/^go//p')
ver=$(awk '$1=="go"{print $2}' go.mod)
install_go "$latest"
install_go "$ver"
echo "go: latest $latest, go.mod $ver"
tc=$work/_tool/go/$ver
export PATH=$tc/x64/bin:$PATH GOTOOLCHAIN=local

# Atlas, at the version the repo pins. Jobs only check it, so failing here is fatal.
atlas=$(sed -nE 's/^[[:space:]]*ATLAS_VERSION[=:][[:space:]]*"?(v[0-9.]+)"?.*/\1/p' \
  $(ls scripts/install-atlas.sh .github/workflows/ci.yml 2>/dev/null) | sed -n 1p)
url=https://release.ariga.io/atlas/atlas-linux-amd64-${atlas:?no ATLAS_VERSION found}
curl -fsSL --retry 5 --retry-all-errors -o /tmp/atlas "$url"
echo "$(curl -fsSL --retry 5 --retry-all-errors "$url.sha256")  /tmp/atlas" | sha256sum -c -
install -m 755 /tmp/atlas /usr/local/bin/atlas
rm /tmp/atlas
atlas version

dsv=$(awk '$1=="DATASTAR_VERSION:"{print $2; exit}' .github/workflows/ci.yml)
if [[ -n $dsv ]]; then
  curl -fsSL --retry 5 --retry-all-errors "https://cdn.jsdelivr.net/gh/starfederation/datastar@$dsv/bundles/datastar.js" -o static/datastar.js
fi

go mod download
# Warming is best effort: a broken main must not block the runner, OS and Go
# refresh. build.sh repeats these lines in its own output.
set +e
trap 'echo "warm: FAILED: $BASH_COMMAND"' ERR
go tool templ generate
go tool sqlc generate
make fmt build lint vulncheck check-inline-handlers
# Compile and link every test binary without running any.
go test -exec true ./...
go test -tags screenshottest -exec true ./internal/screenshot/

du -sh ~/.cache ~/go/pkg/mod "$tc"
cd ~ && rm -rf "$work/TubeFlow"
