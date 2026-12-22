resource "cloudflare_workers_script" "inference_production" {
  account_id          = var.cloudflare_account_id
  script_name         = "inference"
  main_module         = "worker.mjs"
  content_type        = "application/javascript+module"
  content             = data.http.inference_staging.response_body
  compatibility_date  = "2026-01-01"
  compatibility_flags = ["fetch_redirect_error"]

  bindings = sensitive(concat(local.inference_origin_bindings, [
    { type = "plain_text", name = "ALLOW_ANONYMOUS", text = "true" }
  ]))
}

resource "cloudflare_workers_script_subdomain" "inference_production" {
  account_id       = var.cloudflare_account_id
  script_name      = cloudflare_workers_script.inference_production.script_name
  enabled          = false
  previews_enabled = false
}

resource "cloudflare_workers_route" "inference_production" {
  zone_id = cloudflare_zone.primary.id
  pattern = "${local.inference_staging.production_hostname}/*"
  script  = cloudflare_workers_script.inference_production.script_name
}

moved {
  from = cloudflare_dns_record.additional["llm.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.inference_production
}

# The route answers every request, so the record only has to be proxied. The apex
# holds the placeholder address and reaches nothing should the route ever be
# missing. It stays a CNAME: the provider replaces a record to change its type.
resource "cloudflare_dns_record" "inference_production" {
  zone_id = cloudflare_zone.primary.id
  name    = local.inference_staging.production_hostname
  type    = "CNAME"
  content = cloudflare_dns_record.redirect.name
  ttl     = 1
  proxied = true

  depends_on = [cloudflare_workers_route.inference_production]
  lifecycle { prevent_destroy = true }
}
