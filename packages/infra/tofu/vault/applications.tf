# Historical allocations retained during migration (packages/infra/app).
# Existing KV documents and backups are retained for operator recovery.
# Only the manual retirement workflow can read the deployment document.
locals {
  # A retirement never publishes an image. Keep the document bounded even
  # while foundation and Vault are running different revisions.
  retirement_keys = [
    "RAILWAY_TOKEN", "CLOUDFLARE_API_TOKEN", "PLANETSCALE_SERVICE_TOKEN_ID", "PLANETSCALE_SERVICE_TOKEN",
    "RAILWAY_PROJECT_ID", "RAILWAY_ENVIRONMENT_ID", "RAILWAY_REGION", "PRIMARY_ZONE", "ZONES",
    "IMAGE_REPOSITORY_PREFIX", "POSTGRES_ORGANIZATION", "POSTGRES_DATABASE", "POSTGRES_BRANCH",
    "STATE_BUCKET", "STATE_ENDPOINT", "STATE_ACCESS_KEY_ID", "STATE_SECRET_ACCESS_KEY", "STATE_PASSPHRASE",
  ]
  platform_keys = [
    "DATABASE_URL", "S3_ENDPOINT", "S3_REGION", "S3_BUCKET", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY",
    "OTEL_EXPORTER_OTLP_ENDPOINT", "OTEL_EXPORTER_OTLP_HEADERS", "OTEL_RESOURCE_ATTRIBUTES",
  ]
  applications = local.config.applications
  retirement_workflow = join(",", [
    for owner in local.github_owners : "${owner}/${split("/", local.config.github.infra_repo)[1]}/${local.applications.workflow}@${local.applications.ref}"
  ])
  repository_claim = join(",", [for owner in local.github_owners : "${owner}/*"])
  repository_path  = "{{identity.entity.aliases.${vault_jwt_auth_backend.github.accessor}.metadata.repository}}"
}

resource "vault_kv_secret_v2" "platform" {
  for_each  = toset(local.vault.kv.configs)
  mount     = vault_mount.secret.path
  name      = "platform/${each.key}"
  data_json = jsonencode({ for key in local.platform_keys : key => local.managed_values[each.key][key] if contains(keys(local.managed_values[each.key]), key) })
  lifecycle { prevent_destroy = true }
}

resource "vault_kv_secret_v2" "deployer" {
  mount = vault_mount.secret.path
  name  = "platform/deployer"
  data_json = jsonencode({
    for key in local.retirement_keys : key => data.terraform_remote_state.foundation.outputs.application_deployer[key]
  })
  lifecycle { prevent_destroy = true }
}

locals {
  application_policies = {
    # Default-branch retirement operates on the caller’s adopted state.
    app-deploy = <<-HCL
      path "${vault_mount.secret.path}/data/platform/deployer" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/registry/apps/${local.repository_path}" { capabilities = ["create", "update", "read"] }
      path "${vault_mount.secret.path}/metadata/registry/apps/${local.repository_path}" { capabilities = ["read", "update"] }
      path "auth/token/lookup-self" { capabilities = ["read"] }
    HCL
  }
}

# A repository claim is always <owner>/<repo>, and OpenBao refuses a templated
# substitution containing "/" unless the policy allows it; vault_policy cannot
# set that flag, so the policies are written directly. Wildcards stay
# forbidden, and the value comes only from GitHub's signed repository claim.
resource "vault_generic_endpoint" "application_policy" {
  for_each             = local.application_policies
  path                 = "sys/policies/acl/${each.key}"
  ignore_absent_fields = true
  data_json            = jsonencode({ policy = each.value, allow_slashes_in_identity_templates = true })
}

removed {
  from = vault_policy.application
  lifecycle { destroy = false }
}

resource "vault_jwt_auth_backend_role" "application" {
  for_each          = local.application_policies
  backend           = vault_jwt_auth_backend.github.path
  role_name         = each.key
  role_type         = "jwt"
  user_claim        = "repository"
  claim_mappings    = { repository = "repository" }
  bound_audiences   = [local.vault_addr]
  bound_claims_type = "glob"
  bound_claims = {
    repository       = local.repository_claim
    job_workflow_ref = local.retirement_workflow
    event_name       = "workflow_dispatch"
    ref_type         = "branch"
    ref              = join(",", [for branch in local.applications.default_branches : "refs/heads/${branch}"])
  }
  token_policies          = [each.key]
  token_ttl               = 3600
  token_max_ttl           = 7200
  token_no_default_policy = true
  depends_on              = [vault_generic_endpoint.application_policy]
}
