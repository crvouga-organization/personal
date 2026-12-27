variable "gateway_inventory" {
  description = "Verified identities of the existing gateway and digest of this build."
  type = object({
    tag              = string
    droplet_id       = string
    firewall_id      = string
    region           = string
    address          = string
    zone_id          = string
    record_id        = string
    owner_id         = string
    revision         = string
    build_revision   = string
    sha256           = string
    bootstrap_sha256 = string
  })
  nullable = false

  validation {
    condition = (
      var.gateway_inventory.zone_id == var.zone_id &&
      var.gateway_inventory.record_id != var.gateway_inventory.owner_id &&
      alltrue([for id in [var.zone_id, var.gateway_inventory.record_id, var.gateway_inventory.owner_id] :
        can(regex("^[a-f0-9]{32}$", id))
      ]) &&
      var.gateway_inventory.tag == "managed-by-${local.gateway.name}" &&
      can(regex("^[1-9][0-9]*$", var.gateway_inventory.droplet_id)) &&
      can(regex("^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$", var.gateway_inventory.firewall_id)) &&
      contains(["nyc3", "nyc1", "nyc2", "atl1", "tor1", "sfo3"], var.gateway_inventory.region) &&
      can(cidrnetmask("${var.gateway_inventory.address}/32")) &&
      alltrue([for rev in [var.gateway_inventory.revision, var.gateway_inventory.build_revision] :
        can(regex("^[a-f0-9]{16}$", rev))
      ]) &&
      can(regex("^[a-f0-9]{64}$", var.gateway_inventory.sha256))
    )
    error_message = "Use the dedicated tag, existing Droplet, firewall, zone and distinct DNS identities from gateway discovery."
  }
}

locals {
  gateway       = local.edge.gateway
  gateway_ports = [for listener in local.gateway.listeners : listener.port]
  gateway_template = replace(
    replace(file("${path.module}/cloud-init.sh"), "@SERVICE@", trimsuffix(local.gateway.name, "-tcp")),
    "@ORIGIN@", local.edge.domains[0]
  )
  gateway_user_data = replace(
    replace(local.gateway_template, "@HOST@", local.gateway.hostname),
    "@SHA@", var.gateway_inventory.sha256
  )
  gateway_matches_build = var.gateway_inventory.build_revision == var.gateway_inventory.revision
}

# The original release is identified by the Droplet suffix AND the TXT proof.
# Compiler drift must be visible without rotating the machine during adoption.
check "gateway_build" {
  assert {
    condition     = local.gateway_matches_build
    error_message = "Keeping gateway ${var.gateway_inventory.revision}. Build ${var.gateway_inventory.build_revision} differs and will not be installed."
  }
}

resource "digitalocean_tag" "gateway" {
  name = var.gateway_inventory.tag
  lifecycle {
    prevent_destroy = true
    postcondition {
      condition     = self.droplets_count == 1 && self.total_resource_count == 1
      error_message = "The gateway tag must identify exactly one Droplet."
    }
  }
}

resource "digitalocean_firewall" "gateway" {
  name = local.gateway.name
  tags = [digitalocean_tag.gateway.name]

  # HTTP-01 plus the declared TLS listeners. No SSH or public IPv6.
  dynamic "inbound_rule" {
    for_each = toset(concat([80], local.gateway_ports))
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = ["0.0.0.0/0"]
    }
  }
  # DNS, package updates, HTTPS/WSS and network time.
  dynamic "outbound_rule" {
    for_each = ["tcp/53", "tcp/80", "tcp/443", "udp/53", "udp/123"]
    content {
      protocol              = split("/", outbound_rule.value)[0]
      port_range            = split("/", outbound_rule.value)[1]
      destination_addresses = ["0.0.0.0/0"]
    }
  }

  lifecycle {
    prevent_destroy = true
    precondition {
      condition = (
        length(local.gateway_ports) >= 1 && length(local.gateway_ports) <= 32 &&
        length(distinct(local.gateway_ports)) == length(local.gateway_ports) &&
        alltrue([for listener in local.gateway.listeners :
          listener.port == floor(listener.port) && listener.port >= 1024 && listener.port <= 65535 &&
          try(listener.starttls == "postgres", true)
        ])
      )
      error_message = "Use 1–32 distinct TCP ports from 1024 through 65535 with direct TLS or PostgreSQL STARTTLS."
    }
    postcondition {
      condition     = self.id == var.gateway_inventory.firewall_id && self.status == "succeeded" && length(self.pending_changes) == 0
      error_message = "The existing gateway firewall must still be active."
    }
  }
}

