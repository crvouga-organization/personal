mock_provider "planetscale" {
  mock_resource "planetscale_postgres_branch_role" {
    defaults = {
      access_host_url = "db.example.test"
      database_name   = "example"
      username        = "fixture"
      password        = "fixture"
    }
  }
}

variables {
  passphrase       = "offline-test-only-independent-restore-key"
  service_token_id = "operator"
  service_token    = "fixture"
  organization     = "example"
  database         = "example"
  role_name        = "temporary"
}

run "isolated_temporary_role" {
  command = plan
  assert {
    condition = (
      planetscale_postgres_branch_role.restore.name == var.role_name &&
      planetscale_postgres_branch_role.restore.database == var.database &&
      output.connection.PGSSLMODE == "require" && output.connection.PGUSER == "fixture" &&
      output.connection.PGHOST == "db.example.test"
    )
    error_message = "The temporary role must use the explicit restore destination and TLS."
  }
}

run "reject_missing_role" {
  command = plan
  variables { role_name = "" }
  expect_failures = [var.role_name]
}
