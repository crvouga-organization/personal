terraform {
  required_providers {
    graphql = { source = "sullivtr/graphql", version = "= 2.6.2" }
    railway = { source = "terraform-community-providers/railway", version = "= 0.6.2" }
  }
}

variable "service_id" { type = string }
variable "environment_id" { type = string }
variable "service" { type = any }
variable "image" { type = string }
variable "region" { type = string }

# The Railway provider does not expose these per-environment settings. The
# GraphQL provider owns their create/read/update lifecycle and detects drift.
# There are no shell provisioners or API controllers outside OpenTofu.
locals {
  # Bind both writes to the verified environment. Railway runs top-level
  # mutation fields serially. The release verifies the active image separately.
  connect_image   = <<-GRAPHQL
    mutation Image($serviceId: String!, $environmentId: String!, $image: String!) {
      serviceInstanceUpdate(serviceId: $serviceId, environmentId: $environmentId, input: {
        source: { image: $image }
      })
      serviceInstanceDeployV2(serviceId: $serviceId, environmentId: $environmentId)
    }
  GRAPHQL
  update_settings = <<-GRAPHQL
    mutation Settings_${substr(sha256(var.image), 0, 12)}($serviceId: String!, $environmentId: String!, $healthcheckPath: String, $sleepApplication: Boolean!, $startCommand: String, $drainingSeconds: Int, $healthcheckTimeout: Int) {
      serviceInstanceUpdate(serviceId: $serviceId, environmentId: $environmentId, input: {
        autoInstrumentationEnabled: false
        buildCommand: null
        builder: RAILPACK
        dockerfilePath: null
        drainingSeconds: $drainingSeconds
        healthcheckPath: $healthcheckPath
        healthcheckTimeout: $healthcheckTimeout
        ipv6EgressEnabled: false
        overlapSeconds: null
        preDeployCommand: null
        preDeployTimeoutSeconds: null
        railwayConfigFile: null
        restartPolicyMaxRetries: 10
        restartPolicyType: ON_FAILURE
        rootDirectory: null
        sleepApplication: $sleepApplication
        startCommand: $startCommand
        tracingEnabled: false
        watchPatterns: []
      })
    }
  GRAPHQL
}

resource "graphql_mutation" "settings" {
  mutation_variables = {
    serviceId          = var.service_id
    environmentId      = var.environment_id
    healthcheckPath    = try(var.service.railway.health_check, true) ? try(var.service.railway.health_path, var.service.health_path, "/") : "null"
    sleepApplication   = jsonencode(try(var.service.railway.sleep, true))
    startCommand       = try(var.service.railway.start_command, "null")
    drainingSeconds    = jsonencode(try(var.service.railway.draining_seconds, null))
    healthcheckTimeout = jsonencode(try(var.service.railway.health_timeout_seconds, null))
  }
  read_query_variables = {
    serviceId     = var.service_id
    environmentId = var.environment_id
  }
  compute_mutation_keys = {}
  # create_mutation is ForceNew in this provider; keep it stable so an image
  # revision updates settings in place without running the delete/reset mutation.
  create_mutation = replace(local.update_settings, "Settings_${substr(sha256(var.image), 0, 12)}", "Settings")
  update_mutation = local.update_settings
  read_query      = <<-GRAPHQL
    query Settings($serviceId: String!, $environmentId: String!) {
      serviceInstance(serviceId: $serviceId, environmentId: $environmentId) {
        serviceId
        environmentId
        autoInstrumentationEnabled
        buildCommand
        builder
        cronSchedule
        dockerfilePath
        drainingSeconds
        healthcheckPath
        healthcheckTimeout
        ipv6EgressEnabled
        overlapSeconds
        preDeployCommand
        preDeployTimeoutSeconds
        railwayConfigFile
        restartPolicyMaxRetries
        restartPolicyType
        rootDirectory
        sleepApplication
        startCommand
        tracingEnabled
        watchPatterns
      }
    }
  GRAPHQL
  delete_mutation = <<-GRAPHQL
    mutation Reset($serviceId: String!, $environmentId: String!) {
      serviceInstanceUpdate(serviceId: $serviceId, environmentId: $environmentId, input: {
        autoInstrumentationEnabled: false
        buildCommand: null
        builder: RAILPACK
        dockerfilePath: null
        drainingSeconds: null
        healthcheckPath: null
        healthcheckTimeout: null
        ipv6EgressEnabled: false
        overlapSeconds: null
        preDeployCommand: null
        preDeployTimeoutSeconds: null
        railwayConfigFile: null
        restartPolicyMaxRetries: 10
        restartPolicyType: ON_FAILURE
        rootDirectory: null
        sleepApplication: false
        startCommand: null
        tracingEnabled: false
        watchPatterns: []
      })
    }
  GRAPHQL
  delete_mutation_variables = {
    serviceId     = var.service_id
    environmentId = var.environment_id
  }
  # The provider replaces this resource when the create or delete mutation
  # text changes, and a replacement first runs the reset mutation stored in
  # state. Edit those texts without replacing; settings changes still apply
  # through update_mutation.
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [create_mutation, delete_mutation]
  }
}

# Apply the declared service settings before starting the new deployment.
resource "graphql_mutation" "image" {
  depends_on = [graphql_mutation.settings]
  mutation_variables = {
    serviceId     = var.service_id
    environmentId = var.environment_id
    image         = var.image
  }
  read_query_variables = {
    serviceId     = var.service_id
    environmentId = var.environment_id
  }
  compute_mutation_keys = {}
  create_mutation       = local.connect_image
  update_mutation       = local.connect_image
  read_query            = <<-GRAPHQL
    query Image($serviceId: String!, $environmentId: String!) {
      serviceInstance(serviceId: $serviceId, environmentId: $environmentId) {
        serviceId
        environmentId
        source {
          image
        }
      }
    }
  GRAPHQL
  # Services are never destroyed (prevent_destroy); deleting this record
  # leaves the deployed image in place.
  delete_mutation = <<-GRAPHQL
    query Keep($serviceId: String!) {
      service(id: $serviceId) {
        id
      }
    }
  GRAPHQL
  delete_mutation_variables = {
    serviceId = var.service_id
  }
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [create_mutation, delete_mutation]
  }
}
