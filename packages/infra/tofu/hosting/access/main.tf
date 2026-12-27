# Operator only. Deployment jobs have no access to this local state.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    github = { source = "integrations/github", version = "= 6.13.0" }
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

variable "repository" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]*/[a-z0-9]+([._-]+[a-z0-9]+)*$", var.repository))
    error_message = "Use the approved owner/repository."
  }
}

variable "manifest_path" {
  validation {
    condition     = try(jsondecode(file(var.manifest_path)).disabled, false) == false && !can(jsondecode(file(var.manifest_path)).edge)
    error_message = "Only enabled container services may be provisioned here."
  }
  description = "Path to the caller's exact tracked hosting.json at the approved revision."
  type        = string
  nullable    = false
}

variable "database_enabled" {
  description = "The operator record determines database ownership, which may be absent from hosting.json."
  type        = bool
  nullable    = false
}

locals {
  services      = jsondecode(file(var.manifest_path)).services
  service_names = keys(local.services)
  require_digest = var.database_enabled || anytrue([
    for service in local.services : can(service.secrets) || !can(service.hostname) || length(service.env) != 1
  ])
  multiple   = length(local.service_names) > 1
  has_digest = can(var.credential.manifest_sha256)
  fields = concat(
    ["token", "token_id", "project_id", "environment_id"],
    local.multiple ? ["services"] : ["service_id", "domain_id"],
    local.has_digest ? ["manifest_sha256"] : []
  )
  bindings = try([for name in local.service_names :
    local.multiple ? var.credential.services[name] : {
      service_id = var.credential.service_id
      domain_id  = var.credential.domain_id
    }
  ], [])
}

# Preserve the exact JSON shape. Converting to an object with optional fields
# would insert null keys and silently discard unknown credential fields.
variable "credential" {
  type      = any
  sensitive = true
  nullable  = false
}

provider "github" { owner = split("/", var.repository)[0] }

resource "github_actions_secret" "release" {
  repository  = split("/", var.repository)[1]
  secret_name = "RAILWAY_RELEASE"
  value       = jsonencode(var.credential)
  lifecycle {
    prevent_destroy = true
    precondition {
      condition = try(
        toset(keys(var.credential)) == toset(local.fields) &&
        var.credential.token == tostring(var.credential.token) && length(trimspace(var.credential.token)) > 0 &&
        length(local.bindings) > 0 &&
        (local.multiple ? keys(var.credential.services) == local.service_names : true) &&
        alltrue([for s in local.bindings : toset(keys(s)) == toset(["service_id", "domain_id"])]) &&
        length(distinct([for s in local.bindings : s.service_id])) == length(local.service_names) &&
        length(distinct([for s in local.bindings : s.domain_id])) == length(local.service_names) &&
        alltrue([for id in concat(
          [var.credential.token_id, var.credential.project_id, var.credential.environment_id],
          flatten([for s in local.bindings : [s.service_id, s.domain_id]])
        ) : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))]),
      false)
      error_message = "Provide a verified token and one unique service and domain binding per manifest service."
    }
    precondition {
      condition     = local.has_digest ? var.credential.manifest_sha256 == filesha256(var.manifest_path) : !local.require_digest
      error_message = "Database, secret, custom environment and separately routed releases require manifest_sha256. Any supplied digest must match the exact hosting.json bytes."
    }
  }
}
