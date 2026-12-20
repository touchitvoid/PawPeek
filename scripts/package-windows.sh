#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

name=$(cat APP_NAME)
version=$(cat VERSION)
repository=${UPDATE_REPOSITORY-$(cat UPDATE_REPOSITORY 2>/dev/null || true)}
[[ $name =~ ^[A-Za-z][A-Za-z0-9-]*$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid APP_NAME or VERSION" >&2; exit 1; }
if [[ -n $repository ]]; then
    [[ $repository =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || { echo "Invalid UPDATE_REPOSITORY" >&2; exit 1; }
fi
mkdir -p dist
for arch in amd64 arm64; do
    resource="windows/pawpeek_windows_${arch}.syso"
    [[ ! -e "$resource" ]] || { echo "Resource already exists: $resource" >&2; exit 1; }
    trap 'if [[ -f "$resource" ]]; then rm -- "$resource"; fi' EXIT
    go run github.com/akavel/rsrc@v0.10.2 -arch "$arch" -ico assets/PawPeek.ico -o "$resource"
    label=$arch
    if [[ $arch == amd64 ]]; then label=x64; fi
    output="dist/$name-Windows-$label.exe"
    GOOS=windows GOARCH="$arch" CGO_ENABLED=0 go build -trimpath -buildvcs=false \
        -ldflags="-s -w -H=windowsgui -X main.appName=$name -X main.version=$version -X main.repository=$repository" \
        -o "$output" ./windows
    rm -- "$resource"
    trap - EXIT
    echo "$output"
done
