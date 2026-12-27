mock_provider "github" {}

variables {
  repository       = "group/sample.site"
  operator_key     = "fixture-only-delivery-encryption-key"
  manifest_path    = "tests/single.json"
  database_enabled = false
  credential       = jsondecode(file("tests/credential.json"))
}

run "single_service" {
  command = plan
  assert {
    condition = (
      github_actions_secret.release.repository == "sample.site" &&
      github_actions_secret.release.secret_name == "RAILWAY_RELEASE" &&
      issensitive(github_actions_secret.release.value) &&
      github_actions_secret.release.value == jsonencode(var.credential)
    )
    error_message = "Keep the existing flat credential unchanged."
  }
}

run "multiple_services" {
  command = plan
  variables {
    manifest_path = "tests/multiple.json"
    credential = {
      token          = "fixture"
      token_id       = uuidv5("dns", "token.example.test")
      project_id     = uuidv5("dns", "project.example.test")
      environment_id = uuidv5("dns", "environment.example.test")
      services = { for name in ["docs", "web"] : name => {
        service_id = uuidv5("dns", "${name}.example.test")
        domain_id  = uuidv5("dns", "domain.${name}.example.test")
      } }
    }
  }
  assert {
    condition     = github_actions_secret.release.value == jsonencode(var.credential)
    error_message = "Deliver exactly the verified map keyed by manifest service."
  }
}

run "raw_digest" {
  command = plan
  variables {
    database_enabled = true
    credential = merge(jsondecode(file("tests/credential.json")), {
      manifest_sha256 = filesha256("tests/single.json")
    })
  }
  assert {
    condition     = github_actions_secret.release.value == jsonencode(var.credential)
    error_message = "Keep the approved raw file digest in the release JSON."
  }
}

run "reject_reencoded_digest" {
  command = plan
  variables {
    credential = merge(jsondecode(file("tests/credential.json")), {
      manifest_sha256 = sha256(jsonencode(jsondecode(file("tests/single.json"))))
    })
  }
  expect_failures = [github_actions_secret.release]
}

run "database_requires_digest" {
  command = plan
  variables { database_enabled = true }
  expect_failures = [github_actions_secret.release]
}

run "additional_environment_requires_digest" {
  command = plan
  variables { manifest_path = "tests/extra.json" }
  expect_failures = [github_actions_secret.release]
}

run "wrong_service_names" {
  command = plan
  variables {
    manifest_path = "tests/multiple.json"
    credential = {
      token          = "fixture"
      token_id       = uuidv5("dns", "token.example.test")
      project_id     = uuidv5("dns", "project.example.test")
      environment_id = uuidv5("dns", "environment.example.test")
      services = { for name in ["api", "web"] : name => {
        service_id = uuidv5("dns", "${name}.example.test")
        domain_id  = uuidv5("dns", "domain.${name}.example.test")
      } }
    }
  }
  expect_failures = [github_actions_secret.release]
}

run "mixed_binding" {
  command = plan
  variables { credential = merge(jsondecode(file("tests/credential.json")), { services = {} }) }
  expect_failures = [github_actions_secret.release]
}

run "empty_token" {
  command = plan
  variables { credential = merge(jsondecode(file("tests/credential.json")), { token = " " }) }
  expect_failures = [github_actions_secret.release]
}

run "malformed_id" {
  command = plan
  variables { credential = merge(jsondecode(file("tests/credential.json")), { domain_id = "invalid" }) }
  expect_failures = [github_actions_secret.release]
}
