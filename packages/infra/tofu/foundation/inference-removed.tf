# The inference gateway moved to homelab. Cloudflare refuses to delete a tunnel
# while a worker's connector is still attached, so these four are forgotten
# instead of destroyed; the new gateway's tunnels carry other names, and the old
# ones can be deleted once the workers connect with their new tokens. Delete
# this file after the deploy that applies it.
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared.inference_staging
  lifecycle { destroy = false }
}
