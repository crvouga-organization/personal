# Homelab and other-project connectors are no longer managed here. Forget them
# without touching Cloudflare, Tailscale, DNS or R2, so the live services keep
# running. Delete this file after the deploy that applies it.
removed {
  from = tailscale_acl.fleet
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_zero_trust_tunnel_cloudflared.additional
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.additional
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_dns_record.local_tunnel
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_dns_record.additional["links.resend.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.platform["links.resend.chrisvouga.dev_CNAME"]
}
moved {
  from = cloudflare_dns_record.additional["resend.chrisvouga.dev_MX"]
  to   = cloudflare_dns_record.platform["resend.chrisvouga.dev_MX"]
}
moved {
  from = cloudflare_dns_record.additional["send.resend.chrisvouga.dev_MX"]
  to   = cloudflare_dns_record.platform["send.resend.chrisvouga.dev_MX"]
}
moved {
  from = cloudflare_dns_record.additional["resend._domainkey.resend.chrisvouga.dev_TXT"]
  to   = cloudflare_dns_record.platform["resend._domainkey.resend.chrisvouga.dev_TXT"]
}
moved {
  from = cloudflare_dns_record.additional["send.resend.chrisvouga.dev_TXT"]
  to   = cloudflare_dns_record.platform["send.resend.chrisvouga.dev_TXT"]
}
removed {
  from = cloudflare_dns_record.additional
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_dns_record.redirect_hosts
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_account_token.dedicated_storage
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_r2_bucket.dedicated
  lifecycle { destroy = false }
}
