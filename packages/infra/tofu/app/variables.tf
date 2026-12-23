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
  description = "The repository's platform.json (see packages/infra/app/README.md)."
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
}
