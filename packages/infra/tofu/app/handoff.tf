# Transitional: adopts services that the platform's shared services state
# created before applications owned their hosting. The shared state publishes
# each service's identifiers under secret/platform/handoff/<service> and then
# forgets the service; the first run here imports it without replacing it.
# Delete this file once no handoff document remains.
data "vault_kv_secrets_list_v2" "handoff" {
  mount = local.mount
  name  = "platform/handoff"
}

data "vault_kv_secret_v2" "handoff" {
  for_each = toset([for name in keys(local.services) : name if name != "index" && contains(nonsensitive(data.vault_kv_secrets_list_v2.handoff.names), name)])
  mount    = local.mount
  name     = "platform/handoff/${each.key}"
}

locals {
  handoff = { for name, document in data.vault_kv_secret_v2.handoff : name => {
    service_id             = nonsensitive(document.data["service_id"])
    environment            = nonsensitive(document.data["environment"])
    zone_id                = nonsensitive(document.data["zone_id"])
    traffic_record_id      = nonsensitive(lookup(document.data, "traffic_record_id", ""))
    verification_record_id = nonsensitive(lookup(document.data, "verification_record_id", ""))
    variable_names         = jsondecode(nonsensitive(document.data["variable_names"]))
    aliases                = jsondecode(nonsensitive(lookup(document.data, "aliases", "{}")))
    replication_role       = jsondecode(nonsensitive(lookup(document.data, "replication_role", "null")))
  } }
  handoff_public   = { for name, handoff in local.handoff : name => handoff if contains(keys(local.public), name) }
  handoff_internal = { for name, handoff in local.handoff : name => handoff if contains(keys(local.internal), name) }
  handoff_aliases = merge([for name, handoff in local.handoff_public : {
    for hostname, alias in handoff.aliases : hostname => merge(alias, { service_id = handoff.service_id, environment = handoff.environment })
    if contains(keys(local.aliases), hostname)
  }]...)
  handoff_roles = { for name, handoff in local.handoff : name => handoff.replication_role
    if handoff.replication_role != null && contains(keys(local.replication_roles), name)
  }
}

import {
  for_each = local.handoff_public
  to       = module.service[each.key].railway_service.this
  id       = each.value.service_id
}

import {
  for_each = local.handoff_public
  to       = module.service[each.key].railway_custom_domain.this
  id       = "${each.value.service_id}:${each.value.environment}:${local.public[each.key].hostname}"
}

import {
  for_each = local.handoff_public
  to       = module.service[each.key].railway_variable_collection.this
  id       = join(":", concat([each.value.service_id, each.value.environment], each.value.variable_names))
}

import {
  for_each = { for name, handoff in local.handoff_public : name => handoff if handoff.traffic_record_id != "" }
  to       = module.service[each.key].cloudflare_dns_record.traffic
  id       = "${each.value.zone_id}/${each.value.traffic_record_id}"
}

import {
  for_each = { for name, handoff in local.handoff_public : name => handoff if handoff.verification_record_id != "" }
  to       = module.service[each.key].cloudflare_dns_record.verification
  id       = "${each.value.zone_id}/${each.value.verification_record_id}"
}

import {
  for_each = local.handoff_internal
  to       = module.internal_service[each.key].railway_service.this
  id       = each.value.service_id
}

import {
  for_each = local.handoff_internal
  to       = module.internal_service[each.key].railway_variable_collection.this
  id       = join(":", concat([each.value.service_id, each.value.environment], each.value.variable_names))
}

import {
  for_each = local.handoff_aliases
  to       = railway_custom_domain.alias[each.key]
  id       = "${each.value.service_id}:${each.value.environment}:${each.key}"
}

import {
  for_each = local.handoff_aliases
  to       = cloudflare_dns_record.alias[each.key]
  id       = "${each.value.zone_id}/${each.value.record_id}"
}

import {
  for_each = local.handoff_aliases
  to       = cloudflare_dns_record.alias_verification[each.key]
  id       = "${each.value.zone_id}/${each.value.verification_record_id}"
}

import {
  for_each = local.handoff_roles
  to       = planetscale_postgres_branch_role.replication[each.key]
  id       = jsonencode(each.value)
}

output "adopted" {
  description = "Services whose handoff documents this run consumed."
  value       = sort(keys(local.handoff))
}
