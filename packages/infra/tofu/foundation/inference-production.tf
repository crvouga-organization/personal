resource "cloudflare_workers_script" "inference_production" {
  account_id          = var.cloudflare_account_id
  script_name         = "inference"
  main_module         = cloudflare_workers_script.inference_staging.main_module
  content_type        = "application/javascript+module"
  content             = data.http.inference_staging.response_body
  compatibility_date  = cloudflare_workers_script.inference_staging.compatibility_date
  compatibility_flags = cloudflare_workers_script.inference_staging.compatibility_flags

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

# Attach the Worker before retargeting the existing proxied CNAME.
# The fallback stays on Cloudflare and requires the staging bearer.
resource "cloudflare_dns_record" "inference_production" {
  zone_id = cloudflare_zone.primary.id
  name    = local.inference_staging.production_hostname
  type    = "CNAME"
  content = cloudflare_workers_custom_domain.inference_staging.hostname
  ttl     = 1
  proxied = true

  depends_on = [cloudflare_workers_route.inference_production]
  lifecycle { prevent_destroy = true }
}
