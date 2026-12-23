# The generic contract application repositories use (packages/infra/app):
#   secret/platform/{dev,prd}       values the platform provides to every app
#   secret/platform/deployer        credentials of the reusable app workflow
#   secret/apps/<owner>/<repo>/*    values each repository owns and maintains
#   secret/registry/apps/<owner>/<repo>  what the repository hosts, for health checks
# Access is scoped by the GitHub OIDC repository claim, so nothing here names
# an application.
locals {
  platform_keys = [
    "DATABASE_URL", "S3_ENDPOINT", "S3_REGION", "S3_BUCKET", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY",
    "OTEL_EXPORTER_OTLP_ENDPOINT", "OTEL_EXPORTER_OTLP_HEADERS", "OTEL_RESOURCE_ATTRIBUTES",
  ]
  applications = local.config.applications
  # Every alias of the platform repository's owner (see local.github_owners).
  platform_workflows = { for name, file in { app = local.applications.workflow, stack = local.applications.stack_workflow } : name => join(",", [
    for owner in local.github_owners : "${owner}/${split("/", local.config.github.infra_repo)[1]}/${file}@${local.applications.ref}"
  ]) }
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
  mount     = vault_mount.secret.path
  name      = "platform/deployer"
  data_json = jsonencode(data.terraform_remote_state.foundation.outputs.application_deployer)
  lifecycle { prevent_destroy = true }
}

locals {
  application_policies = {
    # The reusable app workflow on a default branch: deploys one repository.
    app-deploy = <<-HCL
      path "${vault_mount.secret.path}/data/platform/deployer" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/platform/+" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/metadata/platform/handoff" { capabilities = ["list"] }
      path "${vault_mount.secret.path}/data/platform/handoff/*" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/metadata/platform/handoff/*" { capabilities = ["delete"] }
      path "${vault_mount.secret.path}/data/apps/${local.repository_path}/*" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/registry/apps/${local.repository_path}" { capabilities = ["create", "update", "read"] }
      path "${vault_mount.secret.path}/metadata/registry/apps/${local.repository_path}" { capabilities = ["read"] }
      path "auth/token/lookup-self" { capabilities = ["read"] }
    HCL
    # Any job of a repository: its own development values.
    app-ci = <<-HCL
      path "${vault_mount.secret.path}/data/platform/dev" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/apps/${local.repository_path}/dev" { capabilities = ["read"] }
      path "auth/token/lookup-self" { capabilities = ["read"] }
    HCL
    # Any workflow on a repository's default branch (migrations, live checks):
    # its own values and the shared ones, never the deployer credentials.
    app-release = <<-HCL
      path "${vault_mount.secret.path}/data/platform/dev" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/platform/prd" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/apps/${local.repository_path}/*" { capabilities = ["read"] }
      path "auth/token/lookup-self" { capabilities = ["read"] }
    HCL
    # The reusable stack workflow on a default branch: runs a repository's own
    # OpenTofu root, which owns its documents under its own path.
    stack = <<-HCL
      path "${vault_mount.secret.path}/data/platform/deployer" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/platform/+" { capabilities = ["read"] }
      path "${vault_mount.secret.path}/data/apps/${local.repository_path}/*" { capabilities = ["create", "update", "read", "delete"] }
      path "${vault_mount.secret.path}/metadata/apps/${local.repository_path}/*" { capabilities = ["read", "list", "delete"] }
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
  for_each = {
    app-deploy  = { claims = { job_workflow_ref = local.platform_workflows.app, ref_type = "branch" }, ttl = 3600 }
    app-ci      = { claims = {}, ttl = 900 }
    app-release = { claims = { ref = join(",", [for branch in local.applications.default_branches : "refs/heads/${branch}"]), ref_type = "branch" }, ttl = 900 }
    stack       = { claims = { job_workflow_ref = local.platform_workflows.stack, ref_type = "branch" }, ttl = 3600 }
  }
  backend                 = vault_jwt_auth_backend.github.path
  role_name               = each.key
  role_type               = "jwt"
  user_claim              = "repository"
  claim_mappings          = { repository = "repository" }
  bound_audiences         = [local.vault_addr]
  bound_claims_type       = "glob"
  bound_claims            = merge({ repository = local.repository_claim }, each.value.claims)
  token_policies          = [each.key]
  token_ttl               = each.value.ttl
  token_max_ttl           = each.value.ttl * 2
  token_no_default_policy = true
  depends_on              = [vault_generic_endpoint.application_policy]
}
