# Zones of other projects are no longer managed here. Forget them without
# touching Cloudflare, so their sites keep serving. Delete this file after the
# deploy that applies it.
removed {
  from = cloudflare_zone.domain
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_dns_record.domain
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_zone_dnssec.domain
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_zone_setting.domain_ssl
  lifecycle { destroy = false }
}
