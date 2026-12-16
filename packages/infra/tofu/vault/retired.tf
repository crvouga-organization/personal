removed {
  from = vault_auth_backend.retired_oidc
  lifecycle { destroy = true }
}

removed {
  from = vault_mount.retired_smoke
  lifecycle { destroy = true }
}

# Retire both private cache publishers and the isolated signing document.
removed {
  from = vault_kv_secret_v2.fleet_cache_publisher
  lifecycle { destroy = true }
}
removed {
  from = vault_policy.fleet_cache_publisher
  lifecycle { destroy = true }
}
removed {
  from = vault_jwt_auth_backend_role.fleet_cache_publisher
  lifecycle { destroy = true }
}
removed {
  from = vault_jwt_auth_backend_role.fleet_cache_queue_publisher
  lifecycle { destroy = true }
}

# Explicit decommissioning; never delete the shared personal KV documents.
removed {
  from = random_password.fleet_admin
  lifecycle { destroy = true }
}
removed {
  from = random_password.fleet_session
  lifecycle { destroy = true }
}
removed {
  from = random_password.fleet_role_token
  lifecycle { destroy = true }
}
removed {
  from = vault_kv_secret_v2.fleet
  lifecycle { destroy = true }
}

# Machine rename (chris-vouga-* -> short names). The old worker tokens, the old
# ms-a2-2 policy and its delivery document are forgotten, not destroyed, so the
# workers keep Vault access until converge hands them the renamed tokens; the
# old tokens are then revoked by accessor and the old policy deleted by hand.
moved {
  from = vault_token.managed["fleet-worker-chris-vouga-ms-a2"]
  to   = vault_token.renamed_worker["fleet-worker-chris-vouga-ms-a2"]
}
moved {
  from = vault_token.managed["fleet-worker-chris-vouga-ms-a2-2"]
  to   = vault_token.renamed_worker["fleet-worker-chris-vouga-ms-a2-2"]
}
moved {
  from = vault_token.managed["fleet-worker-chris-vouga-mac-studio"]
  to   = vault_token.renamed_worker["fleet-worker-chris-vouga-mac-studio"]
}
removed {
  from = vault_token.renamed_worker
  lifecycle { destroy = false }
}
moved {
  from = vault_kv_secret_v2.token_delivery["fleet-worker-chris-vouga-ms-a2-2"]
  to   = vault_kv_secret_v2.renamed_worker_delivery["fleet-worker-chris-vouga-ms-a2-2"]
}
removed {
  from = vault_kv_secret_v2.renamed_worker_delivery
  lifecycle { destroy = false }
}
moved {
  from = vault_policy.this["fleet-worker-chris-vouga-ms-a2-2"]
  to   = vault_policy.renamed_worker["fleet-worker-chris-vouga-ms-a2-2"]
}
removed {
  from = vault_policy.renamed_worker
  lifecycle { destroy = false }
}
