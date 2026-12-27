import {
  to = planetscale_postgres_branch.main
  id = jsonencode({
    organization = var.identity.organization
    database     = var.identity.database
    id           = var.identity.branch_id
  })
}

import {
  to = planetscale_postgres_branch_role.app
  id = jsonencode({
    organization = var.identity.organization
    database     = var.identity.database
    branch       = "main"
    id           = var.identity.role_id
  })
}
