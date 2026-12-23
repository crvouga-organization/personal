mock_provider "vault" {
  mock_data "vault_kv_secret_v2" {
    defaults = { data = { NIX_CACHE_PRIVATE_KEY_PEM = "mock-existing-key" } }
  }
}
mock_provider "random" {}
mock_provider "tls" {}


run "reject_unsafe_auth_agent_id" {
  command = plan
  variables {
    auth_agent_credentials = {
      app_dev = {
        config = "dev", repository = "owner/app", subject = "repo:owner/app:ref:refs/heads/main"
      }
    }
  }
  expect_failures = [var.auth_agent_credentials]
}

run "auth_agent_credential_isolation" {
  command = plan
  variables {
    auth_agent_credentials = {
      app-dev = {
        config = "dev", repository = "owner/app", subject = "repo:owner/app:ref:refs/heads/main", generation = 2
      }
      app-prd = {
        config = "prd", repository = "owner/app", subject = "repo:owner/app:environment:production"
      }
    }
  }
  assert {
    condition = alltrue([for id, credential in var.auth_agent_credentials :
      vault_kv_secret_v2.auth_agent[id].name == "auth-relay-agents/${id}/${credential.config}" &&
      vault_policy.auth_agent[id].policy == "path \"secret/data/auth-relay-agents/${id}/${credential.config}\" {\n  capabilities = [\"read\"]\n}\n" &&
      vault_jwt_auth_backend_role.auth_agent[id].bound_claims.repository == credential.repository &&
      vault_jwt_auth_backend_role.auth_agent[id].bound_claims.sub == credential.subject &&
      vault_jwt_auth_backend_role.auth_agent[id].bound_claims_type == "string" &&
      vault_jwt_auth_backend_role.auth_agent[id].token_no_default_policy &&
      vault_jwt_auth_backend_role.auth_agent[id].token_max_ttl == 600 &&
      random_password.auth_agent[id].length == 48 && !random_password.auth_agent[id].special
    ])
    error_message = "Agent credentials must be independently generated in isolated documents with read-only exact-subject CI policies."
  }
  assert {
    condition = alltrue([for policy in ["ci-read", "personal-read", "dev-read"] :
      !strcontains(vault_policy.this[policy].policy, "auth-relay-agents") &&
      !strcontains(vault_policy.this[policy].policy, "path \"secret/data/*\"")
    ]) && random_password.auth_agent["app-dev"].keepers.generation == "2"
    error_message = "Shared application policies cannot expose registration credentials; rotation uses generation keepers."
  }
}

run "reject_auth_agent_repository_subject_mismatch" {
  command = plan
  variables {
    auth_agent_credentials = {
      app-dev = { config = "dev", repository = "owner/app", subject = "repo:attacker/app:ref:refs/heads/main" }
    }
  }
  expect_failures = [var.auth_agent_credentials]
}

run "reject_auth_agent_wildcard_subject" {
  command = plan
  variables {
    auth_agent_credentials = {
      app-prd = { config = "prd", repository = "owner/app", subject = "repo:owner/app:*" }
    }
  }
  expect_failures = [var.auth_agent_credentials]
}

# The remote states hold real credentials; the plan only needs their shape.
override_data {
  target = data.terraform_remote_state.foundation
  values = {
    outputs = {
      buckets = { development = "dev-bucket", production = "prd-bucket" }
      dedicated_object_store_keys = {
        fleet-state    = { access_key_id = "state-id", secret_access_key = "state-key" }
        beszel-backups = { access_key_id = "monitoring-id", secret_access_key = "monitoring-key" }
      }
      r2_access_key_id     = "r2-key"
      r2_secret_access_key = "r2-secret"
      router_token         = "router-token"
      local_tunnel_tokens  = { beszel = "fixture-beszel-tunnel" }
      inference_staging_credentials = {
        origin_tokens = { for id in ["mac-mini-asahi", "mac-studio-asahi", "ms-a2-1", "ms-a2-2"] : id => "fixture-origin-${id}" }
        tunnel_tokens = { for id in ["mac-mini-asahi", "mac-studio-asahi", "ms-a2-1", "ms-a2-2"] : id => "fixture-tunnel-${id}" }
      }
      database_url = "postgres://owner:secret@db.example.net/app?sslmode=require"
      application_deployer = {
        RAILWAY_TOKEN    = "fixture-railway"
        STATE_PASSPHRASE = "fixture-application-state-passphrase"
      }
      auth_console_database = {
        production    = "postgres://console-prd:secret@db.example.net/app?sslmode=verify-full"
        nonproduction = "postgres://console-dev:secret@db.example.net/app?sslmode=verify-full"
      }
    }
  }
}
# One override covers both realm states (auth-production / auth-nonproduction).
override_data {
  target = data.terraform_remote_state.auth_relay
  values = {
    outputs = {
      console_credentials = {
        AUTH_CONSOLE_CLIENT_ID     = "console-id"
        AUTH_CONSOLE_CLIENT_SECRET = "console-secret"
        AUTH_MANAGER_CLIENT_ID     = "manager-id"
        AUTH_MANAGER_CLIENT_SECRET = "manager-secret"
      }
    }
  }
}
override_data {
  target = data.terraform_remote_state.bootstrap
  values = { outputs = { root_token = "root-token" } }
}

