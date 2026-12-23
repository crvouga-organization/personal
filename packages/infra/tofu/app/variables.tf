variable "state_passphrase" {
  type      = string
  sensitive = true
  validation {
    condition     = length(var.state_passphrase) >= 32
    error_message = "Use at least 32 characters for state encryption."
  }
}

variable "repository" {
  type        = string
  description = "owner/name of the application repository (the GitHub OIDC repository claim)."
  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.repository))
    error_message = "Use owner/name."
  }
}

variable "image_tag" {
  type        = string
  description = "Revision of every image this run built from the repository."
}

variable "manifest" {
  type        = any
  description = "The repository's hosting.json (packages/infra/app/hosting.schema.json)."
  validation {
    condition = alltrue([for name, service in try(var.manifest.services, {}) :
      can(regex("^[a-z][a-z0-9-]{0,62}$", name)) &&
      (try(service.image, null) == null) != (try(service.build, null) == null) &&
      can(tonumber(service.port))
    ])
    error_message = "Each service needs a lowercase name, exactly one of build or image, and a port."
  }
  validation {
    condition     = length(try(var.manifest.services, {})) > 0
    error_message = "Declare at least one service."
  }
  # The deployment workflow validates the whole schema; the same file keeps
  # this root from accepting a field the schema does not define.
  validation {
    condition = (
      length(setsubtract(keys(var.manifest), keys(jsondecode(file("${path.module}/../../app/hosting.schema.json")).properties))) == 0 &&
      alltrue([for service in values(try(var.manifest.services, {})) :
        length(setsubtract(keys(service), keys(jsondecode(file("${path.module}/../../app/hosting.schema.json"))["$defs"].service.properties))) == 0
      ])
    )
    error_message = "hosting.json has a field packages/infra/app/hosting.schema.json does not define."
  }
}
