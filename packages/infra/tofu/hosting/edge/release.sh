#!/usr/bin/env bash
# Invoked only in the platform checkout. No caller code or generated commands.
set -euo pipefail
umask 077
unset TF_LOG TF_LOG_PROVIDER TF_LOG_CORE TF_LOG_PATH TF_VAR_target_version
: "${TF_VAR_revision:?}" "${TF_VAR_state_passphrase:?}" "${AWS_ACCESS_KEY_ID:?}" "${AWS_SECRET_ACCESS_KEY:?}"
: "${CLOUDFLARE_API_TOKEN:?}" "${DIGITALOCEAN_TOKEN:?}"
[[ "$STATE_ACCOUNT" =~ ^[0-9a-f]{32}$ && "$STATE_BUCKET" =~ ^[a-z0-9-]{3,63}$ ]]
[[ "$TF_VAR_revision" =~ ^[0-9a-f]{40}$ && "$GITHUB_SHA" == "$TF_VAR_revision" ]]
trap 'rm -f *.tfplan *.auto.tfvars.json backend.backend.json tofu.log' EXIT
python3 -I inspect_edge.py discover > edge.auto.tfvars.json
zone=$(jq -er .zone_id edge.auto.tfvars.json)
python3 -I gateway.py "$zone" > gateway.auto.tfvars.json
# Rules are text modules. Do not also publish them as ordinary static files.
mv build/assets/{_headers,_redirects} build/
jq -n '{
  bucket: env.STATE_BUCKET, key: "edge.tfstate", region: "auto",
  endpoints: {s3: ("https://" + env.STATE_ACCOUNT + ".r2.cloudflarestorage.com")},
  skip_credentials_validation: true, skip_region_validation: true,
  skip_requesting_account_id: true, skip_metadata_api_check: true,
  use_path_style: true, use_lockfile: true
}' > backend.backend.json

# Provider diagnostics may include bindings. Keep raw logs off the console.
operate() {
  if ! tofu "$1" -no-color "${@:2}" >tofu.log 2>&1; then
    echo "::error::OpenTofu $1 failed. Check the encrypted state and provider readback before retrying."
    grep -E '^Error: ' tofu.log | cut -d: -f2 | grep -Ex ' (Invalid configuration|Resource instance managed by newer provider version|Provider produced inconsistent result after apply|Error acquiring the state lock|Resource already managed by OpenTofu|Import block target does not exist|Cannot import non-existent remote object)' || true
    exit 1
  fi
}

plan() {
  operate plan -input=false -parallelism=1 -lock-timeout=10m "-out=$1.tfplan"
  tofu show -json "$1.tfplan" | python3 -I review.py "$1"
}

apply_reviewed() {
  head=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/$GITHUB_REF_NAME" --jq .object.sha)
  [[ "$head" == "$GITHUB_SHA" ]] || { echo "::error::Superseded release"; exit 1; }
  operate apply -input=false -parallelism=1 -lock-timeout=10m "$1.tfplan"
}

operate init -input=false -lockfile=readonly -backend-config=backend.backend.json
plan stage
apply_reviewed stage
candidate=$(tofu show -json | jq -er --arg sha "$TF_VAR_revision" '
  [.values.root_module.resources[] | select(.type=="cloudflare_worker_version" and .index==$sha) | .values.id]
  | if length==1 then .[0] else error("Expected one candidate") end')
python3 -I inspect_edge.py stage "$candidate"
export TF_VAR_target_version="$candidate"
plan promote
python3 -I gateway.py "$zone" | cmp - gateway.auto.tfvars.json
python3 -I inspect_edge.py stage "$candidate"
apply_reviewed promote
unset TF_VAR_target_version
for delay in 0 5 10 20 30 60; do
  sleep "$delay"
  if python3 -I inspect_edge.py live "$candidate"; then
    python3 -I gateway.py "$zone" | cmp - gateway.auto.tfvars.json
    python3 -I inspect_edge.py inventory > edge.auto.tfvars.json
    plan verify
    exit 0
  fi
done
echo "::error::The activated version or public relay failed verification."
exit 1
