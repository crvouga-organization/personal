# Short-lived operator access for restoring a snapshot. This separate root
# never owns the database, application role, hosting or production state.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    planetscale = { source = "planetscale/planetscale", version = "= 1.12.0" }
  }
  backend "local" {}
  encryption {
    key_provider "pbkdf2" "local" { passphrase = var.passphrase }
    method "aes_gcm" "local" { keys = key_provider.pbkdf2.local }
    state {
      method   = method.aes_gcm.local
      enforced = true
    }
    plan {
      method   = method.aes_gcm.local
      enforced = true
    }
  }
}

variable "passphrase" {
  type      = string
  sensitive = true
  nullable  = false
  validation {
    condition     = length(trimspace(var.passphrase)) >= 32
    error_message = "Supply a separate random passphrase for the encrypted restore state."
  }
}

variable "organization" { type = string }
variable "database" { type = string }
variable "role_name" {
  type     = string
  nullable = false
  validation {
    condition     = length(trimspace(var.role_name)) > 0 && length(trimspace(var.organization)) > 0 && length(trimspace(var.database)) > 0
    error_message = "Supply the destination organization and database and a dedicated temporary role name."
  }
}
variable "service_token_id" {
  type      = string
  sensitive = true
}
variable "service_token" {
  type      = string
  sensitive = true
}

provider "planetscale" {
  service_token_id = var.service_token_id
  service_token    = var.service_token
}

resource "planetscale_postgres_branch_role" "restore" {
  organization    = var.organization
  database        = var.database
  branch          = "main"
  name            = var.role_name
  inherited_roles = ["postgres"]
}

output "connection" {
  sensitive = true
  value = {
    PGHOST     = planetscale_postgres_branch_role.restore.access_host_url
    PGDATABASE = planetscale_postgres_branch_role.restore.database_name
    PGUSER     = planetscale_postgres_branch_role.restore.username
    PGPASSWORD = planetscale_postgres_branch_role.restore.password
    PGSSLMODE  = "require"
  }
}
