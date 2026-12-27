# The original recovery states own the bucket, token and three PROJECT_STATE_*
# entries. A new state also owns the backend location and pins its identity.
variable "manage_backend_settings" {
  description = "Set true for a new backend. Preserve this ownership decision for the lifetime of the state."
  type        = bool
  nullable    = false
}

# Some applications already own an account setting for their own runtime.
variable "separate_state_account" {
  type     = bool
  default  = false
  nullable = false
}

resource "terraform_data" "deployment" {
  count = var.manage_backend_settings ? 1 : 0
  triggers_replace = {
    repository = var.repository
    account    = var.account_id
    bucket     = var.state_bucket
    key_hash   = sha256(var.project_key)
  }
  lifecycle { prevent_destroy = true }
}

resource "github_actions_secret" "backend" {
  for_each = var.manage_backend_settings ? {
    (var.separate_state_account ? "PROJECT_STATE_ACCOUNT_ID" : "CLOUDFLARE_ACCOUNT_ID") = var.account_id
    STATE_BUCKET                                                                        = cloudflare_r2_bucket.state.name
  } : {}
  repository  = github_actions_secret.project.repository
  secret_name = each.key
  value       = each.value
  lifecycle { prevent_destroy = true }
}
