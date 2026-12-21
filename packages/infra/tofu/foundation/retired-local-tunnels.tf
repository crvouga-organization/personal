# The CLI proxy now runs as the `cli-proxy` Railway service. Its remotely
# managed tunnel and tunnel configuration are forgotten here, never destroyed:
# the former connector keeps working until its owner stops it, and deleting
# the tunnel is a manual step (packages/infra/tofu/README.md).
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

# Retire the workstation-hosted dashboard while retaining its backup storage.
moved {
  from = cloudflare_zero_trust_tunnel_cloudflared.additional["beszel"]
  to   = cloudflare_zero_trust_tunnel_cloudflared.retired_beszel
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared.retired_beszel
  lifecycle { destroy = true }
}

moved {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.additional["beszel"]
  to   = cloudflare_zero_trust_tunnel_cloudflared_config.retired_beszel
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.retired_beszel
  lifecycle { destroy = true }
}

moved {
  from = cloudflare_dns_record.local_tunnel["beszel"]
  to   = cloudflare_dns_record.retired_beszel
}
removed {
  from = cloudflare_dns_record.retired_beszel
  lifecycle { destroy = true }
}
