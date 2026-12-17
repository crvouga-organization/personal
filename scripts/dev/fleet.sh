#!/bin/sh
# Runs a homelab command at the pinned revision (fleet.revision) with this
# repository's fleet.json. The fleet code lives in the repository that
# fleet.json names under source.repository; nothing of it is copied here.
# The pin is a commit. homelab is a command, not a library, so this script
# runs that command from a checkout of the pinned commit. Nothing under its
# src/ is imported.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
revision=$(tr -d '[:space:]' <"$root/fleet.revision")
case "$revision" in *[!a-f0-9]*|'') echo 'fleet.revision must hold a full commit SHA.' >&2; exit 2;; esac
[ "${#revision}" = 40 ] || { echo 'fleet.revision must hold a full commit SHA.' >&2; exit 2; }
repository=$(sed -n 's/.*"repository": *"\([^"]*\)".*/\1/p' "$root/fleet.json" | head -n 1)
[ -n "$repository" ] || { echo 'fleet.json names no source.repository.' >&2; exit 2; }
source="$HOME/.local/share/homelab/source"
if [ ! -d "$source/.git" ]; then
  mkdir -p "$(dirname "$source")"
  git clone --quiet "$repository" "$source"
fi
git -C "$source" cat-file -e "$revision^{commit}" 2>/dev/null || git -C "$source" fetch --quiet origin
git -C "$source" cat-file -e "$revision^{commit}" 2>/dev/null || { echo "homelab revision $revision is not in $repository." >&2; exit 4; }
export HOMELAB_REPO="$source" HOMELAB_CONFIG="$root/fleet.json"
command=${1:?Usage: fleet.sh COMMAND [ARGS]}
shift
fleet="$HOME/.local/share/personal/fleet"
if [ "$command" = converge ]; then
  # Never move a machine back to an older homelab. A stale checkout pins an
  # older revision, and its bootstrap installs that revision's mise over the
  # newer one the global config requires, which breaks every mise command on
  # the machine (claude, t3 and converge included). Compared by commit date,
  # since homelab's history may be rewritten.
  applied_at=''
  if [ -e "$fleet/current/.git" ]; then
    applied_at=$(git -C "$fleet/current" show -s --format=%ct HEAD 2>/dev/null || true)
  fi
  pinned_at=$(git -C "$source" show -s --format=%ct "$revision")
  if [ -n "$applied_at" ] && [ "$pinned_at" -lt "$applied_at" ]; then
    applied=$(git -C "$fleet/current" rev-parse HEAD)
    echo "This checkout pins homelab $revision, older than $applied, which this machine already runs." >&2
    echo "Update the checkout (git pull on main, or merge origin/main into this branch), then rerun." >&2
    exit 5
  fi
  # The manager entry point: a clean checkout of the pinned revision.
  exec sh -c "$(git -C "$source" show "$revision:bootstrap/fleet-manager-run.sh")" fleet-manager-run "$revision" "$@"
fi
# Every other command runs from a checkout of the pinned revision that
# converge prepared: the manager's run checkout, or the one applied on a worker.
checkout=''
for candidate in "$fleet/manager-runs/$revision" "$fleet/revisions/$revision"; do
  if [ -d "$candidate/node_modules" ]; then
    checkout=$candidate
    break
  fi
done
[ -n "$checkout" ] || { echo "This machine has no homelab checkout at $revision. Run bun run fleet:sync first; it prepares one." >&2; exit 3; }
cd "$checkout"
export PERSONAL_WORKSPACE="$checkout"
exec mise exec --locked bun -- bun src/cli/cli.ts "$command" "$@"
