terraform {
  required_version = "~> 1.13.0"
  required_providers {
    railway = { source = "terraform-community-providers/railway", version = "= 0.6.2" }
  }
}

provider "railway" { token = var.railway_token }

locals {
  services = var.manifest.services
  public   = { for name, s in local.services : name => s if can(s.hostname) }
  internal = { for name, s in local.services : name => s if !can(s.hostname) }

  images = { for name in keys(local.services) : name => "docker.io/${var.image_owner}/${split("/", var.repository)[1]}-${name}:${var.image_tag}" }

  secret_refs = { for name, s in local.services : name => try(tomap(s.secrets), { for key in try(s.secrets, []) : key => key }) }

  variables = { for name, s in local.services : name => merge(
    s.env,
    { for env, key in local.secret_refs[name] : env => lookup(var.app_secrets, key, null) },
    { for target, env in var.database_env : env => var.database_url if target == name },
    var.otel != null && try(s.observability, true) ? {
      OTEL_SERVICE_NAME           = name
      OTEL_EXPORTER_OTLP_ENDPOINT = var.otel.endpoint
      OTEL_EXPORTER_OTLP_HEADERS  = var.otel.headers
      OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf"
      OTEL_RESOURCE_ATTRIBUTES    = var.otel.resource_attributes
    } : {}
  ) }
}

resource "railway_project" "this" {
  name = var.project_name
  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = length(distinct([for s in local.public : s.hostname])) == length(local.public)
      error_message = "Each public service needs a unique hostname."
    }
    postcondition {
      condition     = var.existing == null ? true : self.id == var.existing.project_id && self.default_environment.id == var.existing.environment_id
      error_message = "The project and default environment must match the verified operator state."
    }
  }
}

module "service" {
  for_each       = local.public
  source         = "./modules/public"
  project_id     = railway_project.this.id
  environment_id = railway_project.this.default_environment.id
  name           = each.key
  service_id     = var.existing == null ? null : var.existing.services[each.key].service_id
  domain_id      = var.existing == null ? null : var.existing.services[each.key].domain_id
  hostname       = each.value.hostname
  port           = each.value.port
  image          = local.images[each.key]
  variables      = local.variables[each.key]
}

module "internal_service" {
  for_each       = local.internal
  source         = "./modules/internal"
  project_id     = railway_project.this.id
  environment_id = railway_project.this.default_environment.id
  name           = each.key
  service_id     = var.existing == null ? null : var.existing.services[each.key].service_id
  image          = local.images[each.key]
  variables      = local.variables[each.key]
}

output "project_id" { value = railway_project.this.id }
output "services" {
  value = { for name, s in local.services : name => {
    hostname    = try(s.hostname, null)
    health_path = try(s.health_path, "/")
    image       = local.images[name]
  } }
}
output "database_url" {
  value     = var.database_url
  sensitive = true
}

# Existing snapshots carry no bootstrap outputs. Return only the metadata
# needed to pin a newly created project and review its routing inputs.
output "initialization" {
  sensitive = true
  value = var.initialize == null ? null : {
    existing = {
      project_id     = railway_project.this.id
      environment_id = railway_project.this.default_environment.id
      services       = { for name, service in module.service : name => service.identity }
    }
    routes = { for name, service in module.service : name => service.route }
  }
}
