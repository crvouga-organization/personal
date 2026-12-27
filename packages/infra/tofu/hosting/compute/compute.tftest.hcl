# Mock defaults require literal values. These are synthetic ordinal IDs.
mock_provider "railway" {
  mock_resource "railway_project" {
    defaults = {
      id                  = "00000000-0000-0000-0000-000000000001"
      default_environment = { id = "00000000-0000-0000-0000-000000000002", name = "production" }
    }
  }
  mock_resource "railway_custom_domain" {
    defaults = { id = "00000000-0000-0000-0000-000000000004" }
  }
  mock_resource "railway_service" {
    defaults = { id = "00000000-0000-0000-0000-000000000003" }
  }
}

variables {
  project_name  = "example"
  repository    = "example/site"
  image_owner   = "example"
  image_tag     = format("%040x", 1)
  railway_token = "fixture"
  manifest = {
    "$schema" = "./hosting.schema.json"
    services = {
      web = {
        build       = { dockerfile = "./Dockerfile", context = "." }
        port        = 8080
        hostname    = "web.example.test"
        health_path = "/health"
        env         = { PORT = "8080" }
        secrets     = ["INPUT"]
      }
    }
  }
  existing = {
    project_id     = "00000000-0000-0000-0000-000000000001"
    environment_id = "00000000-0000-0000-0000-000000000002"
    services = {
      web = {
        service_id     = "00000000-0000-0000-0000-000000000003"
        domain_id      = "00000000-0000-0000-0000-000000000004"
        variable_names = ["PORT", "INPUT"]
      }
    }
  }
  app_secrets = { INPUT = "fixture" }
}

run "public_service" {
  command = plan
  module { source = "./tests/fixture" }
  assert {
    condition = (
      length(module.service) == 1 && length(module.internal_service) == 0 &&
      output.services.web.image == "docker.io/example/site-web:${var.image_tag}" &&
      output.services.web.hostname == "web.example.test" &&
      output.services.web.health_path == "/health" &&
      nonsensitive(local.variables.web).INPUT == "fixture"
    )
    error_message = "Keep the public module address, deployed image path and runtime configuration."
  }
}

run "missing_secret" {
  command = plan
  module { source = "./tests/fixture" }
  variables { app_secrets = {} }
  expect_failures = [var.app_secrets]
}

run "provider_settings" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = { services = { web = {
      build = {}, port = 8080, hostname = "web.example.test", env = { PORT = "8080" }, secrets = ["INPUT"], railway = {}
    } } }
  }
  expect_failures = [var.manifest]
}

run "staged_aliases" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = { services = { web = {
      build   = {}, port = 8080, hostname = "web.example.test", env = { PORT = "8080" }, secrets = ["INPUT"]
      aliases = [{ hostname = "other.example.test", zone = "example.test" }]
    } } }
  }
  expect_failures = [var.manifest]
}

run "private_service" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = { services = { worker = {
      build   = {}, port = 8080, env = { PORT = "8080" }
      secrets = { RENAMED = "INPUT" }, observability = false
    } } }
    existing = {
      project_id     = "00000000-0000-0000-0000-000000000001"
      environment_id = "00000000-0000-0000-0000-000000000002"
      services = {
        worker = {
          service_id     = "00000000-0000-0000-0000-000000000003"
          variable_names = ["PORT", "RENAMED", "CONNECTION"]
        }
      }
    }
    database_url = "postgres://role:fixture@example-test.psdb.cloud/db?sslmode=require"
    database_env = { worker = "CONNECTION" }
    otel         = { endpoint = "https://metrics.example.test", headers = "fixture", resource_attributes = "fixture" }
  }
  assert {
    condition = (
      length(module.service) == 0 && length(module.internal_service) == 1 &&
      output.services.worker.hostname == null && output.services.worker.health_path == "/" &&
      local.variables.worker.RENAMED == "fixture" && local.variables.worker.CONNECTION == output.database_url &&
      !contains(keys(local.variables.worker), "OTEL_SERVICE_NAME")
    )
    error_message = "Keep the domain in private routing state, respect telemetry opt-out and resolve only the approved runtime inputs."
  }
}

run "reject_omitted_variables" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = { services = { web = {
      build = {}, port = 8080, hostname = "web.example.test", env = { PORT = "8080" }
    } } }
  }
  expect_failures = [var.existing]
}

run "initialize_new_project" {
  command = plan
  variables {
    existing   = null
    initialize = { repository = "example/site", project_name = "example" }
  }
  assert {
    condition = (
      output.initialization.existing.project_id == railway_project.this.id &&
      output.initialization.existing.services.web.service_id == module.service["web"].id &&
      output.initialization.routes.web.hostname == "web.example.test" &&
      toset(output.initialization.existing.services.web.variable_names) == toset(["INPUT", "PORT"])
    )
    error_message = "New projects must return the identities, variable names and public routing data for subsequent operator plans."
  }
}

run "reject_unconfirmed_creation" {
  command = plan
  variables { existing = null }
  expect_failures = [var.initialize]
}

run "reject_initializing_existing_project" {
  command = plan
  module { source = "./tests/fixture" }
  variables { initialize = { repository = "example/site", project_name = "example" } }
  expect_failures = [var.initialize]
}

run "new_services_keep_distinct_runtime_inputs" {
  command = plan
  variables {
    existing   = null
    initialize = { repository = "example/site", project_name = "example" }
    manifest = {
      services = {
        web  = { build = {}, port = 80, hostname = "web.example.test", env = { PORT = "80" }, secrets = ["INPUT"] }
        docs = { build = { context = "docs" }, port = 81, hostname = "docs.example.test", env = { PORT = "81" }, observability = false }
      }
    }
    otel = { endpoint = "https://metrics.example.test", headers = "fixture", resource_attributes = "fixture" }
  }
  assert {
    condition = (
      length(module.service) == 2 &&
      local.variables.web.OTEL_SERVICE_NAME == "web" && local.variables.web.INPUT == "fixture" &&
      local.variables.docs.PORT == "81" && length(local.variables.docs) == 1
    )
    error_message = "One service must never receive another service's secret values or telemetry."
  }
}

run "reject_port_mismatch" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = { services = { web = {
      build = {}, port = 8080, hostname = "web.example.test", env = { PORT = "80" }, secrets = ["INPUT"]
    } } }
  }
  expect_failures = [var.manifest]
}

run "disabled_projects_cannot_be_provisioned" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = {
      disabled = true
      services = { web = {
        build = {}, port = 8080, hostname = "web.example.test", env = { PORT = "8080" }, secrets = ["INPUT"]
      } }
    }
  }
  expect_failures = [var.manifest]
}