variables {
  state_access_key   = "test-state-key"
  state_secret_key   = "test-state-secret"
  github_token       = "test-github-token"
  cloudflare_zone_id = "test-zone"
  state_backend = {
    bucket                      = "test-state"
    region                      = "auto"
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
  }
  cloudflare_account_id = "test-account-id"
  admin_passwords       = { crvouga = "test-password" }
  secrets = {
    dev = merge({ PORTFOLIO_GITHUB_TOKEN = "dev-token", TURBO_TOKEN = "retired-token", TURBO_API = "https://retired.invalid", TURBO_TEAM = "retired-team", TURBO_CACHE = "remote:rw" }, {
      for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev")
    })
    prd = merge(
      { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) },
      { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
    )
  }
}

run "dedicated_storage_credentials" {
  command = plan
  assert {
    condition = alltrue([for id, store in local.config.dedicated_object_stores :
      vault_kv_secret_v2.dedicated_storage[id].name == store.credential_path &&
      jsondecode(vault_kv_secret_v2.dedicated_storage[id].data_json).S3_BUCKET == store.bucket &&
      jsondecode(vault_kv_secret_v2.dedicated_storage[id].data_json).S3_SECRET_ACCESS_KEY == data.terraform_remote_state.foundation.outputs.dedicated_object_store_keys[id].secret_access_key
    ])
    error_message = "Each dedicated bucket must have an isolated Vault document containing its own credentials."
  }
}

run "operator_credentials" {
  command = plan
  assert {
    condition = vault_kv_secret_v2.operator.name == "infra/operator" && alltrue([
      jsondecode(vault_kv_secret_v2.operator.data_json).TOFU_STATE_ACCESS_KEY == var.state_access_key,
      jsondecode(vault_kv_secret_v2.operator.data_json).TOFU_STATE_SECRET_KEY == var.state_secret_key,
      jsondecode(vault_kv_secret_v2.operator.data_json).TOFU_STATE_PASSPHRASE == var.state_passphrase,
      jsondecode(vault_kv_secret_v2.operator.data_json).GITHUB_TOKEN == var.github_token,
    ])
    error_message = "Existing CI credentials must be projected into the admin-only operator document."
  }
  assert {
    condition = alltrue([for config in ["dev", "prd"] : alltrue([
      for key in ["TOFU_STATE_ACCESS_KEY", "TOFU_STATE_SECRET_KEY", "TOFU_STATE_PASSPHRASE", "GITHUB_TOKEN"] :
      !contains(keys(jsondecode(vault_kv_secret_v2.personal[config].data_json)), key)
      ])]) && alltrue([
      for policy in ["personal-read", "ci-read", "dev-read"] :
      !strcontains(vault_policy.this[policy].policy, "secret/data/infra/") && !strcontains(vault_policy.this[policy].policy, "path \"*\"")
    ])
    error_message = "Runtime and CI read policies must not expose the operator document or state credentials."
  }
}

run "reject_empty_operator_credentials" {
  command = plan
  variables { state_access_key = "" }
  expect_failures = [vault_kv_secret_v2.operator]
}


run "auth_relay_credentials_are_projected" {
  command = plan
  assert {
    condition = alltrue([
      for config, url in { dev = "console-dev", prd = "console-prd" } :
      jsondecode(vault_kv_secret_v2.personal[config].data_json).AUTH_CONSOLE_CLIENT_ID == "console-id"
      && jsondecode(vault_kv_secret_v2.personal[config].data_json).AUTH_MANAGER_CLIENT_SECRET == "manager-secret"
      && strcontains(jsondecode(vault_kv_secret_v2.personal[config].data_json).AUTH_RELAY_DATABASE_URL, url)
    ])
    error_message = "Each Vault document must carry its own realm's console and manager credentials and its own console database URL."
  }
}

