mock_provider "railway" {
  mock_resource "railway_service" {
    defaults = { id = "12345678-1234-4234-8234-123456789014" }
  }
  mock_resource "railway_custom_domain" {
    defaults = {
      dns_record_value          = "service.up.railway.app"
      verification_host_label   = "_railway-verify.app.example.com"
      verification_record_value = "verification-value"
    }
  }
}
mock_provider "graphql" {}
mock_provider "cloudflare" {}
mock_provider "planetscale" {}
mock_provider "vault" {
  override_data {
    target = data.vault_kv_secret_v2.deployer
    values = {
      data = {
        RAILWAY_TOKEN                = "railway-token"
        CLOUDFLARE_API_TOKEN         = "cloudflare-token"
        PLANETSCALE_SERVICE_TOKEN_ID = "planetscale-id"
        PLANETSCALE_SERVICE_TOKEN    = "planetscale-token"
        RAILWAY_PROJECT_ID           = "12345678-1234-4234-8234-123456789012"
        RAILWAY_ENVIRONMENT_ID       = "12345678-1234-4234-8234-123456789013"
        RAILWAY_REGION               = "us-west2"
        PRIMARY_ZONE                 = "example.com"
        ZONES                        = "{\"example.com\":\"zone-primary\",\"example.app\":\"zone-other\"}"
        IMAGE_REPOSITORY_PREFIX      = "ghcr.io/example/platform-"
        POSTGRES_ORGANIZATION        = "org"
        POSTGRES_DATABASE            = "db"
        POSTGRES_BRANCH              = "main"
      }
    }
  }
  override_data {
    target = data.vault_kv_secret_v2.platform
    values = {
      data = {
        DATABASE_URL                = "postgres://shared"
        S3_BUCKET                   = "bucket"
        OTEL_EXPORTER_OTLP_ENDPOINT = "https://otlp.example.com"
        OTEL_EXPORTER_OTLP_HEADERS  = "Authorization=Basic x"
        OTEL_RESOURCE_ATTRIBUTES    = "deployment.environment.name=production"
      }
    }
  }
  override_data {
    target = data.vault_kv_secret_v2.app
    values = { data = { SESSION_SECRET = "session", UPSTREAM = "postgres://replication" } }
  }
  override_data {
    target = data.vault_kv_secrets_list_v2.handoff
    values = { names = [] }
  }
}

variables {
  state_passphrase = "test-only-passphrase-of-at-least-32-characters"
  repository       = "owner/app"
  image_tag        = "revision"
  manifest = {
    "$schema" = "https://raw.githubusercontent.com/crvouga-organization/personal/main/packages/infra/app/hosting.schema.json"
    services = {
      web = {
        build       = { dockerfile = "./Dockerfile", context = "." }
        hostname    = "web.example.com"
        aliases     = [{ hostname = "www.example.app", zone = "example.app", proxied = true }]
        port        = 8080
        health_path = "/health"
        railway     = { sleep = false }
        env         = { PORT = 8080, MODE = "production" }
        secrets     = ["SESSION_SECRET"]
        platform    = { DATABASE_URL = "DATABASE_URL", BUCKET = "S3_BUCKET" }
      }
      sidecar = {
        image         = "ghcr.io/vendor/sidecar:1.0.0"
        port          = 4848
        observability = false
        secrets       = { UPSTREAM_DB = "UPSTREAM" }
        database      = { replication_role = "sidecar-replication" }
        railway       = { volume = { name = "data", mount_path = "/data" } }
      }
    }
  }
}

run "hosts_the_manifest" {
  command = plan
  assert {
    condition     = module.service["web"].id != null && length(module.service) == 1 && length(module.internal_service) == 1
    error_message = "Services with a hostname are public; the others are internal."
  }
  assert {
    condition     = local.images["web"] == "ghcr.io/example/platform-web:revision" && local.images["sidecar"] == "ghcr.io/vendor/sidecar:1.0.0"
    error_message = "Built services use the platform registry and run revision; others keep their image."
  }
  assert {
    condition = nonsensitive(local.variables["web"]) == {
      PORT                        = "8080"
      MODE                        = "production"
      DATABASE_URL                = "postgres://shared"
      BUCKET                      = "bucket"
      SESSION_SECRET              = "session"
      OTEL_SERVICE_NAME           = "web"
      OTEL_EXPORTER_OTLP_ENDPOINT = "https://otlp.example.com"
      OTEL_EXPORTER_OTLP_HEADERS  = "Authorization=Basic x"
      OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf"
      OTEL_RESOURCE_ATTRIBUTES    = "deployment.environment.name=production"
    }
    error_message = "Variables combine env, platform values, the repository's secrets and telemetry."
  }
  assert {
    condition     = nonsensitive(local.variables["sidecar"]) == { UPSTREAM_DB = "postgres://replication" }
    error_message = "A service can opt out of telemetry and rename a secret."
  }
  assert {
    condition     = cloudflare_dns_record.alias["www.example.app"].zone_id == "zone-other" && cloudflare_dns_record.alias["www.example.app"].proxied
    error_message = "Aliases resolve their zone through the platform's zone map."
  }
  assert {
    condition     = planetscale_postgres_branch_role.replication["sidecar"].name == "sidecar-replication" && planetscale_postgres_branch_role.replication["sidecar"].with_replication
    error_message = "A requested replication role is created on the shared branch."
  }
  assert {
    condition     = vault_kv_secret_v2.registry.name == "registry/apps/owner/app"
    error_message = "The registry document is scoped to the repository."
  }
}

run "rejects_ambiguous_services" {
  command = plan
  variables {
    manifest = { services = { web = { image = "x", build = { dockerfile = "Dockerfile" }, port = 80 } } }
  }
  expect_failures = [var.manifest]
}

run "rejects_unknown_fields" {
  command = plan
  variables {
    manifest = { services = { web = { image = "x", port = 80, replica = 2 } } }
  }
  expect_failures = [var.manifest]
}

run "rejects_unknown_top_level_fields" {
  command = plan
  variables {
    manifest = { services = { web = { image = "x", port = 80 } }, service = {} }
  }
  expect_failures = [var.manifest]
}

# tofu test cannot import, so only the selection is checked: a handoff for a
# service this manifest does not declare is never adopted.
run "ignores_other_handoffs" {
  command = plan
  override_data {
    target = data.vault_kv_secrets_list_v2.handoff
    values = { names = ["other"] }
  }
  assert {
    condition     = length(local.handoff) == 0 && length(local.handoff_aliases) == 0
    error_message = "Only this manifest's services are adopted."
  }
}
