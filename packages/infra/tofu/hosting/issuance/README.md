# Railway project tokens

This operator root manages one token for one existing Railway environment.
Keep its encrypted local state, backups and key separate for each issuance.
The release job never runs this root or receives the operator credential.

The pinned service provider accepts bearer tokens. Railway requires a
[separate project header](https://docs.railway.com/integrations/api#using-a-project-token)
for environment access. Before changing any release, verify that its client can
read the exact service and deploy the intended image with that header. Keep the
existing credential until the replacement has passed a real deployment and
recovery check. This root does not publish secrets or change a running service.
After verification, use the [delivery root](../access/README.md) to bind
the verified identity to the caller's services. Existing installations
keep their original encrypted issuance state and key.

## Prepare

Run from this directory on Linux amd64 or arm64 with OpenTofu 1.13.0, jq,
Bash and Go supporting toolchain selection. Review the provider source and lock
in the same revision. The plugin is built into a local mirror, with no global
installation or registry publication. The pinned build uses Go 1.27.5.

1. Confirm the destination against the application's encrypted state and live
   Railway metadata. Record the project ID, environment ID and a unique label
   starting with `release-`. Keep creation and rotation in separate states.
2. Choose a private directory outside the checkout. Back up an independent
   random operator key of at least 32 characters separately. Disable tracing
   and debug logging. Supply `TF_VAR_operator_key` and `RAILWAY_API_TOKEN`
   from protected operator storage. Provide `TF_VAR_project_id`,
   `TF_VAR_environment_id` and `TF_VAR_name` from the approved record.
3. For an existing issuance, restore the exact encrypted state first. A
   missing file must never trigger a new issuance.

```bash
set +x
set -euo pipefail
umask 077
unset TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH RAILWAY_REVOKE_TOKEN_ID
: "${PRIVATE:?Choose an absolute private directory outside the checkout}"
bash build.sh
export TF_DATA_DIR="$PRIVATE/tofu"
tofu init -input=false -lockfile=readonly -plugin-dir="$PWD/.terraform/mirror" \
  -backend-config="path=$PRIVATE/token.tfstate"
tofu validate

review_token_plan() {
  tofu show -json "$PRIVATE/$1.tfplan" |
    jq -e -f review.jq --arg phase "$1" --arg id "$2" \
      --arg project "$TF_VAR_project_id" --arg environment "$TF_VAR_environment_id" \
      --arg name "$TF_VAR_name" >/dev/null
}
```

Use `tofu show` for human review. Its JSON output includes plaintext secrets
and must only flow directly to a trusted check. Do not save or print it.

## Issue and verify

For a new issuance, confirm the operator inventory has no token with the same
name. Keep concurrent changes paused. The provider repeats the scope and
duplicate checks immediately before creation.

```bash
test ! -e "$PRIVATE/token.tfstate"
tofu plan -input=false -parallelism=1 -out="$PRIVATE/issue.tfplan"
review_token_plan issue ""
tofu show "$PRIVATE/issue.tfplan"
```

Require exactly one create. Apply only that plan with
`tofu apply -input=false -parallelism=1 "$PRIVATE/issue.tfplan"`.
The provider checks the new credential through the project header and compares
its ID, name, environment and project with the operator inventory. Independently
record the new Railway token ID in `TOKEN_ID`. Back up the encrypted state
and plan. Restore the state in a separate private directory and require a
no-change plan before any delivery.

```bash
test -s "$PRIVATE/token.tfstate"
tofu plan -input=false -parallelism=1 -detailed-exitcode -out="$PRIVATE/verify.tfplan"
review_token_plan verify "${TOKEN_ID:?Confirm the Railway token ID}"
```

If the result of any mutation is uncertain, stop. Compare the original
metadata, current listing, encrypted state and exact ID. Never repeat an
issuance to retrieve a lost secret. Railway returns the secret only once.

## Revoke one confirmed ID

First prove that no release depends on the token. Retain the backup and verify
the intended ID, name, project and environment independently. If an interrupted
creation left only a remote record, use a fresh recovery directory and
`tofu import -parallelism=1 railwaytoken_project.release "$TF_VAR_project_id/$TOKEN_ID"`
to recover metadata for revocation. The import cannot restore the secret.
Do not use that state for delivery or import a token already under management.

```bash
test -s "$PRIVATE/token.tfstate"
tofu plan -destroy -input=false -parallelism=1 -out="$PRIVATE/revoke.tfplan"
review_token_plan revoke "${TOKEN_ID:?Verify the ID first}"
tofu show "$PRIVATE/revoke.tfplan"
```

After reviewing that single deletion, apply the saved plan once with
`RAILWAY_REVOKE_TOKEN_ID="$TOKEN_ID" tofu apply -input=false -parallelism=1 "$PRIVATE/revoke.tfplan"`.
The provider rechecks ownership and requires the selected ID to disappear.
Independently compare the remaining inventory and check the replacement
release before retiring local access. Never delete by name alone.

## Development

Run `go vet ./...` and `go test -count=1 ./...` from `provider/`. The
tests run a loopback API fixture and drive the real OpenTofu binary through
issue, verification and revocation. No live credentials are needed.

Keep the checked-in provider source, Go checksums, version and OpenTofu
lock together. For CI, run these checks from this directory with the
pinned Go toolchain and dependencies available.

```bash
export TF_VAR_operator_key=offline-only-validation-passphrase
bash build.sh
tofu init -backend=false -input=false -lockfile=readonly -plugin-dir="$PWD/.terraform/mirror"
tofu validate
(cd provider && go vet ./... && go test -count=1 ./...)
```
