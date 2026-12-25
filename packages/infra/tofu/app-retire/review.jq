# Reject replacements and any change outside this caller's hosting.
def hosting_module:
  .module_address as $address |
  any($requested[]; ("[" + tojson + "]") as $key |
    $address == ("module.service" + $key) or
    $address == ("module.internal_service" + $key));
def allowed:
  .change.actions == ["no-op"] or
  (.mode == "data" and .change.actions == ["read"]) or
  (.address == "vault_kv_secret_v2.registry" and .change.actions == ["update"]
   and .change.before.name == ("registry/apps/" + $repository)
   and .change.after.name == .change.before.name) or
  (.change.actions == ["delete"] and
    (hosting_module and
     (.type | IN("railway_service","railway_custom_domain","railway_variable_collection","graphql_mutation","cloudflare_dns_record")) or
     (.address | test("^(cloudflare_dns_record\\.alias(_verification)?|railway_custom_domain\\.alias)\\["))));
($requested | type == "array" and length > 0) and
.variables.repository.value == $repository and
(.variables.manifest.value.services | keys) == ($requested | sort) and
([.resource_changes[] | select(.type == "railway_service" and .change.actions == ["delete"]) | .change.before.name] | sort) == ($requested | sort) and
all(.resource_changes[]; allowed)