resource "digitalocean_droplet" "gateway" {
  name      = "${local.gateway.name}-${var.gateway_inventory.revision}"
  region    = var.gateway_inventory.region
  size      = "s-1vcpu-512mb-10gb"
  image     = "ubuntu-24-04-x64"
  tags      = [digitalocean_tag.gateway.name]
  backups   = false
  ipv6      = false
  user_data = local.gateway_matches_build ? local.gateway_user_data : null

  lifecycle {
    prevent_destroy = true
    # Create-only metadata cannot be read back. Never replace a live machine to populate it.
    ignore_changes = [user_data]
    precondition {
      condition = (
        can(regex("^[a-z]([a-z0-9-]{0,44}[a-z0-9])?$", local.gateway.name)) &&
        alltrue([for host in [local.edge.zone, local.gateway.hostname] :
          length(host) <= 253 && can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?[.])+[a-z]{2,63}$", host))
        ]) &&
        local.gateway.hostname == "${split(".", local.gateway.hostname)[0]}.${local.edge.zone}" &&
        !contains(local.edge.domains, local.gateway.hostname) &&
        local.edge.domains[0] == local.edge.zone
      )
      error_message = "Use a dedicated gateway hostname and a verified asset domain in the existing zone."
    }
    precondition {
      condition = (
        fileset(path.root, "build/assets/tcp/*.bin") == toset(["build/assets/tcp/${var.gateway_inventory.sha256}.bin"]) &&
        try(filesha256("${path.root}/build/assets/tcp/${var.gateway_inventory.sha256}.bin"), "") == var.gateway_inventory.sha256 &&
        sha256(local.gateway_user_data) == var.gateway_inventory.bootstrap_sha256 &&
        length(local.gateway_user_data) < 64000
      )
      error_message = "The gateway binary or rendered bootstrap changed after discovery."
    }
    postcondition {
      condition = (
        self.id == var.gateway_inventory.droplet_id && self.status == "active" &&
        self.ipv4_address == var.gateway_inventory.address
      )
      error_message = "The verified gateway Droplet or public address changed."
    }
  }
}

resource "cloudflare_dns_record" "gateway" {
  zone_id = var.zone_id
  name    = local.gateway.hostname
  type    = "A"
  content = digitalocean_droplet.gateway.ipv4_address
  proxied = false
  ttl     = 60
  comment = digitalocean_tag.gateway.name
  lifecycle {
    prevent_destroy = true
    postcondition {
      condition     = self.id == var.gateway_inventory.record_id
      error_message = "Gateway A record identity changed."
    }
  }
}

resource "cloudflare_dns_record" "gateway_owner" {
  zone_id = var.zone_id
  name    = "_owner.${local.gateway.hostname}"
  type    = "TXT"
  content = "\"${var.gateway_inventory.revision}\""
  ttl     = 60
  comment = digitalocean_tag.gateway.name
  lifecycle {
    prevent_destroy = true
    postcondition {
      condition     = self.id == var.gateway_inventory.owner_id
      error_message = "Gateway ownership record identity changed."
    }
  }
}

import {
  to = digitalocean_tag.gateway
  id = var.gateway_inventory.tag
}
import {
  to = digitalocean_firewall.gateway
  id = var.gateway_inventory.firewall_id
}
import {
  to = digitalocean_droplet.gateway
  id = var.gateway_inventory.droplet_id
}
import {
  to = cloudflare_dns_record.gateway
  id = "${var.zone_id}/${var.gateway_inventory.record_id}"
}
import {
  to = cloudflare_dns_record.gateway_owner
  id = "${var.zone_id}/${var.gateway_inventory.owner_id}"
}
