mock_provider "vault" {
  mock_data "vault_kv_secret_v2" {
    defaults = { data = { EXISTING_FIELD = "current", DB_CONNECTION_URI = "current" } }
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
      !strcontains(vault_policy.platform[policy].policy, "auth-relay-agents") &&
      !strcontains(vault_policy.platform[policy].policy, "path \"secret/data/*\"")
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
      buckets                     = { development = "dev-bucket", production = "prd-bucket" }
      dedicated_object_store_keys = {}
      r2_access_key_id            = "r2-key"
      r2_secret_access_key        = "r2-secret"
      router_token                = "router-token"
      local_tunnel_tokens         = {}
      database_url                = "postgres://owner:secret@db.example.net/app?sslmode=require"
      application_deployer = {
        RAILWAY_TOKEN                = "fixture-railway_token"
        CLOUDFLARE_API_TOKEN         = "fixture-cloudflare_api_token"
        PLANETSCALE_SERVICE_TOKEN_ID = "fixture-planetscale_service_token_id"
        PLANETSCALE_SERVICE_TOKEN    = "fixture-planetscale_service_token"
        RAILWAY_PROJECT_ID           = "fixture-railway_project_id"
        RAILWAY_ENVIRONMENT_ID       = "fixture-railway_environment_id"
        RAILWAY_REGION               = "fixture-railway_region"
        PRIMARY_ZONE                 = "fixture-primary_zone"
        ZONES                        = "fixture-zones"
        IMAGE_REPOSITORY_PREFIX      = "fixture-image_repository_prefix"
        POSTGRES_ORGANIZATION        = "fixture-postgres_organization"
        POSTGRES_DATABASE            = "fixture-postgres_database"
        POSTGRES_BRANCH              = "fixture-postgres_branch"
        STATE_BUCKET                 = "fixture-state_bucket"
        STATE_ENDPOINT               = "fixture-state_endpoint"
        STATE_ACCESS_KEY_ID          = "fixture-state_access_key_id"
        STATE_SECRET_ACCESS_KEY      = "fixture-state_secret_access_key"
        REGISTRY_USERNAME            = "retired-name"
        REGISTRY_PASSWORD            = "retired-publishing-credential"
        CLOUDFLARE_ACCOUNT_ID        = "retired-account-id"
        EXTRA                        = "unexpected-field"
        STATE_PASSPHRASE             = "fixture-application-state-passphrase"
      }
      auth_console_database = {
        production = "postgres://console-prd:secret@db.example.net/app?sslmode=verify-full"
      }
    }
  }
}
# One override covers the single production realm state (auth-production).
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
    dev = merge({ EXISTING_FIELD = "preserve", S3_BUCKET = "dev-bucket", TURBO_TOKEN = "retired-token", TURBO_API = "https://retired.invalid", TURBO_TEAM = "retired-team", TURBO_CACHE = "remote:rw" }, {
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
    condition     = length(try(local.config.dedicated_object_stores, {})) == 0
    error_message = "The platform must not publish object-store credentials for other services."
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
      !strcontains(vault_policy.platform[policy].policy, "secret/data/infra/") && !strcontains(vault_policy.platform[policy].policy, "path \"*\"")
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
    condition = (
      jsondecode(vault_kv_secret_v2.personal["prd"].data_json).AUTH_CONSOLE_CLIENT_ID == "console-id"
      && jsondecode(vault_kv_secret_v2.personal["prd"].data_json).AUTH_MANAGER_CLIENT_SECRET == "manager-secret"
      && strcontains(jsondecode(vault_kv_secret_v2.personal["prd"].data_json).AUTH_RELAY_DATABASE_URL, "console-prd")
      && !contains(keys(jsondecode(vault_kv_secret_v2.personal["dev"].data_json)), "AUTH_RELAY_DATABASE_URL")
    )
    error_message = "Only the production Vault document carries the single relay's console and manager credentials and its console database URL."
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

run "reject_blank_service_credential" {
  command = plan
  variables {
    secrets = {
      dev = merge({ S3_BUCKET = "dev-bucket" }, {
        for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev")
      })
      prd = { for name, value in merge(
        { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) },
        { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
      ) : name => name == "DOCKER_USERNAME" ? "  " : value }
    }
  }
  expect_failures = [vault_kv_secret_v2.personal["prd"]]
}

run "reject_missing_google_client_id" {
  command = plan
  variables {
    secrets = {
      dev = merge({ S3_BUCKET = "dev-bucket" }, {
        for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && contains(key.configs, "dev")
      })
      prd = merge(
        { for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name => "test-${key.name}" if try(key.required, false) && !try(key.generated, false) && key.name != "GOOGLE_OAUTH_CLIENT_ID" },
        { for name in toset(flatten([for service in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.services : [for secret in try(service.secrets, []) : secret.name if !contains([for key in jsondecode(file("../modules/inventory/inventory.tf.json")).locals.inventory.vault.kv_keys : key.name if try(key.generated, false)], secret.name)]])) : name => "test-${name}" }
      )
    }
  }
  expect_failures = [vault_kv_secret_v2.personal["prd"]]
}

run "reject_blank_google_client_secret" {
  command = plan
  variables {
    secrets = {
      dev = merge({ S3_BUCKET = "dev-bucket" }, {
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

run "existing_inputs_remain_config_scoped" {
  command = plan
  assert {
    condition = (
      jsondecode(vault_kv_secret_v2.personal["dev"].data_json).EXISTING_FIELD == "preserve" &&
      !contains(keys(jsondecode(vault_kv_secret_v2.personal["prd"].data_json)), "EXISTING_FIELD") &&
      alltrue([for config, lookup in data.vault_kv_secret_v2.existing :
        lookup.mount == "secret" && lookup.name == vault_kv_secret_v2.personal[config].name
      ])
    )
    error_message = "Keep existing operator fields in the same document and inspect only top-level names."
  }
}

run "reject_stale_input_absent_from_this_config" {
  command = plan
  override_data {
    target = data.vault_kv_secret_v2.existing["dev"]
    values = { data = { OTHER_FIELD = "unrelated" } }
  }
  expect_failures = [vault_kv_secret_v2.personal["dev"]]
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
    condition     = length(try(local.config.cloudflare.additional_tunnels, {})) == 0
    error_message = "The removed CLI proxy has no connector credential."
  }
}

run "no_foreign_tunnel_or_worker_credentials" {
  command = plan
  assert {
    condition     = length(try(local.config.cloudflare.additional_tunnels, {})) == 0 && toset(keys(vault_token.platform)) == toset(["personal-runtime"])
    error_message = "The platform must not issue tunnel or machine tokens for other services."
  }
}

run "only_manual_retirement_can_access_legacy_state" {
  command = plan
  assert {
    condition = jsondecode(vault_kv_secret_v2.deployer.data_json) == {
      for key, value in data.terraform_remote_state.foundation.outputs.application_deployer : key => value
      if !contains(["CLOUDFLARE_ACCOUNT_ID", "REGISTRY_USERNAME", "REGISTRY_PASSWORD", "EXTRA"], key)
    }
    error_message = "Unexpected foundation fields and registry credentials must never reach the retirement document."
  }
  override_resource {
    target = vault_jwt_auth_backend.github
    values = { accessor = "auth_jwt_fixture" }
  }
  assert {
    condition = (
      toset(keys(vault_kv_secret_v2.platform)) == toset(["dev", "prd"]) &&
      toset(local.platform_keys) == toset([
        "DATABASE_URL", "S3_ENDPOINT", "S3_REGION", "S3_BUCKET", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY",
        "OTEL_EXPORTER_OTLP_ENDPOINT", "OTEL_EXPORTER_OTLP_HEADERS", "OTEL_RESOURCE_ATTRIBUTES",
      ]) &&
      alltrue([for scope, document in vault_kv_secret_v2.platform :
        document.name == "platform/${scope}" &&
        alltrue([for key in keys(jsondecode(document.data_json)) : contains(local.platform_keys, key)])
      ])
    )
    error_message = "Keep the historical documents limited to their existing scopes and keys."
  }
  assert {
    condition     = jsondecode(vault_kv_secret_v2.deployer.data_json).STATE_PASSPHRASE == "fixture-application-state-passphrase"
    error_message = "Preserve the existing deployment and historical KV documents for recovery."
  }
  assert {
    condition = (
      toset(keys(vault_jwt_auth_backend_role.application)) == toset(["app-deploy"]) &&
      toset(keys(vault_generic_endpoint.application_policy)) == toset(["app-deploy"]) &&
      vault_jwt_auth_backend_role.application["app-deploy"].bound_claims == tomap({
        repository       = "crvouga-organization/*,crvouga/*"
        job_workflow_ref = "crvouga-organization/personal/.github/workflows/app.yml@refs/heads/main,crvouga/personal/.github/workflows/app.yml@refs/heads/main"
        event_name       = "workflow_dispatch"
        ref_type         = "branch"
        ref              = "refs/heads/main,refs/heads/master"
      }) &&
      vault_jwt_auth_backend_role.application["app-deploy"].claim_mappings == tomap({ repository = "repository" }) &&
      vault_jwt_auth_backend_role.application["app-deploy"].token_no_default_policy &&
      toset(vault_jwt_auth_backend_role.application["app-deploy"].token_policies) == toset(["app-deploy"])
    )
    error_message = "Only manual default-branch retirement through the pinned workflow may access the retirement policy."
  }
  assert {
    condition = trimspace(local.application_policies["app-deploy"]) == trimspace(<<-HCL
      path "secret/data/platform/deployer" { capabilities = ["read"] }
      path "secret/data/registry/apps/{{identity.entity.aliases.auth_jwt_fixture.metadata.repository}}" { capabilities = ["create", "update", "read"] }
      path "secret/metadata/registry/apps/{{identity.entity.aliases.auth_jwt_fixture.metadata.repository}}" { capabilities = ["read", "update"] }
      path "auth/token/lookup-self" { capabilities = ["read"] }
    HCL
    )
    error_message = "Retirement needs only the deployer document, the caller's registry and token lookup."
  }
  assert {
    condition = alltrue([for name, policy in vault_generic_endpoint.application_policy :
      jsondecode(policy.data_json).allow_slashes_in_identity_templates == true &&
      jsondecode(policy.data_json).policy == local.application_policies[name] &&
      policy.path == "sys/policies/acl/${name}"
    ])
    error_message = "Application policies template the <owner>/<repo> claim, which OpenBao accepts only when the policy allows slashes."
  }
}

run "platform_roles_bind_only_the_infrastructure_repository" {
  command = plan
  assert {
    condition = alltrue([for role in vault_jwt_auth_backend_role.github :
      role.bound_claims.repository == "crvouga-organization/personal,crvouga/personal"
    ]) && contains(keys(vault_jwt_auth_backend_role.github), "github-actions")
    error_message = "Platform Vault roles must accept only the infrastructure repository, never every repository of the owner."
  }
}
