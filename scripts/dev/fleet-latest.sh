#!/bin/sh
# Moves fleet.revision to the head of homelab's default branch.
# homelab is a pinned command (scripts/dev/fleet.sh), not a library dependency.
# This repository always runs the latest homelab; the "homelab latest"
# workflow runs this hourly and auto-merges the result.
#
#   sh scripts/dev/fleet-latest.sh          update the pin (no-op when current)
#   sh scripts/dev/fleet-latest.sh --check  exit 1 when the pin is behind
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
mode=${1:-write}
case "$mode" in write|--check) ;; *) echo 'Usage: fleet-latest.sh [--check]' >&2; exit 2;; esac

repository=$(sed -n 's/.*"repository": *"\([^"]*\)".*/\1/p' "$root/fleet.json" | head -n 1)
[ -n "$repository" ] || { echo 'fleet.json names no source.repository.' >&2; exit 2; }
latest_revision=$(git ls-remote "$repository" HEAD | cut -f1)
case "$latest_revision" in *[!a-f0-9]*|'') echo "Could not resolve the head of $repository." >&2; exit 3;; esac

current_revision=$(tr -d '[:space:]' <"$root/fleet.revision")

echo "fleet.revision      $current_revision -> $latest_revision"
if [ "$current_revision" = "$latest_revision" ]; then
  echo 'homelab pin is current.'
  exit 0
fi
if [ "$mode" = --check ]; then
  echo 'homelab pin is behind the latest homelab. Run: bun run fleet:latest' >&2
  exit 1
fi

printf '%s\n' "$latest_revision" >"$root/fleet.revision"
echo 'homelab pin updated.'
