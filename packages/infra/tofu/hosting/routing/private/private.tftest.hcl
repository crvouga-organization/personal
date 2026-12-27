mock_provider "cloudflare" {}
mock_provider "railway" {
  mock_resource "railway_custom_domain" {
    defaults = {
      verification_host_label   = "_railway-verify.web"
      verification_record_value = "fixture"
      dns_record_value          = "example-test.up.railway.app"
    }
  }
}

variables {
  passphrase    = "offline-test-only-independent-routing-key"
  railway_token = "fixture"
  manifest      = { services = { web = { build = {}, port = 8181, health_path = "/health", env = { PORT = "8181" } } } }
  route = {
    name         = "web"
    hostname     = "web.example.test"
    port         = 8181
    health_path  = "/health"
    service      = uuidv5("dns", "service.example.test")
    environment  = uuidv5("dns", "environment.example.test")
    zone         = format("%032x", 1)
    traffic      = format("%032x", 2)
    verification = format("%032x", 3)
  }
}

run "keep_separate_binding" {
  command = plan
  module { source = "./tests/fixture" }
  assert {
    condition = (
      railway_custom_domain.proxy.domain == var.route.hostname &&
      railway_custom_domain.proxy.target_port == var.route.port &&
      railway_custom_domain.proxy.service_id == var.route.service &&
      cloudflare_dns_record.traffic.content == railway_custom_domain.proxy.dns_record_value &&
      cloudflare_dns_record.verification.content == railway_custom_domain.proxy.verification_record_value
    )
    error_message = "Keep the unindexed records and the verified service binding in the same operator state."
  }
}

run "reject_second_domain_owner" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = { services = { web = {
      build = {}, port = 8181, health_path = "/health", env = { PORT = "8181" }, hostname = "web.example.test"
    } } }
  }
  expect_failures = [railway_custom_domain.proxy]
}
