# Only the project operator runs this root. The release job checks public
# answers against Railway and has no credentials for the DNS provider.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    cloudflare = { source = "cloudflare/cloudflare", version = "= 5.26.0" }
  }
}

provider "cloudflare" {}

variable "routing_key" {
  type      = string
  sensitive = true
  nullable  = false
  validation {
    condition     = length(trimspace(var.routing_key)) >= 32
    error_message = "Use an independent routing key of at least 32 characters."
  }
}

variable "manifest" {
  validation {
    condition     = try(var.manifest.disabled, false) == false && !can(var.manifest.edge)
    error_message = "Only enabled container services may be provisioned here."
  }
  type     = any
  nullable = false
  validation {
    condition     = alltrue([for s in var.manifest.services : !can(s.aliases)])
    error_message = "Keep staged alias records with their original owner."
  }
}

locals {
  hosts = { for name, s in var.manifest.services : name => s.hostname if try(s.hostname, null) != null }
}

variable "initialize" {
  type        = set(string)
  description = "Confirm every new hostname only when creating the first DNS records for an empty project."
  default     = []
  nullable    = false
  validation {
    condition     = length(var.initialize) == 0 || var.initialize == toset(values(local.hosts))
    error_message = "Confirm exactly the new public hostnames."
  }
}

variable "routes" {
  type = map(object({
    zone_id         = string
    hostname        = string
    traffic_id      = optional(string)
    target          = string
    verification_id = optional(string)
    verification    = string
  }))
  nullable = false
  validation {
    condition = (
      length(var.routes) > 0 && length(distinct(values(local.hosts))) == length(local.hosts) &&
      toset(keys(var.routes)) == toset(keys(local.hosts)) &&
      alltrue([for name, r in var.routes : (
        r.hostname == lookup(local.hosts, name, "") &&
        can(regex("^[a-z0-9-]+([.][a-z0-9-]+)+$", r.hostname)) &&
        can(regex("^[a-z0-9-]+[.]up[.]railway[.]app$", r.target)) &&
        length(trimspace(r.verification)) > 0 &&
        can(regex("^[a-f0-9]{32}$", r.zone_id))
      )])
    )
    error_message = "Match every public hostname and provide distinct original DNS IDs and verified Railway answers."
  }
  validation {
    condition = length(var.initialize) > 0 ? (
      alltrue([for r in var.routes : r.traffic_id == null && r.verification_id == null])
      ) : (
      length(distinct(flatten([for r in var.routes : [r.traffic_id, r.verification_id]]))) == 2 * length(var.routes) &&
      alltrue([for r in var.routes :
        alltrue([for id in [r.traffic_id, r.verification_id] : can(regex("^[a-f0-9]{32}$", id))])
      ])
    )
    error_message = "Provide all existing record IDs. Omit both IDs only for explicitly confirmed new hostnames."
  }
}

resource "cloudflare_dns_record" "traffic" {
  for_each = var.routes
  zone_id  = each.value.zone_id
  name     = each.value.hostname
  type     = "CNAME"
  content  = each.value.target
  ttl      = 1
  proxied  = false
  lifecycle { prevent_destroy = true }
}

resource "cloudflare_dns_record" "verification" {
  for_each = var.routes
  zone_id  = each.value.zone_id
  name     = "_railway-verify.${each.value.hostname}"
  type     = "TXT"
  content  = each.value.verification
  ttl      = 1
  lifecycle { prevent_destroy = true }
}

output "initialization" {
  sensitive = true
  value = length(var.initialize) == 0 ? null : { for name, route in var.routes : name => merge(route, {
    traffic_id      = cloudflare_dns_record.traffic[name].id
    verification_id = cloudflare_dns_record.verification[name].id
  }) }
}
