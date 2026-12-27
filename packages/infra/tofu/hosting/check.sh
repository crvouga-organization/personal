#!/usr/bin/env bash
# Offline hosting checks. Work from source copies so test initialization can
# never reconfigure an operator's backend or open a deployment state.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar --exclude=.terraform --exclude='*.tfstate*' --exclude='*.tfplan' --exclude='*.tfvars*' \
  --exclude='*.backend.json' --exclude=hosting.json -cf - . | tar -C "$work" -xf -
cd "$work"
unset TF_DATA_DIR TF_CLI_ARGS TF_CLI_ARGS_init
for key in state_passphrase routing_key passphrase apex_passphrase database_key operator_key; do
  export "TF_VAR_$key=offline-only-fixture-for-encryption-tests-$key"
done
for root in compute routing routing/private apex database restore recovery access retire; do
  tofu -chdir="$root" init -backend=false -input=false -lockfile=readonly
  tofu -chdir="$root" validate
  if [[ $root != retire ]]; then tofu -chdir="$root" test; fi
done
tofu -chdir=edge init -backend=false -input=false -lockfile=readonly
python3 -I edge/gateway-test.py
python3 -I edge/edge-test.py
bash retire/test.sh
python3 recovery/test-operators.py
bash issuance/build.sh
tofu -chdir=issuance init -backend=false -input=false -lockfile=readonly -plugin-dir="$work/issuance/.terraform/mirror"
tofu -chdir=issuance validate
(
  cd issuance/provider
  export GOTOOLCHAIN=go1.27.5 GOWORK=off
  go vet ./...
  go test -count=1 ./...
)
bash release/test.sh
python3 -B test-hosting.py
