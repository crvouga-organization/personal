# Move only retired instances to unconfigured addresses for deletion.
# Active resources retain their prevent_destroy guards.
moved {
  from = cloudflare_zero_trust_tunnel_cloudflared.auth_admin["nonproduction"]
  to   = cloudflare_zero_trust_tunnel_cloudflared.retired_auth_admin
}

moved {
  from = cloudflare_dns_record.auth_admin["nonproduction"]
  to   = cloudflare_dns_record.retired_auth_admin
}
