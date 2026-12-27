mock_provider "cloudflare" {}

variables {
  routing_key = "offline-test-only-independent-routing-key"
  manifest = { services = {
    web    = { hostname = "web.example.test", port = 8080, build = {}, env = { PORT = "8080" } }
    worker = { port = 9000, build = {}, env = { PORT = "9000" } }
  } }
  routes = {
    web = {
      zone_id         = format("%032x", 1)
      traffic_id      = format("%032x", 2)
      verification_id = format("%032x", 3)
      hostname        = "web.example.test"
      target          = "example-test.up.railway.app"
      verification    = "test-verification"
    }
  }
}

run "only_public_records" {
  module { source = "./tests/fixture" }
  command = plan
  assert {
    condition = (
      length(cloudflare_dns_record.traffic) == 1 &&
      cloudflare_dns_record.traffic["web"].name == "web.example.test" &&
      cloudflare_dns_record.traffic["web"].proxied == false &&
      cloudflare_dns_record.traffic["web"].content == var.routes.web.target &&
      cloudflare_dns_record.verification["web"].name == "_railway-verify.web.example.test" &&
      cloudflare_dns_record.verification["web"].content == var.routes.web.verification
    )
    error_message = "Expected DNS-only traffic and verification records for the public service."
  }
}

run "reject_stale_hostname" {
  module { source = "./tests/fixture" }
  command = plan
  variables {
    manifest = { services = { web = { hostname = "other.example.test", port = 8080, build = {}, env = { PORT = "8080" } } } }
  }
  expect_failures = [var.routes]
}

run "initialize_new_records" {
  command = plan
  variables {
    initialize = ["web.example.test"]
    routes = {
      web = {
        zone_id      = format("%032x", 1)
        hostname     = "web.example.test"
        target       = "example-test.up.railway.app"
        verification = "fixture"
      }
    }
  }
  assert {
    condition = (
      output.initialization.web.traffic_id == cloudflare_dns_record.traffic["web"].id &&
      output.initialization.web.verification_id == cloudflare_dns_record.verification["web"].id
    )
    error_message = "Return both new record IDs for the next operator plan."
  }
}

run "reject_reinitializing_existing_records" {
  command = plan
  variables { initialize = ["web.example.test"] }
  expect_failures = [var.routes]
}

run "reject_unconfirmed_host" {
  command = plan
  variables {
    initialize = ["another.example.test"]
    routes = {
      web = {
        zone_id      = format("%032x", 1)
        hostname     = "web.example.test"
        target       = "example-test.up.railway.app"
        verification = "fixture"
      }
    }
  }
  expect_failures = [var.initialize]
}

run "reject_missing_existing_ids" {
  command = plan
  module { source = "./tests/fixture" }
  variables {
    routes = {
      web = {
        zone_id      = format("%032x", 1)
        hostname     = "web.example.test"
        target       = "example-test.up.railway.app"
        verification = "fixture"
      }
    }
  }
  expect_failures = [var.routes]
}
