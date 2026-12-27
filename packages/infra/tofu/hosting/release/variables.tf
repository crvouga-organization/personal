variable "credential" {
  type = object({
    token           = string
    token_id        = string
    project_id      = string
    environment_id  = string
    manifest_sha256 = optional(string)
    service_id      = optional(string)
    domain_id       = optional(string)
    services = optional(map(object({
      service_id = string
      domain_id  = string
    })))
  })
  sensitive = true
  nullable  = false

  # The existing bundles contain either a single pair or a map keyed by
  # service name. Never fall back from an incomplete bundle to another shape.
  validation {
    condition = (
      var.credential.services == null ?
      var.credential.service_id != null && var.credential.domain_id != null :
      var.credential.service_id == null && var.credential.domain_id == null && length(var.credential.services) > 0
    )
    error_message = "Provide one service/domain pair or a nonempty map of pairs."
  }
  validation {
    condition = length(trimspace(var.credential.token)) > 0 && alltrue([
      for id in concat(
        [var.credential.token_id, var.credential.project_id, var.credential.environment_id],
        var.credential.services == null ? [var.credential.service_id, var.credential.domain_id] :
        flatten([for s in values(var.credential.services) : [s.service_id, s.domain_id]])
      ) : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))
    ])
    error_message = "Provide the scoped project token and all verified binding IDs."
  }
  validation {
    # Hash the original file, including its schema reference and whitespace.
    condition     = var.credential.manifest_sha256 == null || var.credential.manifest_sha256 == filesha256("${path.root}/hosting.json")
    error_message = "The manifest differs from the approved runtime configuration."
  }
}

variable "repository" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9-]*/[a-z0-9]+([._-]+[a-z0-9]+)*$", var.repository))
    error_message = "Use the full owner/repository with the existing lowercase Docker image prefix."
  }
}

variable "image_tag" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[a-f0-9]{40}$", var.image_tag))
    error_message = "Release only a full Git revision."
  }
}

variable "image_owner" {
  type     = string
  nullable = false
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_-]*$", var.image_owner))
    error_message = "Use the existing Docker Hub namespace."
  }
}
