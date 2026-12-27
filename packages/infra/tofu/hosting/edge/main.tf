variable "account_id" {
  type = string
  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.account_id))
    error_message = "Supply the account owning the existing zone."
  }
}
variable "zone_id" { type = string }
variable "revision" {
  type = string
  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.revision))
    error_message = "Supply the full commit SHA."
  }
}
variable "inventory" {
  type = object({
    worker     = string
    deployment = string
    version    = string
    route      = string
    wildcard   = string
    comment    = optional(string)
    domains    = map(string)
  })
}
variable "target_version" {
  type    = string
  default = null
}

locals {
  manifest = jsondecode(file("${path.root}/hosting.json"))
  edge     = local.manifest.edge
  worker   = local.edge.name
  wildcard = "*.${local.edge.zone}"
}

import {
  to = cloudflare_worker.site
  id = "${var.account_id}/${var.inventory.worker}"
}
resource "cloudflare_worker" "site" {
  account_id = var.account_id
  name       = local.worker
  subdomain  = { enabled = true, previews_enabled = true }
  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = try(local.manifest.disabled, false) == false && !can(local.manifest.services)
      error_message = "Only enabled edge applications may be released here."
    }
    postcondition {
      condition     = self.id == var.inventory.worker
      error_message = "Worker identity changed."
    }
  }
}

import {
  for_each = local.edge.storage
  to       = cloudflare_r2_bucket.storage[each.key]
  id       = "${var.account_id}/${each.value}/default"
}
resource "cloudflare_r2_bucket" "storage" {
  for_each     = local.edge.storage
  account_id   = var.account_id
  name         = each.value
  jurisdiction = "default"
  lifecycle { prevent_destroy = true }
}

import {
  for_each = var.inventory.domains
  to       = cloudflare_workers_custom_domain.public[each.key]
  id       = "${var.account_id}/${each.value}"
}
resource "cloudflare_workers_custom_domain" "public" {
  for_each   = toset(local.edge.domains)
  account_id = var.account_id
  zone_id    = var.zone_id
  hostname   = each.key
  service    = local.worker
  lifecycle { prevent_destroy = true }
}

import {
  to = cloudflare_workers_route.wildcard
  id = "${var.zone_id}/${var.inventory.route}"
}
resource "cloudflare_workers_route" "wildcard" {
  zone_id = var.zone_id
  pattern = "${local.wildcard}/*"
  script  = local.worker
  lifecycle { prevent_destroy = true }
}

import {
  to = cloudflare_dns_record.wildcard
  id = "${var.zone_id}/${var.inventory.wildcard}"
}
resource "cloudflare_dns_record" "wildcard" {
  zone_id = var.zone_id
  type    = "AAAA"
  name    = local.wildcard
  content = "100::"
  ttl     = 1
  proxied = true
  comment = var.inventory.comment
  lifecycle { prevent_destroy = true }
}
