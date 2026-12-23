# Transitional: each hosted repository now owns its secret/apps/<owner>/<repo>
# documents, seeded once from the shared personal documents. Forget them
# without changing their values.
removed {
  from = vault_kv_secret_v2.application_seed
  lifecycle { destroy = false }
}

# Keeps secret/platform/handoff listable after every adopted service has
# removed its own handoff document (packages/infra/tofu/app/handoff.tf).
# No service is named "index". Delete with the handoff code.
resource "vault_kv_secret_v2" "handoff_index" {
  mount     = vault_mount.secret.path
  name      = "platform/handoff/index"
  data_json = jsonencode({ purpose = "Transitional handoff identifiers; see packages/infra/tofu/app/handoff.tf." })
}
