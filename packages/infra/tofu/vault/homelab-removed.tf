# Homelab worker tokens, policies and connector documents are no longer managed
# here. Forget them without revoking the live credentials. Delete this file
# after the deploy that applies it.
moved {
  from = vault_policy.this["admin"]
  to   = vault_policy.platform["admin"]
}
moved {
  from = vault_policy.this["ci-read"]
  to   = vault_policy.platform["ci-read"]
}
moved {
  from = vault_policy.this["personal-read"]
  to   = vault_policy.platform["personal-read"]
}
moved {
  from = vault_policy.this["ci-write"]
  to   = vault_policy.platform["ci-write"]
}
moved {
  from = vault_policy.this["dev-read"]
  to   = vault_policy.platform["dev-read"]
}
removed {
  from = vault_policy.this
  lifecycle { destroy = false }
}

removed {
  from = vault_token.managed
  lifecycle { destroy = false }
}

removed {
  from = vault_kv_secret_v2.token_delivery
  lifecycle { destroy = false }
}

removed {
  from = vault_kv_secret_v2.local_tunnel
  lifecycle { destroy = false }
}

removed {
  from = vault_kv_secret_v2.dedicated_storage
  lifecycle { destroy = false }
}
