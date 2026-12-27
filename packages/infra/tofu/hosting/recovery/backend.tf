# Only the operator has account access. The runner gets bucket-scoped S3 access.
provider "cloudflare" {}

variable "account_id" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.account_id))
    error_message = "Supply the state bucket owner's account ID."
  }
}

variable "state_bucket" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.state_bucket))
    error_message = "Supply the exact dedicated R2 bucket name."
  }
}

resource "cloudflare_r2_bucket" "state" {
  account_id   = var.account_id
  name         = var.state_bucket
  jurisdiction = "default"
  lifecycle { prevent_destroy = true }
}

data "cloudflare_account_api_token_permission_groups_list" "objects" {
  account_id = var.account_id
  name       = "Workers R2 Storage Bucket Item Write"
  lifecycle {
    postcondition {
      condition     = length(self.result) == 1 && alltrue([for group in self.result : group.name == self.name])
      error_message = "Expected only the single-bucket object permission."
    }
  }
}

resource "cloudflare_account_token" "state" {
  account_id = var.account_id
  name       = "${var.state_bucket}-backend"
  policies = [{
    effect            = "allow"
    permission_groups = [{ id = one(data.cloudflare_account_api_token_permission_groups_list.objects.result).id }]
    resources         = jsonencode({ "com.cloudflare.edge.r2.bucket.${var.account_id}_default_${cloudflare_r2_bucket.state.name}" = "*" })
  }]
  lifecycle {
    prevent_destroy = true
    postcondition {
      condition     = can(regex("^[0-9a-f]{32}$", self.id)) && try(length(self.value) > 0, false)
      error_message = "Restore operator state if the original credential is missing."
    }
  }
}

resource "github_actions_secret" "access" {
  repository  = github_actions_secret.project.repository
  secret_name = "PROJECT_STATE_ACCESS_KEY_ID"
  value       = cloudflare_account_token.state.id
  lifecycle { prevent_destroy = true }
}

resource "github_actions_secret" "secret" {
  repository  = github_actions_secret.project.repository
  secret_name = "PROJECT_STATE_SECRET_ACCESS_KEY"
  value       = sha256(cloudflare_account_token.state.value)
  lifecycle { prevent_destroy = true }
}
