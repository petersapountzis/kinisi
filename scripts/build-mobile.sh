#!/bin/bash
set -eu
cd "$(dirname "$0")/../ios/bind"
tools="${KINISI_GO_TOOLS:-$PWD/../.tools}"
export GOBIN="$tools" PATH="$tools:$PATH"
version=$(go list -m -f '{{.Version}}' golang.org/x/mobile)
for tool in gomobile gobind; do
  if ! go version -m "$tools/$tool" 2>/dev/null | grep -Fq "$version"; then
    go install "golang.org/x/mobile/cmd/$tool@$version"
  fi
done
gomobile bind -target=ios/arm64,iossimulator/arm64 -iosversion=17.0 -o ../Mobile.xcframework github.com/petersapountzis/kinisi/mobile
