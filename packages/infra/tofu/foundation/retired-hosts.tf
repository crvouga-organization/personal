# Hosts that nothing answers any more: tunnels without a connector, a missing
# origin and deleted Fly.io apps, whose dangling records another Fly.io customer
# could claim. Each moves to the unguarded address that domain-retirements.tf
# deletes, so active records keep prevent_destroy.
moved {
  from = cloudflare_dns_record.additional["dozzle.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["dozzle.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["lm-studio.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["lm-studio.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["netdata.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["netdata.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["openai.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["openai.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["orchestrator.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["orchestrator.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["vllm.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["vllm.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["svelte.headlesscombobox.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["svelte.headlesscombobox.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["filestash.chrisvouga.dev_A"]
  to   = cloudflare_dns_record.retired["filestash.chrisvouga.dev_A"]
}

moved {
  from = cloudflare_dns_record.additional["pgweb.chrisvouga.dev_A"]
  to   = cloudflare_dns_record.retired["pgweb.chrisvouga.dev_A"]
}

moved {
  from = cloudflare_dns_record.additional["_acme-challenge.filestash.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["_acme-challenge.filestash.chrisvouga.dev_CNAME"]
}

moved {
  from = cloudflare_dns_record.additional["_acme-challenge.pgweb.chrisvouga.dev_CNAME"]
  to   = cloudflare_dns_record.retired["_acme-challenge.pgweb.chrisvouga.dev_CNAME"]
}

# The inference API is served by a Worker route and per-worker tunnels.
moved {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.additional["llm"]
  to   = cloudflare_zero_trust_tunnel_cloudflared_config.retired_llm
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared_config.retired_llm
  lifecycle { destroy = true }
}

moved {
  from = cloudflare_zero_trust_tunnel_cloudflared.additional["llm"]
  to   = cloudflare_zero_trust_tunnel_cloudflared.retired_llm
}
removed {
  from = cloudflare_zero_trust_tunnel_cloudflared.retired_llm
  lifecycle { destroy = true }
}
