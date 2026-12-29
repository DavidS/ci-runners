#!/bin/bash
# Runs inside the image build as `runner`: bake Go, modules and build/lint caches.
# Paths must match what jobs use, or the caches miss.
set -euo pipefail
work=~/actions/_work
repo=$work/TubeFlow/TubeFlow
mkdir -p "$repo" && tar -xzf "$1" -C "$repo" && cd "$repo"

# Where actions/setup-go looks before downloading.
ver=$(awk '$1=="go"{print $2}' go.mod)
tc=$work/_tool/go/$ver
mkdir -p "$tc/x64"
curl -fsSL -o /tmp/go.tgz "https://dl.google.com/go/go$ver.linux-amd64.tar.gz"
echo "$(curl -fsSL "https://dl.google.com/go/go$ver.linux-amd64.tar.gz.sha256")  /tmp/go.tgz" | sha256sum -c -
tar -xzf /tmp/go.tgz -C "$tc/x64" --strip-components=1
touch "$tc/x64.complete"
rm /tmp/go.tgz
export PATH=$tc/x64/bin:$PATH GOTOOLCHAIN=local

dsv=$(awk '$1=="DATASTAR_VERSION:"{print $2; exit}' .github/workflows/ci.yml)
if [[ -n $dsv ]]; then
  curl -fsSL "https://cdn.jsdelivr.net/gh/starfederation/datastar@$dsv/bundles/datastar.js" -o static/datastar.js
fi

go mod download
go tool templ generate
go tool sqlc generate
make fmt build lint vulncheck check-inline-handlers
# Compile and link every test binary without running any.
go test -exec true ./...
go test -tags screenshottest -exec true ./internal/screenshot/

du -sh ~/.cache ~/go/pkg/mod "$tc"
cd ~ && rm -rf "$work/TubeFlow"
