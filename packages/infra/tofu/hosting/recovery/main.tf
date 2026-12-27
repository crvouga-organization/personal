# Operator only. Deployment jobs have no access to this local state.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    cloudflare = { source = "cloudflare/cloudflare", version = "= 5.26.0" }
    github     = { source = "integrations/github", version = "= 6.13.0" }
  }
  backend "local" {}
  encryption {
    key_provider "pbkdf2" "operator" { passphrase = var.operator_key }
    method "aes_gcm" "operator" { keys = key_provider.pbkdf2.operator }
    state {
      method   = method.aes_gcm.operator
      enforced = true
    }
    plan {
      method   = method.aes_gcm.operator
      enforced = true
    }
  }
}

variable "operator_key" {
  type      = string
  sensitive = true
  nullable  = false
  validation {
    condition     = length(trimspace(var.operator_key)) >= 32
    error_message = "Provide an independent operator passphrase."
  }
}

variable "project_key" {
  type      = string
  sensitive = true
  nullable  = false
  validation {
    condition     = can(regex("^[a-f0-9]{96}$", var.project_key)) && var.project_key != var.operator_key
    error_message = "Supply a separate 48-byte project key in lowercase hex."
  }
}

variable "repository" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]*/[a-z0-9]+([._-]+[a-z0-9]+)*$", var.repository))
    error_message = "Use the approved owner/repository."
  }
}

provider "github" { owner = split("/", var.repository)[0] }

resource "github_actions_secret" "project" {
  repository  = split("/", var.repository)[1]
  secret_name = "PROJECT_STATE_PASSPHRASE"
  value       = var.project_key
  lifecycle { prevent_destroy = true }
}
