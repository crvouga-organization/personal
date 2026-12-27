mock_provider "cloudflare" {}

variables {
  apex_passphrase = "offline-test-only-independent-apex-key"
  manifest        = { services = { web = { hostname = "www.example.test", port = 80, build = {}, env = { PORT = "80" } } } }
  redirect = {
    apex       = "example.test"
    service    = "web"
    zone_id    = format("%032x", 1)
    record_id  = format("%032x", 2)
    ruleset_id = format("%032x", 3)
  }
}

run "redirect_only_to_www" {
  command = plan
  module { source = "./tests/fixture" }
  assert {
    condition = (
      cloudflare_dns_record.apex.proxied && cloudflare_dns_record.apex.name == "example.test" &&
      length(cloudflare_ruleset.apex.rules) == 1 &&
      cloudflare_ruleset.apex.rules[0].action_parameters.from_value.status_code == 301 &&
      cloudflare_ruleset.apex.rules[0].action_parameters.from_value.preserve_query_string &&
      cloudflare_ruleset.apex.rules[0].action_parameters.from_value.target_url.expression == "concat(\"https://www.example.test\", http.request.uri.path)"
    )
    error_message = "Preserve the path and query in the single permanent redirect."
  }
}

run "reject_different_host" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    manifest = { services = { web = { hostname = "other.example.test", port = 80, build = {}, env = { PORT = "80" } } } }
  }
  expect_failures = [cloudflare_ruleset.apex]
}
