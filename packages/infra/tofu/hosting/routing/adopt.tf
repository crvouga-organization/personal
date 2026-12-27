import {
  for_each = length(var.initialize) == 0 ? var.routes : {}
  to       = cloudflare_dns_record.traffic[each.key]
  id       = "${each.value.zone_id}/${each.value.traffic_id}"
}

import {
  for_each = length(var.initialize) == 0 ? var.routes : {}
  to       = cloudflare_dns_record.verification[each.key]
  id       = "${each.value.zone_id}/${each.value.verification_id}"
}
