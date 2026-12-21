locals {
  inference_staging = local.config.cloudflare.inference_staging
}

# Admin access covers these isolated staging documents. Shared app and CI
# reader policies do not grant access to the inference namespace.
resource "vault_kv_secret_v2" "inference_staging_client" {
  mount = vault_mount.secret.path
  name  = local.inference_staging.client_path
  data_json = jsonencode({
    CLIENT_TOKEN = data.terraform_remote_state.foundation.outputs.inference_staging_credentials.client_token
  })
  lifecycle { prevent_destroy = true }
}

resource "vault_kv_secret_v2" "inference_staging_origin" {
  for_each = local.inference_staging.origins
  mount    = vault_mount.secret.path
  name     = "inference/staging/origins/${each.key}"
  data_json = jsonencode({
    ORIGIN_TOKEN = data.terraform_remote_state.foundation.outputs.inference_staging_credentials.origin_tokens[each.key]
  })
  lifecycle { prevent_destroy = true }
}

resource "vault_kv_secret_v2" "inference_staging_tunnel" {
  for_each = local.inference_staging.origins
  mount    = vault_mount.secret.path
  name     = "inference/staging/tunnels/${each.key}"
  data_json = jsonencode({
    TUNNEL_TOKEN = data.terraform_remote_state.foundation.outputs.inference_staging_credentials.tunnel_tokens[each.key]
  })
  lifecycle { prevent_destroy = true }
}
