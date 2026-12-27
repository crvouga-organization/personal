mock_provider "graphql" {}

variables {
  service_id     = "12345678-1234-4234-8234-123456789014"
  environment_id = "12345678-1234-4234-8234-123456789013"
  region         = "us-east4"
  image          = "ghcr.io/example/app:revision"
  service = {
    id          = "app"
    hostname    = "app.example.com"
    port        = 8080
    health_path = "/health"
    railway     = { sleep = false }
  }
}

run "image_and_environment" {
  command = plan
  assert {
    condition = (
      graphql_mutation.image.mutation_variables.environmentId == var.environment_id &&
      graphql_mutation.image.mutation_variables.serviceId == var.service_id &&
      graphql_mutation.image.mutation_variables.image == var.image &&
      strcontains(graphql_mutation.image.update_mutation, "serviceInstanceUpdate(serviceId: $serviceId, environmentId: $environmentId") &&
      strcontains(graphql_mutation.image.update_mutation, "serviceInstanceDeployV2(serviceId: $serviceId, environmentId: $environmentId)") &&
      !strcontains(graphql_mutation.image.update_mutation, "serviceConnect(")
    )
    error_message = "Both image changes and deployments must be bound to the same environment."
  }
  assert {
    condition     = graphql_mutation.settings.mutation_variables.sleepApplication == "false"
    error_message = "Always-on services must retain their sleep setting."
  }
  assert {
    condition     = graphql_mutation.settings.mutation_variables.healthcheckPath == "/health"
    error_message = "Healthcheck configuration must be managed by OpenTofu."
  }
  assert {
    condition = alltrue([
      strcontains(graphql_mutation.settings.create_mutation, "builder: RAILPACK"),
      strcontains(graphql_mutation.settings.create_mutation, "restartPolicyType: ON_FAILURE"),
      strcontains(graphql_mutation.settings.create_mutation, "ipv6EgressEnabled: false"),
      strcontains(graphql_mutation.settings.create_mutation, "tracingEnabled: false"),
      strcontains(graphql_mutation.settings.create_mutation, "watchPatterns: []"),
    ])
    error_message = "Mutable Railway build and deploy settings must remain owned by OpenTofu."
  }
}

run "locked_writer_handoff" {
  command = plan
  variables {
    service = {
      id          = "writer"
      hostname    = "writer.example.com"
      port        = 20128
      health_path = "/api/health"
      railway     = { sleep = false, health_check = false }
    }
  }
  assert {
    condition     = graphql_mutation.settings.mutation_variables.healthcheckPath == "null"
    error_message = "Disable only the Railway deploy probe so the old writer can stop before the new writer restores. Public health probes remain enabled."
  }
}

run "volume_backed_writer" {
  command = plan
  variables {
    service = {
      id          = "stateful-app"
      hostname    = "stateful.example.com"
      port        = 8080
      health_path = "/health"
      railway = {
        replicas               = 1
        volume                 = { name = "working", mount_path = "/var/lib/app" }
        draining_seconds       = 60
        health_timeout_seconds = 180
      }
    }
  }
  assert {
    condition     = graphql_mutation.settings.mutation_variables.drainingSeconds == "60" && graphql_mutation.settings.mutation_variables.healthcheckTimeout == "180"
    error_message = "Restore and graceful shutdown require explicit platform time budgets."
  }
}
