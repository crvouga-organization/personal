# One independent operator state per project, environment and issuance.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    railwaytoken = {
      source  = "operator.local/railway/railwaytoken"
      version = "= 1.0.0"
    }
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
  nullable  = false
  sensitive = true
  validation {
    condition     = length(trimspace(var.operator_key)) >= 32
    error_message = "Use a separate, backed-up operator key."
  }
}

variable "project_id" { type = string }
variable "environment_id" { type = string }
variable "name" { type = string }

resource "railwaytoken_project" "release" {
  project_id     = var.project_id
  environment_id = var.environment_id
  name           = var.name
}

# Keep the one-time token out of root outputs. Only encrypted operator state
# holds it. An imported metadata record cannot be used to deliver a credential.
