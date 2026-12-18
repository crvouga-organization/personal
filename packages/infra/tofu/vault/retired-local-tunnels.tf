# The CLI proxy no longer runs a Cloudflare connector, and Beszel left this
# repository. Their isolated Vault documents and Beszel's generated account
# password are forgotten here, never destroyed, so a machine still reading
# them keeps working until its owner moves it off; delete the documents by
# hand afterwards (packages/infra/tofu/README.md). BESZEL_FLEET_AUTH leaves
# the secret/personal/prd document at this apply: copy it out first.
#
# A removed block cannot name one for_each instance, so each instance first
# moves to a single address that is then removed.

moved {
  from = vault_kv_secret_v2.local_tunnel["cli-proxy"]
  to   = vault_kv_secret_v2.retired_cli_proxy_tunnel
}
removed {
  from = vault_kv_secret_v2.retired_cli_proxy_tunnel
  lifecycle { destroy = false }
}

moved {
  from = vault_kv_secret_v2.local_tunnel["beszel"]
  to   = vault_kv_secret_v2.retired_beszel_tunnel
}
removed {
  from = vault_kv_secret_v2.retired_beszel_tunnel
  lifecycle { destroy = false }
}

moved {
  from = vault_kv_secret_v2.dedicated_storage["beszel-backups"]
  to   = vault_kv_secret_v2.retired_beszel_backups
}
removed {
  from = vault_kv_secret_v2.retired_beszel_backups
  lifecycle { destroy = false }
}

moved {
  from = random_password.application["BESZEL_FLEET_AUTH"]
  to   = random_password.retired_beszel_fleet_auth
}
removed {
  from = random_password.retired_beszel_fleet_auth
  lifecycle { destroy = false }
}
