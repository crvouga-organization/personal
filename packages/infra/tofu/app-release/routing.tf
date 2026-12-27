# The operator transfers both DNS records, then detaches the old domain.
# Restrict each saved plan to the targets in README.md and check review.jq.
removed {
  from = module.service.cloudflare_dns_record.traffic
  lifecycle { destroy = false }
}

removed {
  from = module.service.cloudflare_dns_record.verification
  lifecycle { destroy = false }
}
