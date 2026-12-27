# Operator-only ownership transfer. Application releases never apply this root.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    cloudflare = { source = "cloudflare/cloudflare", version = "= 5.26.0" }
  }
}

provider "cloudflare" {}

variable "apex_passphrase" {
  sensitive = true
  nullable  = false
  type      = string
  validation {
    condition     = length(trimspace(var.apex_passphrase)) >= 32
    error_message = "Use an independent high-entropy passphrase for the apex state."
  }
}

variable "manifest" {
  validation {
    condition     = try(var.manifest.disabled, false) == false && !can(var.manifest.edge)
    error_message = "Only enabled container services may be provisioned here."
  }
  type     = any
  nullable = false
}

variable "redirect" {
  type = object({
    zone_id    = string
    record_id  = string
    ruleset_id = string
    apex       = string
    service    = string
  })
  nullable = false
  validation {
    condition = (
      can(regex("^[a-z0-9-]+([.][a-z0-9-]+)+$", var.redirect.apex)) &&
      length(distinct([var.redirect.zone_id, var.redirect.record_id, var.redirect.ruleset_id])) == 3 &&
      alltrue([for id in [var.redirect.zone_id, var.redirect.record_id, var.redirect.ruleset_id] : can(regex("^[0-9a-f]{32}$", id))])
    )
    error_message = "Supply the verified zone, record, ruleset, apex name and destination service."
  }
}

locals {
  zone_id = var.redirect.zone_id
  apex    = var.redirect.apex
  website = var.manifest.services[var.redirect.service].hostname
}

resource "cloudflare_dns_record" "apex" {
  zone_id = local.zone_id
  name    = local.apex
  type    = "A"
  content = "192.0.2.1"
  proxied = true
  ttl     = 1
  lifecycle { prevent_destroy = true }
}

resource "cloudflare_ruleset" "apex" {
  zone_id = local.zone_id
  name    = "Redirect rules ruleset"
  kind    = "zone"
  phase   = "http_request_dynamic_redirect"
  rules = [{
    action      = "redirect"
    expression  = "(http.host eq \"${local.apex}\")"
    description = "Redirect ${local.apex}"
    enabled     = true
    action_parameters = {
      from_value = {
        status_code           = 301
        preserve_query_string = true
        target_url = {
          expression = "concat(\"https://${local.website}\", http.request.uri.path)"
        }
      }
    }
  }]
  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = local.website == "www.${local.apex}"
      error_message = "Review a hostname change before transferring the apex redirect."
    }
  }
}
