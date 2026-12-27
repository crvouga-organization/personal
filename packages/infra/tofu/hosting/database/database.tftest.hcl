mock_provider "github" {}
mock_provider "planetscale" {
  mock_resource "planetscale_postgres_branch" {
    defaults = { id = "branch" }
  }
  mock_resource "planetscale_postgres_branch_role" {
    defaults = {
      id              = "role"
      access_host_url = "example-test.psdb.cloud"
      database_name   = "example"
      username        = "role"
    }
  }
}

variables {
  database_key      = "offline-test-only-independent-database-key"
  role_password     = "fixture/only"
  identity          = { organization = "example", database = "example", branch_id = "branch", role_id = "role" }
  repository        = "example/site"
  connection_secret = "FIXTURE"
}

run "preserve_role_connection" {
  command = plan
  module { source = "./tests/fixture" }
  assert {
    condition = (
      planetscale_postgres_branch.main.database == var.identity.database &&
      planetscale_postgres_branch_role.app.branch == planetscale_postgres_branch.main.name &&
      github_actions_secret.connection.repository == "site" &&
      github_actions_secret.connection.secret_name == var.connection_secret &&
      github_actions_secret.connection.value == "postgres://role:fixture%2Fonly@example-test.psdb.cloud/example?sslmode=require"
    )
    error_message = "Use the existing role password, TLS connection and supplied repository secret destination."
  }
}

run "reject_changed_branch" {
  command = plan
  module { source = "./tests/fixture" }
  variables { identity = { organization = "example", database = "example", branch_id = "other", role_id = "role" } }
  expect_failures = [planetscale_postgres_branch.main]
}
