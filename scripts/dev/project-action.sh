#!/usr/bin/env bash
# T3 project actions run from this checkout, without a global personal/ws launcher.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root"
action=${1:-warm}
if [[ $# -gt 0 ]]; then shift; fi
case "$action" in
warm | portfolio | workstation-update | workstation-net-fix | workstation-net-check | workstation-net-fix-check) ;;
*)
  echo "Unknown project action: $action" >&2
  exit 2
  ;;
esac
export PATH="$HOME/.local/bin:$PATH"
# The shared owner reuses installed locked tools and converges dependencies.
# Run it on every invocation so branch/toolchain/lock changes cannot leave stale setup.
bash scripts/dev/bootstrap.sh
run_personal() {
  mise exec -- bun run personal "$@"
}
# Workstation actions are named exactly like the personal command they run.
case "$action" in
warm) ;;
workstation-update) run_personal workstation update --yes ;;
workstation-net-fix) run_personal workstation net fix --yes ;;
workstation-net-check) run_personal workstation net check ;;
workstation-net-fix-check)
  run_personal workstation net fix --yes
  run_personal workstation net check
  ;;
portfolio) mise exec -- bun run portfolio ;;
esac
