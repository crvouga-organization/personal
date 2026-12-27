# Operator-only. Deployments keep the same service and never allocate DNS.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    railway    = { source = "terraform-community-providers/railway", version = "= 0.6.2" }
    cloudflare = { source = "cloudflare/cloudflare", version = "= 5.26.0" }
  }
}

variable "passphrase" {
  nullable  = false
  type      = string
  sensitive = true
  validation {
    condition     = length(trimspace(var.passphrase)) >= 32
    error_message = "Use a separate routing state key."
  }
}
variable "railway_token" {
  type      = string
  sensitive = true
  validation {
    condition     = length(trimspace(var.railway_token)) > 0 && length(trimspace(var.passphrase)) >= 32
    error_message = "Provide operator access and an independent routing key."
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

variable "route" {
  type = object({
    name         = string
    hostname     = string
    port         = number
    health_path  = string
    service      = string
    environment  = string
    zone         = string
    traffic      = string
    verification = string
  })
  validation {
    condition = (
      can(regex("^[a-z0-9-]+([.][a-z0-9-]+)+$", var.route.hostname)) &&
      var.route.service != var.route.environment &&
      alltrue([for id in [var.route.service, var.route.environment] : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))]) &&
      length(distinct([var.route.zone, var.route.traffic, var.route.verification])) == 3 &&
      alltrue([for id in [var.route.zone, var.route.traffic, var.route.verification] : can(regex("^[0-9a-f]{32}$", id))])
    )
    error_message = "Supply the verified service, environment, zone and two existing record IDs."
  }
}

provider "railway" { token = var.railway_token }
provider "cloudflare" {}

locals {
  hostname = var.route.hostname
  proxy    = var.manifest.services[var.route.name]
}

resource "railway_custom_domain" "proxy" {
  domain         = local.hostname
  service_id     = var.route.service
  environment_id = var.route.environment
  target_port    = local.proxy.port
  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = try(local.proxy.hostname, null) == null && local.proxy.port == var.route.port && try(local.proxy.health_path, "/") == var.route.health_path
      error_message = "The private service must keep the expected port and readiness path. Only this root owns the domain."
    }
    postcondition {
      condition     = contains(["_railway-verify.${split(".", local.hostname)[0]}", "_railway-verify.${local.hostname}"], self.verification_host_label) && endswith(self.dns_record_value, ".up.railway.app") && length(self.verification_record_value) > 0
      error_message = "Unexpected Railway verification name or DNS target. Stop before changing DNS."
    }
  }
}

resource "cloudflare_dns_record" "traffic" {
  zone_id = var.route.zone
  name    = local.hostname
  type    = "CNAME"
  content = railway_custom_domain.proxy.dns_record_value
  proxied = false
  ttl     = 1
  lifecycle { prevent_destroy = true }
}

resource "cloudflare_dns_record" "verification" {
  zone_id = var.route.zone
  name    = "_railway-verify.${local.hostname}"
  type    = "TXT"
  content = railway_custom_domain.proxy.verification_record_value
  ttl     = 1
  lifecycle { prevent_destroy = true }
}
