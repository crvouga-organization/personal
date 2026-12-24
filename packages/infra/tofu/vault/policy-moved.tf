# Keep the platform Vault policies on their current addresses after the
# machine policies left this root.
moved {
  from = vault_policy.this["admin"]
  to   = vault_policy.platform["admin"]
}
moved {
  from = vault_policy.this["ci-read"]
  to   = vault_policy.platform["ci-read"]
}
moved {
  from = vault_policy.this["personal-read"]
  to   = vault_policy.platform["personal-read"]
}
moved {
  from = vault_policy.this["ci-write"]
  to   = vault_policy.platform["ci-write"]
}
moved {
  from = vault_policy.this["dev-read"]
  to   = vault_policy.platform["dev-read"]
}
