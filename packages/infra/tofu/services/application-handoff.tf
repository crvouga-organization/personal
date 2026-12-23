# Transitional: hand every service hosted for another repository to that
# repository's own state (packages/infra/app). This root keeps its own
# services under a new module name and forgets the rest without touching
# them; the handoff identifiers stay in Vault until each repository's first
# app workflow run adopts them. Delete this file once that apply has run.
moved {
  from = module.service["portfolio"]
  to   = module.platform_service["portfolio"]
}

moved {
  from = module.service["zoomies"]
  to   = module.platform_service["zoomies"]
}

removed {
  from = module.service
  lifecycle { destroy = false }
}

removed {
  from = module.internal_service
  lifecycle { destroy = false }
}

removed {
  from = railway_custom_domain.alias
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_dns_record.alias
  lifecycle { destroy = false }
}

removed {
  from = cloudflare_dns_record.alias_verification
  lifecycle { destroy = false }
}

removed {
  from = vault_kv_secret_v2.handoff
  lifecycle { destroy = false }
}
