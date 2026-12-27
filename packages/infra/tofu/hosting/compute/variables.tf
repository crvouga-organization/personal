locals {
  schema = jsondecode(file("${path.module}/../hosting.schema.json"))
}

variable "manifest" {
  validation {
    condition     = try(var.manifest.disabled, false) == false && !can(var.manifest.edge)
    error_message = "Only enabled container services may be provisioned here."
  }
  type        = any
  nullable    = false
  description = "The validated, provider-neutral hosting.json, including its original $schema string."

  validation {
    condition = try(
      length(setsubtract(keys(var.manifest), keys(local.schema.properties))) == 0 &&
      length(var.manifest.services) > 0 && length(var.manifest.services) <= local.schema.properties.services.maxProperties &&
      alltrue([for name, s in var.manifest.services :
        can(regex(local.schema.properties.services.propertyNames.pattern, name)) &&
        length(setsubtract(keys(s), keys(local.schema["$defs"].service.properties))) == 0 &&
        can(keys(s.build)) && !can(s.aliases) &&
        s.port >= 1 && s.port <= 65535 && floor(s.port) == s.port && s.env.PORT == tostring(s.port) &&
        (!can(s.hostname) || can(regex(local.schema["$defs"].hostname.pattern, s.hostname))) &&
        can(regex(local.schema["$defs"].service.properties.health_path.pattern, try(s.health_path, "/")))
      ]), false
    )
    error_message = "Use validated built services with matching PORT, no provider settings and no aliases. Staged alias records stay with their original owner."
  }
}

variable "initialize" {
  description = "Confirm both names only for the reviewed initial creation of a new public project."
  type        = object({ repository = string, project_name = string })
  default     = null
  validation {
    condition = var.initialize == null ? var.existing != null : (
      var.existing == null && var.initialize.repository == var.repository &&
      var.initialize.project_name == var.project_name && length(trimspace(var.project_name)) > 0 &&
      length(local.internal) == 0
    )
    error_message = "Supply existing identities or explicitly confirm a new public repository and project. Never combine both modes."
  }
}

variable "existing" {
  description = "Verified identities and the complete approved set of runtime variable names for each service."
  type = object({
    project_id     = string
    environment_id = string
    services = map(object({
      service_id     = string
      domain_id      = optional(string)
      variable_names = set(string)
    }))
  })
  default = null
  validation {
    condition = var.existing == null ? true : (
      toset(keys(var.existing.services)) == toset(keys(local.services)) &&
      alltrue([for name, s in var.existing.services : (s.domain_id != null) == contains(keys(local.public), name)]) &&
      alltrue([for id in concat([var.existing.project_id, var.existing.environment_id],
        flatten([for s in var.existing.services : s.domain_id == null ? [s.service_id] : [s.service_id, s.domain_id]])
      ) : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))]) &&
      length(distinct([for s in var.existing.services : s.service_id])) == length(var.existing.services)
    )
    error_message = "Use the existing project, environment, unique services and public domain IDs. Private service domains belong in separate routing state."
  }
  validation {
    condition = var.existing == null ? true : alltrue([for name, s in var.existing.services :
      try(toset(keys(local.variables[name])) == s.variable_names, false)
    ])
    error_message = "The complete variable collection must match the approved variable names. Review all additions and removals before proceeding."
  }
}

variable "railway_token" {
  type      = string
  nullable  = false
  sensitive = true
  validation {
    condition     = length(trimspace(var.railway_token)) > 0
    error_message = "Provide the project operator credential."
  }
}

variable "repository" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]*/[a-z0-9]+([._-]+[a-z0-9]+)*$", var.repository))
    error_message = "Use owner/name with the same lowercase image prefix as the release."
  }
}

variable "project_name" { type = string }
variable "image_owner" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_-]*$", var.image_owner))
    error_message = "Supply the Docker Hub namespace used by the release."
  }
}
variable "image_tag" {
  type = string
  validation {
    condition     = can(regex("^[a-f0-9]{40}$", var.image_tag))
    error_message = "Supply the full Git revision of the active deployment."
  }
}

variable "app_secrets" {
  type      = map(string)
  sensitive = true
  nullable  = false
  default   = {}
  validation {
    condition = alltrue([for name, refs in local.secret_refs :
      alltrue([for env, key in refs :
        try(length(var.app_secrets[key]) > 0, false) && !contains(keys(local.services[name].env), env)
      ])
    ])
    error_message = "Resolve every runtime secret reference from protected inputs and keep secret and plain environment names distinct."
  }
}

variable "database_url" {
  type      = string
  sensitive = true
  default   = null
  validation {
    condition = var.database_url == null ? length(var.database_env) == 0 : (
      length(var.database_env) > 0 &&
      can(regex("^postgres://[^:/@ ]+:[^/@ ]+@[a-z0-9.-]+[.]psdb[.]cloud/[a-zA-Z0-9_-]+[?]sslmode=require$", var.database_url))
    )
    error_message = "Supply the original TLS role connection and its explicit service bindings together."
  }
}

variable "database_env" {
  description = "Service name to runtime variable name for the verified database connection."
  type        = map(string)
  default     = {}
  nullable    = false
  validation {
    condition = alltrue([for name, env in var.database_env : try(
      can(regex(local.schema["$defs"].variable.pattern, env)) &&
      !contains(keys(local.services[name].env), env) && !contains(keys(local.secret_refs[name]), env),
      false
    )])
    error_message = "Each database binding needs an existing service and a dedicated variable name."
  }
}

variable "otel" {
  type = object({
    endpoint            = string
    headers             = string
    resource_attributes = string
  })
  default   = null
  sensitive = true
}
