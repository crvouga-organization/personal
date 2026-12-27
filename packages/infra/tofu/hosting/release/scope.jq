# Shared identity checks for the two separate release policies.
def operations($services; $vars):
  $vars.credential.value as $credential |
  [ $services | to_entries[] |
    .key as $name |
    (if .value.hostname == null then "internal_service" else "service" end) as $module |
    ($credential.services[$name] // $credential) as $target |
    ("docker.io/" + $vars.image_owner.value + "/" + ($vars.repository.value | split("/")[1]) +
     "-" + $name + ":" + $vars.image_tag.value) as $image |
    ("image", "settings", "regions") as $op |
    {key: ("module." + $module + "[" + ($name | tojson) + "].graphql_mutation." + $op),
     value: {name:$name, op:$op, image:$image,
             ids:{serviceId:$target.service_id, environmentId:$credential.environment_id}}}
  ] | from_entries;

def bound($ids):
  .read_query_variables == $ids and
  .mutation_variables.serviceId == $ids.serviceId and
  .mutation_variables.environmentId == $ids.environmentId;

def operation($target):
  $target != null and .mode == "managed" and .type == "graphql_mutation" and .name == $target.op and
  .provider_name == "registry.opentofu.org/sullivtr/graphql" and
  .previous_address == null and .change.importing == null and .deposed == null and
  (.change.after | bound($target.ids));

def scoped($services; $expected):
  .variables.credential.value as $credential |
  .planned_values.outputs as $planned |
  .format_version == "1.2" and .errored == false and
  (.checks | type == "array" and all(.[]; .status == "pass") and
   any(.[]; .address.to_display == "output.project_id") and
   any(.[]; .address.to_display == "var.credential")) and
  ($services | type == "object" and length > 0) and
  ($planned | keys) == ["project_id","services"] and
  $planned.project_id.value == $credential.project_id and
  ($services | keys) == ($planned.services.value | keys) and
  (if $credential.services == null then ($services | length) == 1
   else ($credential.services | keys) == ($services | keys) end) and
  all($services | keys[]; . as $name |
    $services[$name].hostname == $planned.services.value[$name].hostname) and
  (.resource_changes | type == "array" and (map(.address) | sort) == ($expected | keys)) and
  all(.resource_changes[];
    $expected[.address] as $target |
    operation($target) and
    ($target.op != "image" or (
      .change.after.mutation_variables == ($target.ids + {image:$target.image}) and
      $planned.services.value[$target.name].image == $target.image)));