run "generated_application_credentials" {
  command = plan
  assert {
    condition     = toset(keys(random_password.application)) == toset([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)]) && alltrue([for password in values(random_password.application) : password.length == 48 && !password.special])
    error_message = "Inventory-generated application secrets must use independent 48 character values."
  }
  assert {
    condition     = alltrue(flatten([for config in ["dev", "prd"] : [for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : contains(keys(jsondecode(vault_kv_secret_v2.personal[config].data_json)), key.name) == contains(key.configs, config) if try(key.generated, false)]]))
    error_message = "Generated application secrets must appear only in their inventory configurations."
  }
}

run "zoomies_encryption_key_is_exactly_32_bytes_and_production_only" {
  command = plan
  assert {
    condition     = random_id.zoomies_encryption_key.byte_length == 32
    error_message = "Zoomies seals credentials with exactly 32 random bytes."
  }
  assert {
    condition     = contains(keys(jsondecode(vault_kv_secret_v2.personal["prd"].data_json)), "ZOOMIES_ENCRYPTION_KEY") && !contains(keys(jsondecode(vault_kv_secret_v2.personal["dev"].data_json)), "ZOOMIES_ENCRYPTION_KEY")
    error_message = "The Zoomies encryption key must be managed in production only."
  }
}

run "reject_missing_youtube_key" {
  command = plan
  variables {
    secrets = {
      dev = merge({ PORTFOLIO_GITHUB_TOKEN = "dev-token" }, {
        for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev")
      })
      prd = { for name, value in merge(
        { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) },
        { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
      ) : name => value if name != "YOUTUBE_API_KEY" }
    }
  }
  expect_failures = [vault_kv_secret_v2.personal["prd"]]
}

run "reject_missing_resend_key" {
  command = plan
  variables {
    secrets = {
      dev = merge({ PORTFOLIO_GITHUB_TOKEN = "dev-token" }, {
        for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev")
      })
      prd = { for name, value in merge(
        { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) },
        { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
      ) : name => value if name != "RESEND_API_KEY" }
    }
  }
  expect_failures = [vault_kv_secret_v2.personal["prd"]]
}

run "reject_blank_service_credential" {
  command = plan
  variables {
    secrets = {
      dev = merge({ PORTFOLIO_GITHUB_TOKEN = "dev-token" }, {
        for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev")
      })
      prd = { for name, value in merge(
        { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) },
        { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
      ) : name => name == "TMDB_API_READ_ACCESS_TOKEN" ? "  " : value }
    }
  }
  expect_failures = [vault_kv_secret_v2.personal["prd"]]
}

run "reject_missing_google_client_id" {
  command = plan
  variables {
    secrets = {
      dev = merge({ PORTFOLIO_GITHUB_TOKEN = "dev-token" }, {
        for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev") && key.name != "GOOGLE_OAUTH_CLIENT_ID"
      })
      prd = merge(
        { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) },
        { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
      )
    }
  }
  expect_failures = [vault_kv_secret_v2.personal["dev"]]
}

