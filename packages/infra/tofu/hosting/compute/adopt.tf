locals {
  adopt_public   = { for name, s in local.public : name => s if var.existing != null }
  adopt_internal = { for name, s in local.internal : name => s if var.existing != null }
}

# Never allocate replacements when recovering the existing service set.
import {
  for_each = var.existing == null ? {} : { project = var.existing.project_id }
  to       = railway_project.this
  id       = each.value
}
import {
  for_each = local.adopt_public
  to       = module.service[each.key].railway_service.this
  id       = var.existing.services[each.key].service_id
}
import {
  for_each = local.adopt_public
  to       = module.service[each.key].railway_variable_collection.this
  id       = "${var.existing.services[each.key].service_id}:production:${join(":", sort(tolist(var.existing.services[each.key].variable_names)))}"
}
import {
  for_each = local.adopt_public
  to       = module.service[each.key].railway_custom_domain.this
  id       = "${var.existing.services[each.key].service_id}:production:${each.value.hostname}"
}
import {
  for_each = local.adopt_internal
  to       = module.internal_service[each.key].railway_service.this
  id       = var.existing.services[each.key].service_id
}
import {
  for_each = local.adopt_internal
  to       = module.internal_service[each.key].railway_variable_collection.this
  id       = "${var.existing.services[each.key].service_id}:production:${join(":", sort(tolist(var.existing.services[each.key].variable_names)))}"
}
