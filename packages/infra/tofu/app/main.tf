locals {
  mount    = "secret"
  zones    = jsondecode(local.facts["ZONES"])
  services = var.manifest.services
  public   = { for name, service in local.services : name => service if try(service.hostname, null) != null }
  internal = { for name, service in local.services : name => service if try(service.hostname, null) == null }

  # A list names keys that keep their name; an object maps an environment
  # variable to the document key it reads.
  secret_refs   = { for name, service in local.services : name => try(tomap(service.secrets), { for key in try(service.secrets, []) : key => key }) }
  platform_refs = { for name, service in local.services : name => try(tomap(service.platform), { for key in try(service.platform, []) : key => key }) }
  uses_secrets  = anytrue([for refs in values(local.secret_refs) : length(refs) > 0])

  platform    = data.vault_kv_secret_v2.platform.data
  app_secrets = local.uses_secrets ? data.vault_kv_secret_v2.app[0].data : {}
  stored_keys = nonsensitive(keys(local.app_secrets))

  observability = alltrue([for key in ["OTEL_EXPORTER_OTLP_ENDPOINT", "OTEL_EXPORTER_OTLP_HEADERS", "OTEL_RESOURCE_ATTRIBUTES"] : contains(keys(local.platform), key)])

  variables = { for name, service in local.services : name => merge(
    { for key, value in try(service.env, {}) : key => tostring(value) },
    { for env, key in local.platform_refs[name] : env => local.platform[key] },
    { for env, key in local.secret_refs[name] : env => local.app_secrets[key] },
    local.observability && try(service.observability, true) ? {
      OTEL_SERVICE_NAME           = name
      OTEL_EXPORTER_OTLP_ENDPOINT = local.platform["OTEL_EXPORTER_OTLP_ENDPOINT"]
      OTEL_EXPORTER_OTLP_HEADERS  = local.platform["OTEL_EXPORTER_OTLP_HEADERS"]
      OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf"
      OTEL_RESOURCE_ATTRIBUTES    = local.platform["OTEL_RESOURCE_ATTRIBUTES"]
    } : {}
  ) }

  images = { for name, service in local.services : name =>
    try(service.image, "${local.facts["IMAGE_REPOSITORY_PREFIX"]}${name}:${var.image_tag}")
  }

  # The shared modules take the platform's service shape.
  module_services = { for name, service in local.services : name => merge(service, {
    id          = name
    port        = tonumber(service.port)
    health_path = try(service.health_path, "/")
    railway     = merge(try(service.railway, {}), { health_check = try(service.health_check, true) })
  }) }

  replication_roles = { for name, service in local.services : name => service.database.replication_role if try(service.database.replication_role, null) != null }

  aliases = merge([for name, service in local.public : {
    for alias in try(service.aliases, []) : alias.hostname => merge(alias, { service = name })
  }]...)
}

data "vault_kv_secret_v2" "deployer" {
  mount = local.mount
  name  = "platform/deployer"
}

data "vault_kv_secret_v2" "platform" {
  mount = local.mount
  name  = "platform/prd"
}

data "vault_kv_secret_v2" "app" {
  count = local.uses_secrets ? 1 : 0
  mount = local.mount
  name  = "apps/${var.repository}/prd"
}

check "declared_secrets" {
  assert {
    condition     = alltrue(flatten([for name, refs in local.secret_refs : [for key in values(refs) : contains(local.stored_keys, key)]]))
    error_message = "Store every declared secret in secret/apps/${var.repository}/prd: ${join(", ", distinct(flatten([for name, refs in local.secret_refs : [for key in values(refs) : key if !contains(local.stored_keys, key)]])))}."
  }
}

module "service" {
  for_each       = local.public
  source         = "../modules/railway-service"
  project_id     = local.facts["RAILWAY_PROJECT_ID"]
  environment_id = local.facts["RAILWAY_ENVIRONMENT_ID"]
  zone_id        = local.zones[local.facts["PRIMARY_ZONE"]]
  region         = local.facts["RAILWAY_REGION"]
  service        = local.module_services[each.key]
  image          = local.images[each.key]
  variables      = local.variables[each.key]
}

module "internal_service" {
  for_each       = local.internal
  source         = "../modules/railway-internal-service"
  project_id     = local.facts["RAILWAY_PROJECT_ID"]
  environment_id = local.facts["RAILWAY_ENVIRONMENT_ID"]
  region         = local.facts["RAILWAY_REGION"]
  service        = local.module_services[each.key]
  image          = local.images[each.key]
  variables      = local.variables[each.key]
}

# Additional hostnames in any zone the platform hosts.
resource "railway_custom_domain" "alias" {
  for_each       = local.aliases
  domain         = each.key
  environment_id = local.facts["RAILWAY_ENVIRONMENT_ID"]
  service_id     = module.service[each.value.service].id
  target_port    = local.module_services[each.value.service].port
}

resource "cloudflare_dns_record" "alias" {
  for_each = local.aliases
  zone_id  = local.zones[each.value.zone]
  name     = each.key
  type     = "CNAME"
  content  = railway_custom_domain.alias[each.key].dns_record_value
  ttl      = 1
  proxied  = try(each.value.proxied, false)
}

resource "cloudflare_dns_record" "alias_verification" {
  for_each = local.aliases
  zone_id  = local.zones[each.value.zone]
  name     = railway_custom_domain.alias[each.key].verification_host_label
  type     = "TXT"
  content  = railway_custom_domain.alias[each.key].verification_record_value
  ttl      = 1
}

# A logical-replication role on the shared database. Its password exists only
# at creation, so the connection URL lives in the repository's own document.
resource "planetscale_postgres_branch_role" "replication" {
  for_each         = local.replication_roles
  organization     = local.facts["POSTGRES_ORGANIZATION"]
  database         = local.facts["POSTGRES_DATABASE"]
  branch           = local.facts["POSTGRES_BRANCH"]
  name             = each.value
  inherited_roles  = ["postgres"]
  with_replication = true
  lifecycle { prevent_destroy = true }
}

# What this repository hosts, for platform health checks. Hostnames and ports
# only: never a value from a secret document.
resource "vault_kv_secret_v2" "registry" {
  mount = local.mount
  name  = "registry/apps/${var.repository}"
  data_json = jsonencode({
    repository = var.repository
    services = jsonencode({ for name, service in local.module_services : name => {
      hostname    = try(service.hostname, null)
      health_path = service.health_path
      port        = service.port
      aliases     = [for alias in try(service.aliases, []) : alias.hostname]
    } })
  })
}

output "services" {
  value = { for name, service in local.module_services : name => {
    hostname    = try(service.hostname, null)
    health_path = service.health_path
    image       = local.images[name]
  } }
}
