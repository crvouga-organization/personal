# Transitional: publishes the identifiers of every service hosted for another
# repository, so that repository's app workflow can import the service into a
# state of its own (../app/handoff.tf). Identifiers only, never a value.
# Delete once each service has been adopted and removed from this root.
locals {
  handoff_services = {
    for key, service in merge(local.service_instances, local.internal_service_instances) : key => service
    if try(service.github_repo, null) != local.config.github.infra_repo
  }
}

resource "vault_kv_secret_v2" "handoff" {
  for_each = local.handoff_services
  mount    = local.config.vault.kv.mount
  name     = "platform/handoff/${each.value.id}"
  data_json = jsonencode({
    service_id             = try(module.service[each.key].id, module.internal_service[each.key].id)
    environment            = local.config.railway.environment
    zone_id                = data.terraform_remote_state.foundation.outputs.zone_id
    traffic_record_id      = try(module.service[each.key].traffic_record_id, "")
    verification_record_id = try(module.service[each.key].verification_record_id, "")
    variable_names         = jsonencode(try(module.service[each.key].variable_names, module.internal_service[each.key].variable_names))
    aliases = jsonencode({ for hostname, alias in local.aliases : hostname => {
      zone_id                = local.config.domains[alias.zone].existing_zone_id
      record_id              = cloudflare_dns_record.alias[hostname].id
      verification_record_id = cloudflare_dns_record.alias_verification[hostname].id
    } if alias.service == each.value.id })
    replication_role = jsonencode(lookup(try(data.terraform_remote_state.foundation.outputs.replication_role_handoff, {}), each.value.id, null))
  })
}
