mock_provider "github" {}
mock_provider "cloudflare" {
  mock_data "cloudflare_account_api_token_permission_groups_list" {
    defaults = { result = [{ name = "Workers R2 Storage Bucket Item Write", id = "object-write", scopes = [] }] }
  }
  mock_resource "cloudflare_account_token" {
    defaults = { id = "00000000000000000000000000000002", value = "test-only-object-credential" }
  }
}

variables {
  repository              = "group/sample.site"
  account_id              = format("%032x", 1)
  state_bucket            = "sample-state"
  operator_key            = "test-only-independent-operator-key"
  project_key             = format("%096x", 3)
  manage_backend_settings = false
}

run "existing_recovery" {
  command = plan
  assert {
    condition = (
      length(terraform_data.deployment) == 0 && length(github_actions_secret.backend) == 0 &&
      cloudflare_r2_bucket.state.name == var.state_bucket &&
      cloudflare_r2_bucket.state.jurisdiction == "default" &&
      cloudflare_r2_bucket.state.account_id == var.account_id &&
      cloudflare_account_token.state.account_id == var.account_id &&
      cloudflare_account_token.state.name == "${var.state_bucket}-backend" &&
      one(cloudflare_account_token.state.policies).effect == "allow" &&
      one(one(cloudflare_account_token.state.policies).permission_groups).id == "object-write" &&
      one(cloudflare_account_token.state.policies).resources == jsonencode({
        "com.cloudflare.edge.r2.bucket.${var.account_id}_default_${var.state_bucket}" = "*"
      })
    )
    error_message = "Keep the existing addresses and limit the token to this bucket's objects."
  }
  assert {
    condition = (
      github_actions_secret.project.secret_name == "PROJECT_STATE_PASSPHRASE" &&
      github_actions_secret.project.value == var.project_key &&
      github_actions_secret.access.secret_name == "PROJECT_STATE_ACCESS_KEY_ID" &&
      github_actions_secret.access.value == format("%032x", 2) &&
      github_actions_secret.secret.secret_name == "PROJECT_STATE_SECRET_ACCESS_KEY" &&
      github_actions_secret.secret.value == sha256("test-only-object-credential") &&
      alltrue([for item in [github_actions_secret.project, github_actions_secret.access, github_actions_secret.secret] :
        item.repository == "sample.site" && issensitive(item.value)
      ])
    )
    error_message = "Deliver only the project passphrase and derived S3 credentials to this repository."
  }
}

run "new_backend" {
  command = plan
  variables { manage_backend_settings = true }
  assert {
    condition = (
      terraform_data.deployment[0].triggers_replace.key_hash == sha256(var.project_key) &&
      terraform_data.deployment[0].triggers_replace.repository == var.repository &&
      length(github_actions_secret.backend) == 2 && alltrue([
        for name, value in { STATE_BUCKET = var.state_bucket, CLOUDFLARE_ACCOUNT_ID = var.account_id } :
        github_actions_secret.backend[name].repository == "sample.site" &&
        github_actions_secret.backend[name].secret_name == name &&
        github_actions_secret.backend[name].value == value
      ])
    )
    error_message = "Pin a new installation and deliver both backend settings."
  }
}

run "no_wildcards" {
  command = plan
  variables { state_bucket = "*" }
  expect_failures = [var.state_bucket]
}

run "independent_keys" {
  command = plan
  variables { operator_key = format("%096x", 3) }
  expect_failures = [var.project_key]
}

run "no_account_wide_permission" {
  command = plan
  override_data {
    target = data.cloudflare_account_api_token_permission_groups_list.objects
    values = { result = [{ id = "admin", name = "Workers R2 Storage Write", scopes = [] }] }
  }
  expect_failures = [data.cloudflare_account_api_token_permission_groups_list.objects]
}
