# Operator only, after independently verifying that the release backend is empty.
# jq -e --slurpfile manifest hosting.json --arg digest "$(sha256sum hosting.json | cut -d' ' -f1)" -f review-first.jq
include "scope" {search:"./"};

def initial($expected; $services):
  $expected[.address] as $target |
  $services[$target.name] as $service |
  .change.actions == ["create"] and .change.before == null and
  .change.after.delete_mutation_variables == (
    if $target.op == "settings" then $target.ids else {serviceId:$target.ids.serviceId} end) and
  .change.after.mutation_variables == ($target.ids +
    if $target.op == "image" then {image:$target.image}
    elif $target.op == "regions" then {multiRegionConfig:"{\"us-west2\":{\"numReplicas\":1}}"}
    else {
      drainingSeconds:"null", healthcheckTimeout:"null", sleepApplication:"true", startCommand:"null",
      healthcheckPath:(if $service.health_check == false then "null" else $service.health_path // "/" end)
    } end);

try (
  ($manifest | length) == 1 and env.GITHUB_ACTIONS != "true" and
  (. as $plan |
   $manifest[0].services as $services |
   (env.TF_VAR_credential | fromjson) as $credential |
   operations($services; .variables) as $expected |
   (.variables.credential.value | with_entries(select(.value != null))) == $credential and
   .variables.repository.value == env.TF_VAR_repository and
   .variables.image_owner.value == env.TF_VAR_image_owner and
   .variables.image_tag.value == env.TF_VAR_image_tag and
   .variables.state_passphrase.value == env.TF_VAR_state_passphrase and
   (if $credential.manifest_sha256 != null then $credential.manifest_sha256 == $digest
    else all($services[]; .hostname != null and (has("secrets") | not) and (.env | keys) == ["PORT"]) end) and
   (.prior_state.values.outputs // {}) == {} and
   all(.prior_state.values.root_module | recurse(.child_modules[]?) | .resources[]?;
     .mode == "data" and .type == "graphql_query" and .name == "binding") and
   (.resource_drift // []) == [] and
   (.output_changes | keys) == ["project_id","services"] and
   all(.output_changes[]; .actions == ["create"] and .before == null) and
   all($services | keys[]; . as $name |
     $plan.planned_values.outputs.services.value[$name].health_path == ($services[$name].health_path // "/")) and
   scoped($services; $expected) and
   all(.resource_changes[]; initial($expected; $services)))
) catch false
