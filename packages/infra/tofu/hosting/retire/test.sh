#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
test_plan() {
  purpose=$1
  copies=$(jq -cn --argjson names "$2" '
    $names | map({key:.,value:"2026-01-01T12:00:00Z"}) | from_entries')
  plan=$(jq -cn --arg purpose "$purpose" --argjson copies "$copies" '
    {errored:false, variables:{purpose:{value:$purpose},repository:{value:"owner/example"},copies:{value:$copies}},
     resource_changes:[$copies | keys[] | . as $name | ("example:"+$name) as $id |
     {mode:"managed",type:"github_actions_secret",address:("github_actions_secret.unused[" + ($name|tojson) + "]"),
      change:{actions:["no-op"],importing:{id:$id},before:{id:$id, secret_name:$name,repository:"example",
      remote_updated_at:"2026-01-01 12:00:00 +0000 UTC"}}}]}')
}
test_plan database '["PLANETSCALE_SERVICE_TOKEN_ID","PLANETSCALE_SERVICE_TOKEN","PLANETSCALE_ORGANIZATION"]'
review() {
  local candidate result=reject
  candidate=$(jq -c "$3" <<<"$plan")
  if jq -e -f review.jq --arg purpose "$purpose" --arg repository owner/example --argjson copies "$copies" --arg phase "$1" <<<"$candidate" >/dev/null; then
    result=allow
  fi
  if [[ $result != "$2" ]]; then echo "Unexpected result for $1 $3" >&2; exit 1; fi
}
review import allow '.'
review retire reject '.'
review import reject '.resource_changes[0].change.actions = ["update"]'
review import reject '.resource_changes[0].change.importing.id = "other"'
plan=$(jq -c '.resource_changes[].change |= (del(.importing) | .actions = ["delete"])' <<<"$plan")
review retire allow '.'
review import reject '.'
review retire reject '.resource_changes |= .[:2]'
review retire reject '.resource_changes += [.resource_changes[0]]'
review retire reject '.resource_changes[0].change.before.repository = "other"'
review retire reject '.resource_changes[0].change.before.remote_updated_at = "2026-01-02 12:00:00 +0000 UTC"'
review retire reject '.resource_changes[0].change.before.secret_name = "STATE_PASSPHRASE"'
review retire reject '.resource_changes[0].change.actions = ["delete","create"]'
review retire reject '.variables.repository.value = "other/example"'
review retire reject '.resource_drift = [.resource_changes[0]]'
review retire reject '.errored = true'
for group in dispatch publishing backend registry docker dns railway; do
  case "$group" in
    dispatch) names='["DEPLOY_DISPATCH_TOKEN"]' ;;
    publishing) names='["DEPLOY_DISPATCH_TOKEN","GHCR_TOKEN"]' ;;
    registry) names='["GHCR_PUBLISH_TOKEN"]' ;;
    docker) names='["DOCKER_USERNAME","DOCKER_PASSWORD"]' ;;
    dns) names='["CLOUDFLARE_API_TOKEN"]' ;;
    railway) names='["RAILWAY_TOKEN"]' ;;
    backend) names='["STATE_ACCESS_KEY_ID","STATE_SECRET_ACCESS_KEY"]' ;;
  esac
  test_plan "$group" "$names"
  review import allow '.'
  review import reject '.variables.purpose.value="database"'
  review import reject '.resource_changes[0].change.before.remote_updated_at="2026-04-01 00:00:00 +0000 UTC"'
  review import reject '.resource_changes[0].change.actions=["delete","create"]'
  plan=$(jq -c '.resource_changes[].change |= (del(.importing) | .actions = ["delete"])' <<<"$plan")
  review retire allow '.'
  review retire reject 'del(.resource_changes[0])'
  review retire reject '.resource_changes[0].change.before.remote_updated_at="2026-04-01 00:00:00 +0000 UTC"'
  review retire reject '.resource_changes[0].change.actions=["update"]'
  review retire reject '.resource_changes[0].change.actions=["delete","create"]'
  review retire reject '.resource_changes[0].change.actions=["create","delete"]'
done
for other in RAILWAY_RELEASE CLOUDFLARE_API_TOKEN STATE_PASSPHRASE PROJECT_STATE_PASSPHRASE PROJECT_STATE_ACCESS_KEY_ID PROJECT_STATE_SECRET_ACCESS_KEY; do
  for names in "[\"$other\"]" "[\"RAILWAY_TOKEN\",\"$other\"]"; do
    test_plan railway "$names"
    review import reject '.'
    plan=$(jq -c '.resource_changes[].change |= (del(.importing) | .actions = ["delete"])' <<<"$plan")
    review retire reject '.'
  done
done
test_plan database '["DEPLOY_DISPATCH_TOKEN"]'
review import reject '.'
test_plan publishing '["GHCR_TOKEN"]'
review import reject '.'
test_plan backend '["STATE_PASSPHRASE","STATE_SECRET_ACCESS_KEY"]'
review import reject '.'
test_plan dns '["CLOUDFLARE_API_TOKEN","CLOUDFLARE_ACCOUNT_ID"]'
review import reject '.'
test_plan docker '["DOCKER_PASSWORD"]'
review import reject '.'
test_plan registry '["GHCR_TOKEN"]'
review import reject '.'
test_plan other '["STATE_PASSPHRASE"]'
review import reject '.'
echo "Credential retirement review tests passed."