run "reject_blank_google_client_secret" {
  command = plan
  variables {
    secrets = {
      dev = merge({ PORTFOLIO_GITHUB_TOKEN = "dev-token" }, {
        for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev")
      })
      prd = merge(
        { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => key.name == "GOOGLE_OAUTH_CLIENT_SECRET" ? "  " : "test-${key.name}" if try(key.required, false) && !try(key.generated, false) },
        { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
      )
    }
  }
  expect_failures = [vault_kv_secret_v2.personal["prd"]]
}

run "retired_cache_credentials_are_filtered_from_stale_inputs" {
  command = plan
  assert {
    condition = alltrue([for config in ["dev", "prd"] :
      jsondecode(vault_kv_secret_v2.personal[config].data_json).TURBO_CACHE == "local:rw" &&
      jsondecode(vault_kv_secret_v2.personal[config].data_json).TURBO_TELEMETRY_DISABLED == "1" &&
      jsondecode(vault_kv_secret_v2.personal[config].data_json).TURBO_LOG_ORDER == "auto" &&
      length(setintersection(toset(keys(jsondecode(vault_kv_secret_v2.personal[config].data_json))), toset(["TURBO_TOKEN", "TURBO_API", "TURBO_TEAM"]))) == 0
    ])
    error_message = "Stale secrets exports cannot restore retired credentials or remote caching."
  }
}

run "proxy_tunnel_credential_is_retired" {
  command = plan
  assert {
    condition     = !contains(keys(vault_kv_secret_v2.local_tunnel), "cli-proxy")
    error_message = "The removed CLI proxy has no connector credential."
  }
}

run "dashboard_tunnel_credential_is_isolated" {
  command = plan
  assert {
    condition     = vault_kv_secret_v2.local_tunnel["beszel"].name == "beszel/tunnel"
    error_message = "The workstation dashboard has an isolated connector credential."
  }
}

run "worker_token_delivery" {
  command = plan
  override_resource {
    target = vault_token.managed["fleet-worker-ms-a2-2"]
    values = { id = "worker-accessor", client_token = "worker-token" }
  }
  assert {
    condition = (
      vault_token.managed["fleet-worker-ms-a2-2"].policies == toset(["fleet-worker-ms-a2-2"]) &&
      vault_token.managed["fleet-worker-ms-a2-2"].renewable &&
      vault_token.managed["fleet-worker-ms-a2-2"].period == "768h" &&
      vault_kv_secret_v2.token_delivery["fleet-worker-ms-a2-2"].name == "personal/workers/ms-a2-2" &&
      jsondecode(vault_kv_secret_v2.token_delivery["fleet-worker-ms-a2-2"].data_json) == { token = "worker-token", accessor = "worker-accessor" } &&
      alltrue([for sinks in values(local.token_sinks) : !contains(values(sinks), "worker-token")])
    )
    error_message = "Deliver the scoped periodic worker token and its revocation accessor only to its own KV document."
  }
}

run "inference_staging_vault_isolation" {
  command = plan
  assert {
    condition = (
      alltrue([for id in ["mac-mini-asahi", "mac-studio-asahi", "ms-a2-1", "ms-a2-2"] :
        vault_kv_secret_v2.inference_staging_origin[id].name == "inference/staging/origins/${id}" &&
        jsondecode(vault_kv_secret_v2.inference_staging_origin[id].data_json) == { ORIGIN_TOKEN = "fixture-origin-${id}" } &&
        vault_kv_secret_v2.inference_staging_tunnel[id].name == "inference/staging/tunnels/${id}" &&
        jsondecode(vault_kv_secret_v2.inference_staging_tunnel[id].data_json) == { TUNNEL_TOKEN = "fixture-tunnel-${id}" }
      ])
    )
    error_message = "Each origin bearer and each connector token must have separate Vault documents."
  }
}

run "application_contract" {
  command = plan
  override_resource {
    target = vault_jwt_auth_backend.github
    values = { accessor = "auth_jwt_fixture" }
  }
  assert {
    condition = (
      jsondecode(vault_kv_secret_v2.deployer.data_json).STATE_PASSPHRASE == "fixture-application-state-passphrase" &&
      vault_kv_secret_v2.platform["prd"].name == "platform/prd" &&
      alltrue([for key in keys(jsondecode(vault_kv_secret_v2.platform["prd"].data_json)) : contains(local.platform_keys, key)])
    )
    error_message = "Publish deployment credentials and only the shared platform values."
  }
  assert {
    condition = (
      vault_jwt_auth_backend_role.application["app-deploy"].bound_claims.job_workflow_ref == "crvouga-organization/personal/.github/workflows/app.yml@refs/heads/main,crvouga/personal/.github/workflows/app.yml@refs/heads/main" &&
      vault_jwt_auth_backend_role.application["stack"].bound_claims.job_workflow_ref == "crvouga-organization/personal/.github/workflows/stack.yml@refs/heads/main,crvouga/personal/.github/workflows/stack.yml@refs/heads/main" &&
      !contains(keys(vault_jwt_auth_backend_role.application["app-ci"].bound_claims), "job_workflow_ref") &&
      alltrue([for role in vault_jwt_auth_backend_role.application : role.claim_mappings == tomap({ repository = "repository" })])
    )
    error_message = "Deployment credentials go only to the platform's own reusable workflows."
  }
  assert {
    condition = (
      strcontains(vault_policy.application["app-deploy"].policy, "secret/data/apps/{{identity.entity.aliases.auth_jwt_fixture.metadata.repository}}/*") &&
      !strcontains(vault_policy.application["app-ci"].policy, "deployer") &&
      !strcontains(vault_policy.application["app-ci"].policy, "/prd")
    )
    error_message = "Each repository reaches only its own documents; CI reads development values only."
  }
}
