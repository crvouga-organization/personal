
run "services_contract" {
  command = plan
  assert {
    condition     = length(output.config.services) == 1 && output.config.services[0].id == "vault"
    error_message = "The platform hosts only Vault; every other service sleeps or is decommissioned."
  }
  assert {
    condition     = toset(keys(output.config.auth_relay.instances)) == toset(["production"]) && output.config.auth_relay.instances.production.service.railway.replicas == 1
    error_message = "The auth relay is a single production instance with one replica; development shares it."
  }
  assert {
    condition     = alltrue([for service in output.config.services : try(service.railway.sleep, true)]) && output.config.auth_relay.instances.production.service.railway.sleep == true
    error_message = "Every Railway service must sleep when idle."
  }
  assert {
    condition     = length(distinct([for service in output.config.services : service.id])) == length(output.config.services)
    error_message = "Service addresses must be unique."
  }
  assert {
    condition     = alltrue([for service in output.config.services : endswith(service.hostname, output.config.zone)])
    error_message = "Every hosted service must have a hostname in the managed zone."
  }
  assert {
    condition     = toset([for store in output.config.object_stores : store.bucket]) == toset(["crvouga-development", "crvouga-production"])
    error_message = "Keep the existing shared buckets and their contents."
  }
  assert {
    condition     = output.config.vault.init.key_threshold == 2 && output.config.vault.init.key_shares == 3
    error_message = "Preserve the existing Shamir seal parameters."
  }
  assert {
    condition     = output.config.github.pr_ready.actions.default_workflow_permissions == "read" && !output.config.github.pr_ready.actions.can_approve_pull_request_reviews
    error_message = "GitHub Actions must default to a read-only token that cannot approve pull requests."
  }
  assert {
    condition     = output.config.github.pr_ready.security.vulnerability_alerts && output.config.github.pr_ready.security.dependabot_security_updates
    error_message = "GitHub dependency alerts and automated security updates must remain enabled."
  }
  assert {
    condition     = length(distinct([for label in output.config.github.pr_ready.labels : label.name])) == length(output.config.github.pr_ready.labels)
    error_message = "GitHub issue label names must be unique."
  }
  assert {
    condition     = alltrue([for ruleset in values(output.config.cloudflare.custom_rulesets) : ruleset.kind == "zone" && length(ruleset.rules) > 0])
    error_message = "Every custom Cloudflare ruleset must remain zone-scoped and contain a declared rule."
  }
  assert {
    condition     = output.config.cloudflare.zone_settings.ssl == "strict" && output.config.cloudflare.dns_settings.zone_mode == "standard"
    error_message = "Cloudflare TLS and DNS policy must remain explicit desired state."
  }
  assert {
    condition     = one(output.config.postgres.projects).cluster_size == "PS_5_AWS_ARM" && one(output.config.postgres.projects).replicas == 0 && one(output.config.postgres.projects).region == "us-east"
    error_message = "PostgreSQL must stay the cheapest single-node single-region size."
  }
}

run "squarespace_domain_contract" {
  command = plan
  assert {
    condition     = toset(keys(output.config.domains)) == toset(["chrisvouga.dev"]) && output.config.domains["chrisvouga.dev"].domain_manager == "squarespace" && output.config.domains["chrisvouga.dev"].registrar_iana_id == "895"
    error_message = "Track only the platform's own Squarespace registration."
  }
  assert {
    condition     = toset([for domain, spec in output.config.domains : domain if spec.manage_zone || domain == output.config.zone]) == toset(["chrisvouga.dev"])
    error_message = "Manage only the platform's own Cloudflare DNS zone."
  }
  assert {
    condition     = alltrue([for spec in values(output.config.domains) : !contains(keys(spec), "transfer_enabled") && !contains(keys(spec), "manage_registration") && length(spec.nameservers) >= 2])
    error_message = "Declare delegation for each domain and keep registration outside OpenTofu."
  }
  assert {
    condition = (
      output.config.domains[output.config.zone].availability == "critical" &&
      output.config.domains[output.config.zone].web_usage == "external" &&
      length(output.config.domains[output.config.zone].https) == 0 &&
      alltrue([for record in values(output.config.cloudflare.dns.records) :
        !contains([output.config.zone, "www.${output.config.zone}"], trimsuffix(lower(record.name), "."))
      ])
    )
    error_message = "Keep registration and delegation critical. The external website owns its DNS and HTTPS checks."
  }
  assert {
    condition     = output.config.domains[output.config.zone].dnssec_status == output.config.cloudflare.dnssec_status
    error_message = "Keep primary DNSSEC policy."
  }
}

run "router_retired" {
  command = plan
  assert {
    condition     = alltrue([for service in output.config.services : service.id != "9router"]) && length(output.config.tunnels) == 0
    error_message = "The retired router must not be published or exposed by a local tunnel."
  }
}

run "email_service_contract" {
  command = plan
  assert {
    condition     = output.config.cloudflare.dns.records["send.resend.chrisvouga.dev_TXT"].content == "v=spf1 include:amazonses.com ~all" && startswith(output.config.cloudflare.dns.records["resend._domainkey.resend.chrisvouga.dev_TXT"].content, "p=")
    error_message = "The shared email domain requires both SPF and DKIM TXT records."
  }
}

run "private_caches_retired" {
  command = plan
  assert {
    condition     = !contains([for service in output.config.services : service.id], "turborepo") && !contains([for key in output.config.vault.kv_keys : key.name], "TURBO_TOKEN")
    error_message = "The private caches must not be hosted or distribute Turbo credentials."
  }
}

# Applications host themselves (packages/infra/app); the platform hosts only
# its own services and adopts nothing of another repository.
run "platform_hosts_only_itself" {
  command = plan
  assert {
    condition = alltrue([for service in output.config.services :
      try(service.kind, "railway") != "railway" || (
        service.github_repo == output.config.github.infra_repo &&
        startswith(service.source_code_url, "https://github.com/${output.config.github.infra_repo}/")
      )
    ]) && !contains(keys(output.config), "aliases") && !contains(keys(output.config.github), "repositories")
    error_message = "Only this repository's services belong in the inventory."
  }
  assert {
    condition = (
      length(output.config.cloudflare.additional_tunnels) == 0 &&
      length(try(output.config.dedicated_object_stores, {})) == 0 &&
      alltrue([for token in output.config.vault.tokens : token.name == "personal-runtime"]) &&
      !contains(keys(output.config.cloudflare), "redirects") &&
      !contains(keys(output.config.cloudflare.dns.records), "gl-mt3000.chrisvouga.dev_A")
    )
    error_message = "The inventory must not manage another project's domain, tunnel, bucket or machine token."
  }
}
