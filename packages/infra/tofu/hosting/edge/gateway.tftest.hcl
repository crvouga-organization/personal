# gateway-test.py supplies a synthetic manifest, binary and discovery result.
# Import plans are tested separately against read-only local API fixtures.
mock_provider "digitalocean" {
  mock_resource "digitalocean_tag" {
    defaults = { droplets_count = 1, total_resource_count = 1 }
  }
  mock_resource "digitalocean_firewall" {
    defaults = { id = "00000000-0000-0000-0000-000000000001", status = "succeeded", pending_changes = [] }
  }
  mock_resource "digitalocean_droplet" {
    defaults = { id = "42", status = "active", ipv4_address = "1.1.1.1" }
  }
}
mock_provider "cloudflare" {}
override_resource {
  target = cloudflare_dns_record.gateway
  values = { id = "00000000000000000000000000000002" }
}
override_resource {
  target = cloudflare_dns_record.gateway_owner
  values = { id = "00000000000000000000000000000003" }
}

run "dedicated_gateway" {
  command = plan
  assert {
    condition = (
      digitalocean_droplet.gateway.name == "test-tcp-${var.gateway_inventory.revision}" &&
      digitalocean_droplet.gateway.size == "s-1vcpu-512mb-10gb" &&
      digitalocean_droplet.gateway.image == "ubuntu-24-04-x64" &&
      digitalocean_droplet.gateway.region == "nyc2" &&
      digitalocean_droplet.gateway.backups == false && digitalocean_droplet.gateway.ipv6 == false &&
      digitalocean_droplet.gateway.tags == toset(["managed-by-test-tcp"]) &&
      digitalocean_firewall.gateway.tags == digitalocean_droplet.gateway.tags
    )
    error_message = "Keep one tagged minimum-size Droplet in its current region."
  }
  assert {
    condition = (
      toset([for r in digitalocean_firewall.gateway.inbound_rule : "${r.protocol}/${r.port_range}"]) == toset(["tcp/80", "tcp/5432", "tcp/8443"]) &&
      toset([for r in digitalocean_firewall.gateway.outbound_rule : "${r.protocol}/${r.port_range}"]) == toset(["tcp/53", "tcp/80", "tcp/443", "udp/53", "udp/123"]) &&
      alltrue([for r in digitalocean_firewall.gateway.inbound_rule : r.source_addresses == toset(["0.0.0.0/0"])]) &&
      alltrue([for r in digitalocean_firewall.gateway.outbound_rule : r.destination_addresses == toset(["0.0.0.0/0"])])
    )
    error_message = "Only HTTP-01, configured listeners and minimal egress are allowed."
  }
  assert {
    condition = (
      cloudflare_dns_record.gateway.name == "tcp.example.test" &&
      cloudflare_dns_record.gateway.type == "A" && cloudflare_dns_record.gateway.proxied == false &&
      cloudflare_dns_record.gateway_owner.name == "_owner.tcp.example.test" &&
      cloudflare_dns_record.gateway_owner.type == "TXT" &&
      cloudflare_dns_record.gateway_owner.content == "\"${var.gateway_inventory.revision}\"" &&
      alltrue([for r in [cloudflare_dns_record.gateway, cloudflare_dns_record.gateway_owner] :
        r.comment == "managed-by-test-tcp" && r.zone_id == var.zone_id && r.ttl == 60
      ])
    )
    error_message = "Keep the DNS-only address and matching ownership proof."
  }
  assert {
    condition = (
      strcontains(local.gateway_user_data, "https://example.test/tcp/${var.gateway_inventory.sha256}.bin") &&
      strcontains(local.gateway_user_data, "echo '${var.gateway_inventory.sha256}  /opt/test/tcp.new' | sha256sum -c -") &&
      strcontains(local.gateway_user_data, "/live/tcp.example.test/privkey.pem") &&
      !can(regex("@[A-Z]+@", local.gateway_user_data)) && length(local.gateway_user_data) < 64000
    )
    error_message = "Render and checksum the content-addressed binary before installing it."
  }
}

run "reject_foreign_zone" {
  command = plan
  variables { zone_id = format("%032x", 99) }
  expect_failures = [var.gateway_inventory]
}
