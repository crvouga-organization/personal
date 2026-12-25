data "vault_kv_secret_v2" "deployer" {
  mount = local.mount
  name  = "platform/deployer"
}

locals {
  replication_roles = { for name, service in local.services : name => service.database.replication_role if try(service.database.replication_role, null) != null }
}

# A logical-replication role on the shared database. Its password exists only
# at creation, so the connection URL lives in the repository's own document.
resource "planetscale_postgres_branch_role" "replication" {
  for_each         = local.replication_roles
  organization     = local.facts["POSTGRES_ORGANIZATION"]
  database         = local.facts["POSTGRES_DATABASE"]
  branch           = local.facts["POSTGRES_BRANCH"]
  name             = each.value
  inherited_roles  = ["postgres"]
  with_replication = true
  lifecycle { prevent_destroy = true }
}
