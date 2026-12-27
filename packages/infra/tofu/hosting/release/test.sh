#!/usr/bin/env bash
# Work on source files only. Never initialize a project backend or read its state.
set -euo pipefail
cd "$(dirname "$0")"
unset TF_DATA_DIR TF_VAR_credential
export TF_VAR_state_passphrase=offline-only-fixture-for-encryption-tests
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work"/{rollout,tests}
cp {main,variables,encryption,versions,binding}.tf {review,review-first,scope}.jq .terraform.lock.hcl "$work/"
cp rollout/{main.tf,regions.tf,service.tftest.hcl,.terraform.lock.hcl} "$work/rollout/"
cp tests/{review.sh,release.tftest.hcl} "$work/tests/"
cd "$work"

single='{"token":"fixture","token_id":"11111111-1111-4111-8111-111111111111","project_id":"22222222-2222-4222-8222-222222222222","environment_id":"33333333-3333-4333-8333-333333333333","service_id":"44444444-4444-4444-8444-444444444444","domain_id":"55555555-5555-4555-8555-555555555555"}'
public=$(cat <<'JSON'
{"$schema":"./hosting.schema.json","services":{"web":{"build":{},"hostname":"web.example.test","port":8080,"env":{"PORT":"8080"}}}}
JSON
)
echo "$public" > hosting.json
echo "$single" > fixture.json

tofu fmt -check -recursive
for root in . rollout; do
  tofu -chdir="$root" init -backend=false -input=false -lockfile=readonly
  tofu -chdir="$root" validate
done
tofu -chdir=rollout test
tofu test -verbose -json | bash tests/review.sh

jq '.services.docs = {build:{},hostname:"docs.example.test",port:80,env:{PORT:"80"}}' <<<"$public" > hosting.json
jq '.services = {web:{service_id,domain_id},docs:{service_id:"66666666-6666-4666-8666-666666666666",domain_id:"77777777-7777-4777-8777-777777777777"}} | del(.service_id,.domain_id)' <<<"$single" > fixture.json
tofu test -verbose -json | bash tests/review.sh

expect_rejected_plan() {
  local report
  if report=$(tofu test -json); then
    echo "Unsafe release plan accepted for $1" >&2
    exit 1
  fi
  jq -es 'any(.[]; .type=="diagnostic" and .diagnostic.summary=="Module output value precondition failed")' <<<"$report" >/dev/null
}

for edit in '.services.web.env.MODE="production"' '.services.web.secrets=["API_KEY"]' \
            '.services.web |= (.secrets=["API_KEY"] | .env.MODE="production")' \
            '.services.web |= (del(.hostname) | .health_path="/ready")'; do
  jq "$edit" <<<"$public" > hosting.json
  echo "$single" > fixture.json
  expect_rejected_plan "missing digest for $edit"
  jq --arg hash "$(sha256sum hosting.json | cut -d' ' -f1)" '.manifest_sha256=$hash' <<<"$single" > fixture.json
  tofu test -verbose -json | bash tests/review.sh
done

echo "$single" > fixture.json
for edit in '.disabled=true' '.services.web.hostname="other.example.test"' '.services.web.env.PORT="9090"' \
            '.services.web |= (.port=9090 | .env.PORT="9090")' '.services.web.aliases=[]' \
            '.services.web.image="other"' 'del(.services.web.build)'; do
  jq "$edit" <<<"$public" > hosting.json
  expect_rejected_plan "$edit"
done
echo "$public" > hosting.json
for field in service_id domain_id project_id environment_id; do
  jq --arg field "$field" '.[$field]="00000000-0000-4000-8000-000000000000"' <<<"$single" > fixture.json
  expect_rejected_plan "wrong $field"
done
echo "Release mock plans and both review policies passed."
