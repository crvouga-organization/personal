#!/usr/bin/env bash
# Build only the provider pinned by this operator root, without an install step.
set -euo pipefail
umask 077
cd "$(dirname "$0")/provider"
export GOTOOLCHAIN=go1.27.5 CGO_ENABLED=0 GOFLAGS='' GOWORK=off
platform="$(go env GOOS)_$(go env GOARCH)"
case "$platform" in
  linux_amd64|linux_arm64) ;;
  *) echo 'The operator lock covers Linux amd64 and arm64.' >&2; exit 1 ;;
esac
dest="../.terraform/mirror/operator.local/railway/railwaytoken/1.0.0/$platform"
mkdir -p "$dest"
go mod verify
go build -mod=readonly -buildvcs=false -trimpath -o "$dest/terraform-provider-railwaytoken_v1.0.0" .
