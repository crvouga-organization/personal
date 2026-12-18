# The CLI proxy now runs as the `cli-proxy` Railway service, and Beszel left
# this repository. Their remotely managed tunnels, tunnel configurations and
# Beszel's backup bucket and token are forgotten here, never destroyed: the
# former connectors keep working until their owner stops them, and deleting
# the leftovers is a manual step (packages/infra/tofu/README.md).
#
# The cli-proxy.chrisvouga.dev record is not deleted either: the services root
# imports it (services/imports.tf.json) and points it at Railway.
#
# A removed block cannot name one for_each instance, so each instance first
# moves to a single address that is then removed.

moved {
  from = cloudflare_zero_trust_tunnel_cloudflared.additional["cli-proxy"]
  to   = cloudflare_zero_trust_tunnel_cloudflared.retired_cli_proxy
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared.retired_cli_proxy
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.additional["cli-proxy"]
  to   = cloudflare_zero_trust_tunnel_cloudflared_config.retired_cli_proxy
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.retired_cli_proxy
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_dns_record.local_tunnel["cli-proxy"]
  to   = cloudflare_dns_record.retired_cli_proxy
}
removed {
  from = cloudflare_dns_record.retired_cli_proxy
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_zero_trust_tunnel_cloudflared.additional["beszel"]
  to   = cloudflare_zero_trust_tunnel_cloudflared.retired_beszel
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared.retired_beszel
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.additional["beszel"]
  to   = cloudflare_zero_trust_tunnel_cloudflared_config.retired_beszel
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.retired_beszel
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_dns_record.local_tunnel["beszel"]
  to   = cloudflare_dns_record.retired_beszel
}
removed {
  from = cloudflare_dns_record.retired_beszel
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_r2_bucket.dedicated["beszel-backups"]
  to   = cloudflare_r2_bucket.retired_beszel_backups
}
removed {
  from = cloudflare_r2_bucket.retired_beszel_backups
  lifecycle { destroy = false }
}

moved {
  from = cloudflare_account_token.dedicated_storage["beszel-backups"]
  to   = cloudflare_account_token.retired_beszel_backups
}
removed {
  from = cloudflare_account_token.retired_beszel_backups
  lifecycle { destroy = false }
}
