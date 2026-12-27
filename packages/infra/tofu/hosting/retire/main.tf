# One-time, operator-only cleanup of redundant repository secret copies.
# No secret value is available from the provider, even during import.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    github = { source = "integrations/github", version = "= 6.13.0" }
  }
  backend "local" {}
  encryption {
    key_provider "pbkdf2" "operator" { passphrase = var.passphrase }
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

variable "passphrase" {
  type      = string
  sensitive = true
  validation {
    condition     = length(trimspace(var.passphrase)) >= 32
    error_message = "Supply an independent state key."
  }
}

variable "purpose" {
  type = string
  validation {
    condition     = contains(["database", "dispatch", "publishing", "backend", "registry", "docker", "dns", "railway"], var.purpose)
    error_message = "Select one documented retirement group."
  }
}

locals {
  groups = {
    database   = ["PLANETSCALE_ORGANIZATION", "PLANETSCALE_SERVICE_TOKEN", "PLANETSCALE_SERVICE_TOKEN_ID"]
    dispatch   = ["DEPLOY_DISPATCH_TOKEN"]
    publishing = ["DEPLOY_DISPATCH_TOKEN", "GHCR_TOKEN"]
    backend    = ["STATE_ACCESS_KEY_ID", "STATE_SECRET_ACCESS_KEY"]
    registry   = ["GHCR_PUBLISH_TOKEN"]
    docker     = ["DOCKER_PASSWORD", "DOCKER_USERNAME"]
    dns        = ["CLOUDFLARE_API_TOKEN"]
    railway    = ["RAILWAY_TOKEN"]
  }
}

variable "repository" {
  type = string
  validation {
    # Provider initialization must also validate the selected copies and
    # passphrase during a destroy plan, before any remote deletion.
    condition = (
      can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", var.repository)) &&
      try(toset(keys(var.copies)) == toset(local.groups[var.purpose]), false) &&
      length(trimspace(var.passphrase)) >= 32
    )
    error_message = "Supply the exact destination, the complete selected group and the operator key."
  }
}

variable "copies" {
  description = "Confirmed unused repository secret names and their recorded UTC modification times."
  type        = map(string)
  validation {
    condition = (
      try(toset(keys(var.copies)) == toset(local.groups[var.purpose]), false) &&
      alltrue([for stamp in values(var.copies) : can(timecmp(stamp, stamp))])
    )
    error_message = "Provide only the exact reviewed credential group with valid timestamps."
  }
}

locals {
  name = split("/", var.repository)[1]
}
provider "github" { owner = split("/", var.repository)[0] }

import {
  for_each = var.copies
  to       = github_actions_secret.unused[each.key]
  id       = "${local.name}:${each.key}"
}

resource "github_actions_secret" "unused" {
  for_each    = var.copies
  repository  = local.name
  secret_name = each.key
  # Required by the provider schema. GitHub never returns a secret value.
  # The import gate rejects every write, including replacement or creation.
  value = ""
  lifecycle { ignore_changes = [value] }
}
