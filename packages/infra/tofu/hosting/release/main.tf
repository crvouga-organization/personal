locals {
  manifest = jsondecode(file("${path.root}/hosting.json"))
  services = local.manifest.services
  ids      = nonsensitive({ for key, value in var.credential : key => value if !contains(["token", "manifest_sha256"], key) })
  targets = local.ids.services != null ? local.ids.services : {
    for name in keys(local.services) : name => {
      service_id = local.ids.service_id
      domain_id  = local.ids.domain_id
    }
  }
  images = { for name in keys(local.services) : name => "docker.io/${var.image_owner}/${split("/", var.repository)[1]}-${name}:${var.image_tag}" }

  # Pass only deployment probe settings to the rollout module. Environment
  # variables, credentials, services and domains remain in their owning states.
  probes = { for name, service in local.services : name => {
    health_path = try(service.health_path, "/")
    railway     = { health_check = try(service.health_check, true) }
  } }
}

# Preserve both module paths in existing encrypted states. A service without a
# manifest hostname still has a verified domain in a separate routing state.
module "service" {
  source         = "./rollout"
  for_each       = { for name, service in local.services : name => service if can(service.hostname) }
  service_id     = local.targets[each.key].service_id
  environment_id = local.ids.environment_id
  image          = local.images[each.key]
  region         = "us-west2"
  service        = local.probes[each.key]
}

module "internal_service" {
  source         = "./rollout"
  for_each       = { for name, service in local.services : name => service if !can(service.hostname) }
  service_id     = local.targets[each.key].service_id
  environment_id = local.ids.environment_id
  image          = local.images[each.key]
  region         = "us-west2"
  service        = local.probes[each.key]
}

output "services" {
  value = { for name, service in local.services : name => {
    hostname    = try(service.hostname, null)
    health_path = local.probes[name].health_path
    image       = local.images[name]
  } }
}
