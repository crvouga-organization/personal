import {
  to = cloudflare_dns_record.traffic
  id = "${var.route.zone}/${var.route.traffic}"
}

import {
  to = cloudflare_dns_record.verification
  id = "${var.route.zone}/${var.route.verification}"
}
