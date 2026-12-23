# Transitional: identifies replication roles so the repository that uses one
# can adopt it into its own state (see ../app/handoff.tf). Delete with the
# roles' inventory entries once every role has been adopted.
output "replication_role_handoff" {
  value = merge([for role in try(local.postgres.replication_roles, []) : {
    for service in role.used_by : service => {
      organization = planetscale_postgres_branch_role.replication[role.name].organization
      database     = planetscale_postgres_branch_role.replication[role.name].database
      branch       = planetscale_postgres_branch_role.replication[role.name].branch
      id           = planetscale_postgres_branch_role.replication[role.name].id
    }
  }]...)
}
