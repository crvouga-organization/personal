# What application repositories receive to host themselves through the
# platform's reusable workflows. Their states live in a bucket of their own,
# encrypted with a passphrase of their own: a deployment run can never read or
# replace this platform's states.
locals {
  applications = local.config.applications
  zones = merge(
    { for name, domain in local.config.domains : name => domain.existing_zone_id if try(domain.existing_zone_id, null) != null },
    { (local.config.zone) = cloudflare_zone.primary.id }
  )
}

resource "cloudflare_r2_bucket" "application_state" {
  account_id = var.cloudflare_account_id
  name       = local.applications.state_bucket
  lifecycle { prevent_destroy = true }
}

resource "cloudflare_account_token" "application_state" {
  account_id = var.cloudflare_account_id
  name       = "application-state"
  policies = [{
    effect            = "allow"
    permission_groups = [{ id = one(data.cloudflare_api_token_permission_groups_list.r2.result).id }]
    resources         = jsonencode({ "com.cloudflare.edge.r2.bucket.${var.cloudflare_account_id}_default_${cloudflare_r2_bucket.application_state.name}" = "*" })
  }]
}

resource "random_password" "application_state" {
  length  = 64
  special = false
}

output "application_deployer" {
  sensitive = true
  value = {
    RAILWAY_TOKEN                = var.railway_token
    CLOUDFLARE_API_TOKEN         = var.cloudflare_api_token
    CLOUDFLARE_ACCOUNT_ID        = var.cloudflare_account_id
    PLANETSCALE_SERVICE_TOKEN_ID = var.planetscale_service_token_id
    PLANETSCALE_SERVICE_TOKEN    = var.planetscale_service_token
    REGISTRY_USERNAME            = local.config.image_owner
    REGISTRY_PASSWORD            = var.github_token
    RAILWAY_PROJECT_ID           = railway_project.workspace.id
    RAILWAY_ENVIRONMENT_ID       = railway_project.workspace.default_environment.id
    RAILWAY_REGION               = local.config.railway.region
    PRIMARY_ZONE                 = local.config.zone
    ZONES                        = jsonencode(local.zones)
    IMAGE_REPOSITORY_PREFIX      = "ghcr.io/${local.config.image_owner}/${local.config.image_prefix}-"
    POSTGRES_ORGANIZATION        = local.postgres.organization
    POSTGRES_DATABASE            = local.postgres.name
    POSTGRES_BRANCH              = planetscale_postgres_branch.openbao.name
    STATE_BUCKET                 = cloudflare_r2_bucket.application_state.name
    STATE_ENDPOINT               = "https://${var.cloudflare_account_id}.r2.cloudflarestorage.com"
    STATE_ACCESS_KEY_ID          = cloudflare_account_token.application_state.id
    STATE_SECRET_ACCESS_KEY      = sha256(cloudflare_account_token.application_state.value)
    STATE_PASSPHRASE             = random_password.application_state.result
  }
}
