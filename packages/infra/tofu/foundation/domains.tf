# The platform's own zone. Registrations stay at Squarespace; no other zone is
# managed here.
locals {
  domain_zone_ids = { (local.config.zone) = cloudflare_zone.primary.id }
}
