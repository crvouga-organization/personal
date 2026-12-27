# Compare to the independent metadata snapshot. No secret values are readable.
def timestamp: sub(" \\+0000 UTC$"; "Z") | sub(" "; "T");
def expected:
  {database:["PLANETSCALE_ORGANIZATION","PLANETSCALE_SERVICE_TOKEN","PLANETSCALE_SERVICE_TOKEN_ID"],
   dispatch:["DEPLOY_DISPATCH_TOKEN"],
   publishing:["DEPLOY_DISPATCH_TOKEN","GHCR_TOKEN"],
   backend:["STATE_ACCESS_KEY_ID","STATE_SECRET_ACCESS_KEY"],
   registry:["GHCR_PUBLISH_TOKEN"],
   docker:["DOCKER_PASSWORD","DOCKER_USERNAME"],
   dns:["CLOUDFLARE_API_TOKEN"],
   railway:["RAILWAY_TOKEN"]}[$purpose];
def eligible:
  .change.before as $b |
  $b.secret_name as $name |
  ($repository | split("/")[1]) as $repo |
  ($repo + ":" + $name) as $id |
  .mode == "managed" and .type == "github_actions_secret" and
  .address == ("github_actions_secret.unused[" + ($name | tojson) + "]") and
  .previous_address == null and
  $b.id == $id and $b.repository == $repo and
  ($b.remote_updated_at | timestamp) == $copies[$name] and
  (if $phase == "import" then
     .change.importing.id == $id and .change.actions == ["no-op"]
   elif $phase == "retire" then
     .change.importing == null and .change.actions == ["delete"]
   else false end);

.errored == false and (.resource_drift // []) == [] and
expected != null and .variables.purpose.value == $purpose and
.variables.repository.value == $repository and .variables.copies.value == $copies and
($copies | keys) == expected and
([.resource_changes[].change.before.secret_name] | sort) == expected and
all(.resource_changes[]; eligible) and
all(.checks[]?; .status == "pass")
