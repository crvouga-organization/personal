# Release credential delivery

This operator root owns only `github_actions_secret.release` in a separate
encrypted local `access.tfstate`. It delivers one sensitive `RAILWAY_RELEASE`
JSON value to the approved repository. Keep all operator keys, the account
token and the encrypted issuance state outside the deployment runner.

## Existing installation

Pause deployments and restore the matching delivery state. Check the
original lineage, serial, owner, token ID and service bindings. Never issue
a replacement to relocate a root. Use the original `TF_VAR_operator_key`
and the verified `TF_VAR_credential` JSON in memory. Avoid command-line
secret arguments, plaintext files and logging. Set `GITHUB_TOKEN` privately.

Set `TF_VAR_repository` to the approved `owner/repository` and
`TF_VAR_manifest_path` to the absolute path of its validated, tracked
`hosting.json`. Set `TF_VAR_database_enabled` to `true` if compute supplies
a database connection, otherwise `false`. All credentials contain `token`,
`token_id`, `project_id` and `environment_id`.

- One service uses top-level `service_id` and `domain_id`.
- Multiple services use `services` keyed by exact manifest name. Each
  entry has only `service_id` and `domain_id`.
- `manifest_sha256` is the lowercase SHA-256 of the raw manifest bytes,
  including whitespace. Database connections, secret references, environment variables beyond PORT and
  separately routed services require it. Any supplied digest is checked.

Run OpenTofu 1.13.0 in this directory with `ACCESS` set to a private absolute
directory outside the checkout, distinct from all other operator states.

```bash
set +x
set -euo pipefail
umask 077
unset TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH RAILWAY_API_TOKEN
export TF_DATA_DIR="${ACCESS:?}/tofu"
test -s "$ACCESS/access.tfstate"
tofu init -input=false -lockfile=readonly -backend-config="path=$ACCESS/access.tfstate"
tofu plan -input=false -parallelism=1 -detailed-exitcode -out="$ACCESS/verify.tfplan"
```

Require zero changes. Treat any drift as a separate maintenance operation.
For a manifest update or approved rotation, verify the prior credential,
all bindings and the current deployed revision. Review only the intended
in-place value change on the same secret. Apply only that saved plan with
`-parallelism=1`. Keep the working token until deployment and restore pass.

## First delivery

Complete [issuance and independent verification](../issuance/README.md)
first. Confirm the token can read the expected environment, services and
verified domains through the project header. Prepare a private nonsecret
binding record in `BINDING` from the verified operator metadata. Include
`repository`, `project_id`, `environment_id` and a `services` map with
`service_id` and `domain_id` for every name, even for a single service.
For a separately managed domain use the ID from its routing state.

From the initialized **issuance directory** with the original issuance
key, `TF_DATA_DIR`, `PRIVATE`, `TOKEN_ID` and `TF_VAR_name`, set the target
repository, database setting and manifest path as above. Use a private
Bash session with tracing disabled and capture the credential in memory.

```bash
set +x
set -euo pipefail
umask 077
digest=$(sha256sum < "$TF_VAR_manifest_path" | cut -d' ' -f1)
TF_VAR_credential=$(tofu show -json "$PRIVATE/token.tfstate" |
  jq -ce -f ../access/bind.jq --arg id "${TOKEN_ID:?}" --arg digest "$digest" \
    --slurpfile binding "${BINDING:?}" --slurpfile manifest "$TF_VAR_manifest_path")
export TF_VAR_credential
unset RAILWAY_API_TOKEN TF_VAR_operator_key TF_DATA_DIR
cd ../access
```

Use a new independent delivery key in `TF_VAR_operator_key` and a fresh
`ACCESS` directory. Set `GITHUB_TOKEN` privately. Pause concurrent changes.
GitHub can overwrite an existing secret on creation. Verify the complete
secret metadata before planning and again before apply.

```bash
export TF_DATA_DIR="${ACCESS:?}/tofu"
test ! -e "$ACCESS/access.tfstate"
tofu init -input=false -lockfile=readonly -backend-config="path=$ACCESS/access.tfstate"
metadata="repos/$TF_VAR_repository/actions/secrets?per_page=100"
gh api "$metadata" > "$ACCESS/before.json"
tofu plan -input=false -parallelism=1 -out="$ACCESS/access.tfplan"
tofu show -json "$ACCESS/access.tfplan" |
  jq -e -f review.jq --arg digest "$digest" --slurpfile inventory "$ACCESS/before.json" >/dev/null
tofu show "$ACCESS/access.tfplan"
```

Require exactly one new sensitive `RAILWAY_RELEASE` entry. Once approved,
recheck the manifest and metadata before applying that saved plan.

```bash
test "$digest" = "$(sha256sum < "$TF_VAR_manifest_path" | cut -d' ' -f1)"
gh api "$metadata" | cmp - "$ACCESS/before.json"
tofu apply -input=false -parallelism=1 "$ACCESS/access.tfplan"
unset TF_VAR_credential GITHUB_TOKEN TF_VAR_operator_key TF_DATA_DIR
```

Back up the encrypted delivery state and its key separately. Check all
secret timestamps and require a clean replan from a restored backup.
Confirm the released image, health probes and recovery of the project's
encrypted `app.tfstate`. See [offline checks](../recovery/README.md#offline-checks).
