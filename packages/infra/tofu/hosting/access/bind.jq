# For first delivery, pipe the verified issuance state directly into this filter.
# Capture stdout in memory. Never print it or persist it as plaintext.
def uuid: type == "string" and test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$");
try (
  select(($binding | length) == 1 and ($manifest | length) == 1) |
  select(($manifest[0] | has("disabled") or has("edge")) | not) |
  $binding[0] as $b | $manifest[0].services as $services |
  select($b.repository == env.TF_VAR_repository and ($b.repository | type == "string") and
    ($b.services | keys) == ($services | keys) and ($services | length) > 0 and
    ($digest | test("^[a-f0-9]{64}$")) and (env.TF_VAR_database_enabled | IN("true","false"))) |
  .values.root_module.resources | select(length == 1) | .[0] |
  select(.address == "railwaytoken_project.release" and .mode == "managed" and
    .provider_name == "operator.local/railway/railwaytoken" and .sensitive_values.token == true) |
  .values | select(.id == $id and (.id | uuid) and .name == env.TF_VAR_name and
    .project_id == $b.project_id and .environment_id == $b.environment_id and
    (.project_id | uuid) and (.environment_id | uuid) and (.token | type == "string" and test("\\S"))) |
  ($b.services | map_values({service_id,domain_id})) as $pairs |
  select(all($pairs[]; (.service_id | uuid) and (.domain_id | uuid))) |
  {token, token_id:.id, project_id, environment_id} +
  (if ($pairs | length) == 1 then $pairs[] else {services:$pairs} end) +
  (if env.TF_VAR_database_enabled == "true" or any($services[]; has("secrets") or (has("hostname") | not) or (.env | keys) != ["PORT"])
   then {manifest_sha256:$digest} else {} end)
) catch empty
