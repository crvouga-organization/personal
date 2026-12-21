locals {
  inference_staging = local.config.cloudflare.inference_staging
  inference_origin_bindings = [
    { type = "plain_text", name = "ORIGINS", text = jsonencode({ for id, origin in cloudflare_dns_record.inference_staging : id => "https://${origin.name}" }) },
    { type = "secret_text", name = "ORIGIN_TOKENS", text = jsonencode({ for id, token in random_password.inference_staging_origin : id => token.result }) },
    { type = "secret_text", name = "ACCESS_CLIENT_ID", text = cloudflare_zero_trust_access_service_token.inference_staging.client_id },
    { type = "secret_text", name = "ACCESS_CLIENT_SECRET", text = cloudflare_zero_trust_access_service_token.inference_staging.client_secret }
  ]
}

data "http" "inference_staging" {
  url = "https://raw.githubusercontent.com/crvouga-organization/homelab/${local.inference_staging.source.revision}/ansible/inference/edge/worker.mjs"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200 && sha256(self.response_body) == local.inference_staging.source.sha256
      error_message = "The pinned inference Worker source is missing or does not match its approved checksum."
    }
  }
}

resource "random_password" "inference_staging_client" {
  length  = 48
  special = false
}

resource "random_password" "inference_staging_origin" {
  for_each = local.inference_staging.origins
  length   = 48
  special  = false
}

resource "cloudflare_zero_trust_access_service_token" "inference_staging" {
  account_id = var.cloudflare_account_id
  name       = "inference-staging-gateway"
  duration   = "8760h"
}

resource "cloudflare_zero_trust_access_policy" "inference_staging" {
  account_id = var.cloudflare_account_id
  name       = "inference-staging-gateway"
  decision   = "non_identity"
  include    = [{ service_token = { token_id = cloudflare_zero_trust_access_service_token.inference_staging.id } }]
}

resource "cloudflare_zero_trust_access_application" "inference_staging" {
  for_each         = local.inference_staging.origins
  account_id       = var.cloudflare_account_id
  name             = "inference-staging-${each.key}"
  domain           = each.value
  type             = "self_hosted"
  session_duration = "1h"
  policies         = [{ id = cloudflare_zero_trust_access_policy.inference_staging.id, precedence = 1 }]
  lifecycle { prevent_destroy = true }
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "inference_staging" {
  for_each   = local.inference_staging.origins
  account_id = var.cloudflare_account_id
  name       = "inference-staging-${each.key}"
  config_src = "cloudflare"
  lifecycle { prevent_destroy = true }
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "inference_staging" {
  for_each   = local.inference_staging.origins
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.inference_staging[each.key].id
  config = {
    ingress = [
      {
        hostname = cloudflare_zero_trust_access_application.inference_staging[each.key].domain
        service  = "http://127.0.0.1:11436"
      },
      { service = "http_status:404" }
    ]
  }
}

resource "cloudflare_dns_record" "inference_staging" {
  for_each = cloudflare_zero_trust_tunnel_cloudflared_config.inference_staging
  zone_id  = cloudflare_zone.primary.id
  name     = local.inference_staging.origins[each.key]
  type     = "CNAME"
  content  = "${each.value.tunnel_id}.cfargotunnel.com"
  ttl      = 1
  proxied  = true
  lifecycle { prevent_destroy = true }
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "inference_staging" {
  for_each   = local.inference_staging.origins
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.inference_staging[each.key].id
}

resource "cloudflare_workers_script" "inference_staging" {
  account_id          = var.cloudflare_account_id
  script_name         = "inference-staging"
  main_module         = "worker.mjs"
  content_type        = "application/javascript+module"
  content             = data.http.inference_staging.response_body
  compatibility_date  = "2026-01-01"
  compatibility_flags = ["fetch_redirect_error"]

  bindings = sensitive(concat(local.inference_origin_bindings, [
    { type = "secret_text", name = "CLIENT_TOKEN", text = random_password.inference_staging_client.result }
  ]))

  lifecycle { prevent_destroy = true }
}

resource "cloudflare_workers_script_subdomain" "inference_staging" {
  account_id       = var.cloudflare_account_id
  script_name      = cloudflare_workers_script.inference_staging.script_name
  enabled          = false
  previews_enabled = false
}

resource "cloudflare_workers_custom_domain" "inference_staging" {
  account_id = var.cloudflare_account_id
  zone_id    = cloudflare_zone.primary.id
  hostname   = local.inference_staging.hostname
  service    = cloudflare_workers_script.inference_staging.script_name
  lifecycle { prevent_destroy = true }
}

output "inference_staging_credentials" {
  sensitive = true
  value = {
    client_token = random_password.inference_staging_client.result
    origin_tokens = {
      for id, token in random_password.inference_staging_origin : id => token.result
    }
    tunnel_tokens = {
      for id, credential in data.cloudflare_zero_trust_tunnel_cloudflared_token.inference_staging : id => credential.token
    }
  }
}
