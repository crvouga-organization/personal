# Transitional: copies each hosted repository's values out of the shared
# personal documents into its own secret/apps/<owner>/<repo>/{dev,prd}, once.
# From then on the repository owns those documents (ignore_changes), and this
# file goes away when the services leave the inventory.
locals {
  seed_repository = {
    for service in local.config.services : service.id => try(service.github_repo, regex("^https://github\\.com/([^/]+/[^/#]+)", service.source_code_url)[0])
    if try(service.kind, "railway") == "railway" && !try(service.standalone, false)
  }
  seed_services = { for service in local.config.services : service.id => service
    if contains(keys(local.seed_repository), service.id) && try(local.seed_repository[service.id], local.config.github.infra_repo) != local.config.github.infra_repo
  }
  # Runtime name => shared-document key, for values the platform does not provide.
  # seed_secrets names values only the repository's own workflows read.
  seed_refs = { for repository in distinct(values({ for id, service in local.seed_services : id => local.seed_repository[id] })) : repository => merge([
    for id, service in local.seed_services : {
      for secret in concat(try(service.secrets, []), [for name in try(service.seed_secrets, []) : { name = name }]) : secret.name => try(secret.vault_key, secret.name)
      if !contains(local.platform_keys, try(secret.vault_key, secret.name))
    } if local.seed_repository[id] == repository
  ]...) }
  # Prefixed shared keys a repository reads locally under their shared name.
  seed_prefixes = { for repository, refs in local.seed_refs : repository => distinct([
    for name, key in refs : "${split("_", key)[0]}_" if name != key
  ]) }
  # Vault tokens delivered into the shared documents stay with their owners.
  seed_excluded = [for token in local.vault.tokens : trimprefix(token.sink, "vault_kv.") if startswith(token.sink, "vault_kv.")]
  legacy        = { for config in local.vault.kv.configs : config => jsondecode(vault_kv_secret_v2.personal[config].data_json) }
  legacy_keys   = { for config in local.vault.kv.configs : config => nonsensitive(keys(local.legacy[config])) }
  # Document path => { stored name => shared key }; names only, never values.
  seed = { for pair in setproduct(keys(local.seed_refs), local.vault.kv.configs) : "${pair[0]}/${pair[1]}" => merge(
    { for key in local.legacy_keys[pair[1]] : key => key if anytrue([for prefix in local.seed_prefixes[pair[0]] : startswith(key, prefix)]) && !contains(local.seed_excluded, key) },
    { for name, key in local.seed_refs[pair[0]] : name => key if contains(local.legacy_keys[pair[1]], key) },
  ) }
}

resource "vault_kv_secret_v2" "application_seed" {
  for_each  = { for path, names in local.seed : path => names if length(names) > 0 }
  mount     = vault_mount.secret.path
  name      = "apps/${each.key}"
  data_json = jsonencode({ for name, key in each.value : name => local.legacy[reverse(split("/", each.key))[0]][key] })
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [data_json]
  }
}

# Keeps secret/platform/handoff listable after every adopted service has
# removed its own handoff document. No service is named "index".
resource "vault_kv_secret_v2" "handoff_index" {
  mount     = vault_mount.secret.path
  name      = "platform/handoff/index"
  data_json = jsonencode({ purpose = "Transitional handoff identifiers; see packages/infra/tofu/app/handoff.tf." })
}
