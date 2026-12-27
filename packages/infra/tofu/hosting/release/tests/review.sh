#!/usr/bin/env bash
set -euo pipefail

# Convert the mock plan's initial creates into a fixture representing an existing
# state. Keep the actual addresses, mutation variables and checks from OpenTofu.
first=$(jq -es '
  if any(.[]; .type == "diagnostic" and .diagnostic.severity == "error")
    then error([.[] | select(.type == "diagnostic") | .diagnostic.summary] | join(", ")) else . end |
  [ .[] | select(.type=="test_plan" and .["@testrun"]=="approved_release") | .test_plan ] |
  if length == 1 then .[0] else error("Missing mock plan") end')
plan=$(jq -c '
  .prior_state.values.outputs = .planned_values.outputs |
  .resource_changes[] |= (
    .change.before = .change.after |
    .change.actions = (if .name == "regions" then ["no-op"] else ["update"] end)
  )' <<<"$first")
review_release() { jq -e -f review.jq >/dev/null; }
digest=$(sha256sum hosting.json | cut -d' ' -f1)
review_first() {
  env -i HOME="$HOME" PATH="$PATH" TF_VAR_repository=org/site.test TF_VAR_image_owner=example \
    TF_VAR_image_tag=0123456789abcdef0123456789abcdef01234567 \
    TF_VAR_state_passphrase="${TF_VAR_state_passphrase:?}" TF_VAR_credential="$(<fixture.json)" \
    GITHUB_ACTIONS="${1:-false}" jq -e --slurpfile manifest hosting.json --arg digest "$digest" -f review-first.jq >/dev/null
}
review_first <<<"$first"
if review_release <<<"$first" || review_first <<<"$plan" || review_first true <<<"$first"; then
  echo "First release and routine deployment must stay separate." >&2
  exit 1
fi
for patch in \
  '.resource_changes[0].change.actions=["update"]' '.resource_changes[0].change.before={}' \
  '.resource_changes[0].change.after.read_query_variables.serviceId="other"' \
  '.resource_changes[0].change.after.delete_mutation_variables.serviceId="other"' \
  '(.resource_changes[] | select(.name=="regions")).change.after.mutation_variables.multiRegionConfig="{}"' \
  '(.resource_changes[] | select(.name=="settings")).change.after.mutation_variables.healthcheckPath="/other"' \
  '.resource_changes[0].change.importing.id="other"' 'del(.resource_changes[0])' \
  '.variables.credential.value.domain_id="other"' '.checks[0].status="unknown"' \
  '.prior_state.values.root_module.child_modules=[{resources:[{mode:"managed"}]}]' \
  '.resource_drift=.resource_changes' '.prior_state.values.outputs=.planned_values.outputs'; do
  if jq "$patch" <<<"$first" | review_first; then
    echo "Unsafe first release accepted for $patch" >&2
    exit 1
  fi
done

review_release <<<"$plan"
jq '.resource_changes[].change.actions=["no-op"]' <<<"$plan" | review_release

for patch in \
  '.errored=true' '.format_version="unsupported"' 'del(.checks)' \
  '.checks[0].status="fail"' '.checks[0].status="unknown"' \
  '.prior_state.values.outputs.project_id.value="other"' \
  '.planned_values.outputs.services.value.web.hostname="other.example.test"' \
  '.planned_values.outputs.services.value.web.image="other"' \
  '.variables.repository.value="org/other"' '.variables.credential.value.environment_id="other"' \
  '.resource_changes[0].change.before.read_query_variables.serviceId="other"' \
  '.resource_changes[0].change.after.mutation_variables.serviceId="other"' \
  '(.resource_changes[] | select(.name=="image")).change.after.mutation_variables.image="other"' \
  '(.resource_changes[] | select(.name=="regions")).change.actions=["update"]' \
  '.resource_changes[0].mode="data"' '.resource_changes[0].address="railway_project.this"' \
  '.resource_changes[0].change.actions=["create"]' '.resource_changes[0].change.actions=["delete"]' \
  '.resource_changes[0].change.actions=["delete","create"]' '.resource_changes[0].change.actions=["forget"]' \
  '.resource_changes[0].change.importing.id="other"' '.resource_changes[0].previous_address="other"' \
  '.resource_drift=[.resource_changes[0]] | .resource_drift[0].change.actions=["delete"]' \
  '.resource_changes += [.resource_changes[0]]' 'del(.resource_changes[0])'; do
  if jq "$patch" <<<"$plan" | review_release; then
    echo "Unsafe release accepted for $patch" >&2
    exit 1
  fi
done
