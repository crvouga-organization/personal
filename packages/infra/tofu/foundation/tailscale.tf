# Forget the adopted tailnet policy without resetting it. The provider stays
# until that removal is applied; delete this file with homelab-removed.tf.
provider "tailscale" {
  api_key = jsondecode(var.vault_inputs).secrets.prd.TAILSCALE_API_TOKEN
}
