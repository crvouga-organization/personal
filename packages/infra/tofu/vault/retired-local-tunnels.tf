# The CLI proxy no longer runs a Cloudflare connector. Its isolated tunnel
# document is forgotten here, never destroyed; delete it by hand once the
# former connector is stopped (packages/infra/tofu/README.md). A removed block
# cannot name one for_each instance, so the instance first moves to a single
# address that is then removed.

moved {
  from = vault_kv_secret_v2.local_tunnel["cli-proxy"]
  to   = vault_kv_secret_v2.retired_cli_proxy_tunnel
}
removed {
  from = vault_kv_secret_v2.retired_cli_proxy_tunnel
  lifecycle { destroy = false }
}

# Retire the workstation-hosted dashboard while retaining its backup storage.
moved {
  from = vault_kv_secret_v2.local_tunnel["beszel"]
  to   = vault_kv_secret_v2.retired_beszel
}
removed {
  from = vault_kv_secret_v2.retired_beszel
  lifecycle { destroy = true }
}
