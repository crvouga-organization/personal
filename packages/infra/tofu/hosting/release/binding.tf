# Read the current identity and DNS proofs with the project-scoped token.
data "graphql_query" "binding" {
  for_each = local.services
  query_variables = {
    sid = local.targets[each.key].service_id
    eid = local.ids.environment_id
  }
  query = <<-GRAPHQL
    query Scope($sid: String!, $eid: String!) {
      projectToken { id projectId environmentId }
      serviceInstance(serviceId: $sid, environmentId: $eid) {
        serviceId environmentId serviceName
        domains {
          customDomains {
            id domain projectId environmentId serviceId targetPort
            status { verified verificationDnsHost verificationToken dnsRecords { recordType requiredValue purpose } }
          }
        }
      }
    }
  GRAPHQL
}

locals {
  bindings  = { for name, result in data.graphql_query.binding : name => jsondecode(result.query_response).data }
  instances = { for name, b in local.bindings : name => b.serviceInstance }
  domains   = { for name, s in local.instances : name => try(one(s.domains.customDomains), null) }
}

output "project_id" {
  value = local.ids.project_id
  precondition {
    condition     = try(local.manifest.disabled, false) == false && !can(local.manifest.edge)
    error_message = "Only enabled container services may be released here."
  }
  precondition {
    condition = (
      local.ids.services == null ? length(local.services) == 1 :
      toset(keys(local.services)) == toset(keys(local.ids.services)) &&
      length(distinct([for t in local.targets : t.service_id])) == length(local.services) &&
      length(distinct([for t in local.targets : t.domain_id])) == length(local.services)
    )
    error_message = "The service set must match the existing project credential."
  }
  precondition {
    condition = alltrue([for name, service in local.services : try(
      can(regex("^[a-z][a-z0-9-]{0,62}$", name)) &&
      can(keys(service.build)) && !can(service.image) && !can(service.aliases) && !can(service.railway) &&
      service.env.PORT == tostring(service.port) &&
      (var.credential.manifest_sha256 != null || (can(service.hostname) && !can(service.secrets) && length(service.env) == 1)),
      false
    )])
    error_message = "Release only built services with matching PORT. Extra environment variables, secret references and separate routing require an approved manifest digest."
  }
  precondition {
    condition = alltrue([for name, service in local.services : try(
      local.bindings[name].projectToken.id == local.ids.token_id &&
      local.bindings[name].projectToken.projectId == local.ids.project_id &&
      local.bindings[name].projectToken.environmentId == local.ids.environment_id &&
      local.instances[name].serviceId == local.targets[name].service_id &&
      local.instances[name].environmentId == local.ids.environment_id &&
      local.instances[name].serviceName == name &&
      local.domains[name].id == local.targets[name].domain_id &&
      local.domains[name].serviceId == local.targets[name].service_id &&
      local.domains[name].projectId == local.ids.project_id &&
      local.domains[name].environmentId == local.ids.environment_id &&
      local.domains[name].targetPort == service.port &&
      local.domains[name].status.verified == true &&
      can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?[.])+[a-z]{2,63}$", local.domains[name].domain)) &&
      (!can(service.hostname) || local.domains[name].domain == try(service.hostname, null)),
      false
    )])
    error_message = "The project token, service identity, environment or single verified domain differs from the approved deployment."
  }
}
