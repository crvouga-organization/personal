# Same encrypted app state. Omitting the hosting modules schedules their
# removal. Keep the database role and publish an empty health registry.
locals {
  mount    = "secret"
  services = var.manifest.services
}

resource "vault_kv_secret_v2" "registry" {
  mount = local.mount
  name  = "registry/apps/${var.repository}"
  data_json = jsonencode({
    repository = var.repository
    services   = jsonencode({})
  })
}
