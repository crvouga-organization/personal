# Transitional: applications own their schemas and replication roles. Forget
# them without touching the database; a repository that uses a replication
# role adopts it into its own state from the handoff identifiers published
# earlier. Delete this file once that apply has run.
removed {
  from = postgresql_schema.application
  lifecycle { destroy = false }
}

removed {
  from = planetscale_postgres_branch_role.replication
  lifecycle { destroy = false }
}
