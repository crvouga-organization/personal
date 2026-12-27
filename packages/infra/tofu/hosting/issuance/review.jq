# Inputs are independently recorded operator metadata. Print a boolean only.
def matches:
  .project_id == $project and .environment_id == $environment and .name == $name;
def uuid: type == "string" and test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$");
.errored == false and (.resource_drift // []) == [] and
# On destroy OpenTofu 1.13 leaves the input validation unknown. Recheck
# the same constraint directly, including the exact independent key.
.variables.operator_key.value == env.TF_VAR_operator_key and
(.variables.operator_key.value | type == "string" and (gsub("^\\s+|\\s+$"; "") | length >= 32)) and
(.output_changes // {}) == {} and (.checks | length) == 1 and
all(.checks[];
    .address.kind == "var" and .address.to_display == "var.operator_key" and
    (.status == "pass" or ($phase == "revoke" and .status == "unknown"))) and
($project | uuid) and ($environment | uuid) and
($name | test("^release-[a-z0-9][a-z0-9-]{0,55}$")) and
.variables.project_id.value == $project and .variables.environment_id.value == $environment and
.variables.name.value == $name and (.resource_changes | length) == 1 and
(.resource_changes[0] |
  .mode == "managed" and .address == "railwaytoken_project.release" and
  .type == "railwaytoken_project" and .provider_name == "operator.local/railway/railwaytoken" and
  .previous_address == null and .change.importing == null and
  (.change |
    if $phase == "issue" then
      $id == "" and .actions == ["create"] and .before == null and
      (.after | matches) and .after_unknown.id == true and
      .after_unknown.token == true and .after_sensitive.token == true
    elif $phase == "verify" then
      ($id | uuid) and .actions == ["no-op"] and (.before | matches) and
      .before.id == $id and .before == .after and
      (.before.token | type == "string" and length > 0) and
      .before_sensitive.token == true and .after_sensitive.token == true
    elif $phase == "revoke" then
      ($id | uuid) and .actions == ["delete"] and (.before | matches) and
      .before.id == $id and .after == null
    else false end))
