# Check the targeted saved plan against independently recorded identifiers.
def record($address; $action; $id):
  .address == ("module.service[" + ($service | tojson) + "]." + $address)
  and .mode == "managed" and .change.actions == [$action]
  and .change.before.id == $id and .change.importing == null
  and .previous_address == null;
def dns($address; $id; $type; $name):
  record("cloudflare_dns_record." + $address; "forget"; $id)
  and .change.before.zone_id == $zone and .change.before.type == $type
  and .change.before.name == $name;
def domain:
  record("railway_custom_domain.this"; "delete"; $binding)
  and .change.before.domain == $host
  and .change.before.service_id == $source
  and .change.before.environment_id == $environment;

.errored == false and
all([$repository,$service,$host,$zone,$traffic,$verification,$binding,$source,$environment][];
  type == "string" and length > 0) and $traffic != $verification and
.variables.repository.value == $repository and
(.variables.manifest.value.services | keys) == [$service] and
.variables.manifest.value.services[$service].hostname == $host and
(.variables.manifest.value.services[$service].aliases // []) == [] and
(.resource_drift // []) == [] and
(.resource_changes | type == "array" and length == 3) and
any(.resource_changes[]; dns("traffic"; $traffic; "CNAME"; $host)) and
any(.resource_changes[]; dns("verification"; $verification; "TXT"; "_railway-verify." + $host)) and
any(.resource_changes[]; domain) and
all(.checks[]?; .status == "pass")
