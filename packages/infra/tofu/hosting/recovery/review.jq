# First bootstrap only. Inventory contains Actions secret metadata, never values.
def account_name: if env.TF_VAR_separate_state_account == "true" then "PROJECT_STATE_ACCOUNT_ID" else "CLOUDFLARE_ACCOUNT_ID" end;
def secrets: {
  "github_actions_secret.project": "PROJECT_STATE_PASSPHRASE",
  "github_actions_secret.access": "PROJECT_STATE_ACCESS_KEY_ID",
  "github_actions_secret.secret": "PROJECT_STATE_SECRET_ACCESS_KEY",
  ("github_actions_secret.backend[\"" + account_name + "\"]"): account_name,
  "github_actions_secret.backend[\"STATE_BUCKET\"]": "STATE_BUCKET"
};
def targets: (secrets | keys) + ["cloudflare_r2_bucket.state", "cloudflare_account_token.state", "terraform_data.deployment[0]"];
def absent:
  ($inventory | length) == 1 and ($inventory[0] |
    (.secrets | type == "array") and .total_count == (.secrets | length) and
    ([.secrets[].name | ascii_upcase] | unique | length) == .total_count and
    all(.secrets[]; (.name | type == "string" and length > 0) and
      ((.name | ascii_upcase) as $name | all(secrets[]; . != $name))));
def valid_secret($name):
  .after.repository == (env.TF_VAR_repository | split("/")[1]) and
  .after.secret_name == $name and .after_sensitive.value == true and
  (if $name == "PROJECT_STATE_PASSPHRASE" then .after.value == env.TF_VAR_project_key
   elif $name == "STATE_BUCKET" then .after.value == env.TF_VAR_state_bucket
   elif $name == account_name then .after.value == env.TF_VAR_account_id
   else .after_unknown.value == true and .after.value == null end);
def scoped_token($account; $bucket):
  .after.name == ($bucket + "-backend") and .after.account_id == $account and
  .after_unknown.id == true and .after_unknown.value == true and .after_sensitive.value == true and
  (.after.policies | length) == 1 and
  (.after.policies[0] | .effect == "allow" and .permission_groups == [{id:$permission}] and
    (.resources | fromjson) == {("com.cloudflare.edge.r2.bucket." + $account + "_default_" + $bucket):"*"});
def valid($account; $bucket):
  .address as $address |
  .mode == "managed" and .type == ($address | split(".")[0]) and
  .previous_address == null and .change.importing == null and
  .change.actions == ["create"] and .change.before == null and
  (.change |
    if $address == "cloudflare_r2_bucket.state" then
      .after.name == $bucket and .after.account_id == $account and .after.jurisdiction == "default"
    elif $address == "cloudflare_account_token.state" then scoped_token($account; $bucket)
    elif $address == "terraform_data.deployment[0]" then
      .after_sensitive.triggers_replace.key_hash == true and
      (.after.triggers_replace | .account == $account and .bucket == $bucket and
       .repository == env.TF_VAR_repository and (.key_hash | test("^[a-f0-9]{64}$")))
    else valid_secret(secrets[$address]) end);

try (
  env.TF_VAR_account_id as $account | env.TF_VAR_state_bucket as $bucket |
  .format_version == "1.2" and .errored == false and (.resource_drift // []) == [] and
  (.output_changes // {}) == {} and absent and
  (.variables.manage_backend_settings.value | tostring) == "true" and env.TF_VAR_manage_backend_settings == "true" and
  (.variables.separate_state_account.value | tostring) == (env.TF_VAR_separate_state_account // "false") and
  .variables.account_id.value == $account and .variables.state_bucket.value == $bucket and
  .variables.repository.value == env.TF_VAR_repository and
  .variables.operator_key.value == env.TF_VAR_operator_key and
  .variables.project_key.value == env.TF_VAR_project_key and
  (env.TF_VAR_project_key | test("^[a-f0-9]{96}$")) and env.TF_VAR_project_key != env.TF_VAR_operator_key and
  ($permission | test("^[a-f0-9]{32}$")) and
  ([.checks[].address.to_display] | sort) == ([
    "var.operator_key","var.project_key","var.repository","var.account_id","var.state_bucket",
    "data.cloudflare_account_api_token_permission_groups_list.objects","cloudflare_account_token.state"] | sort) and
  all(.checks[]; .status == "pass" or (.address.to_display == "cloudflare_account_token.state" and .status == "unknown")) and
  ([.resource_changes[].address] | sort) == (targets | sort) and
  all(.resource_changes[]; valid($account; $bucket))
) catch false
