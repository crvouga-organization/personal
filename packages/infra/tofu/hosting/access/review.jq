# First delivery only. Keep the input and plan in memory, including on parse errors.
try (
  .variables.credential.value as $input |
  .format_version == "1.2" and .errored == false and (.resource_drift // []) == [] and
  (.output_changes // {}) == {} and
  ([.checks[].address.to_display] | sort) == ["github_actions_secret.release","var.manifest_path","var.operator_key","var.repository"] and
  all(.checks[]; .status == "pass") and
  .variables.operator_key.value == env.TF_VAR_operator_key and
  .variables.repository.value == env.TF_VAR_repository and
  .variables.manifest_path.value == env.TF_VAR_manifest_path and
  (.variables.database_enabled.value | tostring) == env.TF_VAR_database_enabled and
  ($inventory | length) == 1 and ($inventory[0] |
    (.secrets | type == "array") and .total_count == (.secrets | length) and
    ([.secrets[].name | ascii_upcase] | unique | length) == .total_count and
    all(.secrets[]; (.name | type == "string" and length > 0 and ascii_upcase != "RAILWAY_RELEASE"))) and
  ($input == (env.TF_VAR_credential | fromjson)) and
  ($input.token | type == "string" and test("\\S")) and
  (if ($input | has("manifest_sha256")) then $input.manifest_sha256 == $digest
   else env.TF_VAR_database_enabled == "false" end) and
  (.resource_changes | length) == 1 and
  (.resource_changes[0] |
    .address == "github_actions_secret.release" and .mode == "managed" and
    .type == "github_actions_secret" and .previous_address == null and
    .change.importing == null and .change.before == null and
    .change.actions == ["create"] and .change.after.repository == (env.TF_VAR_repository | split("/")[1]) and
    .change.after.secret_name == "RAILWAY_RELEASE" and .change.after_sensitive.value == true and
    (.change.after.value | fromjson) == $input)
) catch false
