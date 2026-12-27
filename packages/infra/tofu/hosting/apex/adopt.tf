import {
  to = cloudflare_dns_record.apex
  id = "${local.zone_id}/${var.redirect.record_id}"
}

import {
  to = cloudflare_ruleset.apex
  id = "zones/${local.zone_id}/${var.redirect.ruleset_id}"
}
