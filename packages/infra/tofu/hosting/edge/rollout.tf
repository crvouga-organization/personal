locals {
  source = "build/modules"
  assets = "build/assets"
  modules = concat(
    [for path in sort(tolist(fileset(local.source, "**/*.js"))) : {
      name         = path
      content_type = "application/javascript+module"
      content_file = "${local.source}/${path}"
    }],
    [for name in ["_headers", "_redirects"] : {
      name         = name
      content_type = "text/plain"
      content_file = "build/${name}"
    }]
  )
  bindings = concat(
    [{ name = local.edge.assets.binding, type = "assets" }],
    [for key, value in local.edge.objects : {
      name = key, type = "durable_object_namespace", class_name = value
    }],
    [for key, value in local.edge.storage : {
      name = key, type = "r2_bucket", bucket_name = value
    }],
    [for key, limit in local.edge.limits : {
      name   = key, type = "ratelimit", namespace_id = limit.namespace
      simple = { limit = limit.requests, period = limit.seconds }
    }],
    [for key, value in merge(local.edge.env, { (local.edge.revision_variable) = var.revision }) : {
      name = key, type = "plain_text", text = value
    }],
    [for key in local.edge.preserve : {
      name = key, type = "inherit", version_id = var.inventory.version
    }]
  )
}

# A revision creates one immutable candidate without moving traffic. On refresh,
# inherited bindings resolve to their concrete types. Readback verifies them
# against the serving version before a separate promotion plan can run.
resource "cloudflare_worker_version" "candidate" {
  for_each           = toset([var.revision])
  account_id         = var.account_id
  worker_id          = var.inventory.worker
  deploy             = false
  main_module        = "index.js"
  modules            = local.modules
  compatibility_date = local.edge.compatibility_date
  limits             = { cpu_ms = local.edge.cpu_ms }
  bindings           = local.bindings
  annotations        = { workers_tag = var.revision }
  assets = {
    directory = local.assets
    config = {
      html_handling      = "auto-trailing-slash"
      not_found_handling = "404-page"
      run_worker_first   = local.edge.assets.routes
    }
  }
  lifecycle {
    ignore_changes = [bindings]
  }
}

import {
  to = cloudflare_workers_deployment.live
  id = "${var.account_id}/${local.worker}/${var.inventory.deployment}"
}

# Deployments are immutable history. The provider removes only the reference
# from state when it publishes a new deployment. The Worker never changes ID.
resource "cloudflare_workers_deployment" "live" {
  account_id  = var.account_id
  script_name = local.worker
  strategy    = "percentage"
  versions    = [{ percentage = 100, version_id = coalesce(var.target_version, var.inventory.version) }]
  lifecycle {
    create_before_destroy = true
    precondition {
      condition     = var.target_version == null || var.target_version == cloudflare_worker_version.candidate[var.revision].id
      error_message = "Only the verified candidate for this revision can receive traffic."
    }
  }
}
