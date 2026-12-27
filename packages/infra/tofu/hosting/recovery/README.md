# Per-repository state recovery

This operator root owns one dedicated R2 bucket, one bucket-scoped token
and the caller's three `PROJECT_STATE_*` Actions secrets. Keep a separate
encrypted local state, provider data directory and independent key for
each repository and each operator root. The release alone uses the locked
R2 object `app.tfstate` for containers or `edge.tfstate` for edge applications. Never put operator state or plans in that bucket.

## Restore or relocate an existing root

Pause writers. Restore the latest encrypted `recovery.tfstate` to a private
absolute directory outside either checkout. Verify its lineage, serial,
owner, bucket, account and original token metadata against the independent
backup record. Leave all existing bindings and keys in place. Missing state
or a lost one-time token requires recovery from backup. Never rerun bootstrap.

Run OpenTofu 1.13.0 here with these protected environment variables.

- `TF_VAR_repository` is the approved `owner/repository`. `TF_VAR_account_id`
  and `TF_VAR_state_bucket` identify the exact account and bucket. Avoid
  deriving either identifier from the repository name.
- `TF_VAR_manage_backend_settings=false` preserves the original five managed
  addresses. Keep the existing `STATE_BUCKET` and `CLOUDFLARE_ACCOUNT_ID`
  entries under their current owner. Use `true` for a state that also owns
  those entries and the immutable deployment binding. Keep that decision
  unchanged across restores.
- `TF_VAR_operator_key` decrypts the operator state and saved plans.
  `TF_VAR_project_key` is the original independent 48-byte lowercase hex
  project key. Store key backups separately from encrypted artifacts.
- `CLOUDFLARE_API_TOKEN` and `GITHUB_TOKEN` stay on the operator machine.
  Disable tracing and debug logs. Set `PRIVATE` to this root's directory.

```bash
set +x
set -euo pipefail
umask 077
unset TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH
export TF_DATA_DIR="${PRIVATE:?}/tofu"
test -s "$PRIVATE/recovery.tfstate"
tofu init -input=false -lockfile=readonly -backend-config="path=$PRIVATE/recovery.tfstate"
tofu plan -input=false -parallelism=1 -detailed-exitcode -out="$PRIVATE/verify.tfplan"
```

Require zero changes. Stop on drift, moves, imports, deletions or missing
resources. Independently restore the encrypted `app.tfstate` backup with the
project key. Check its lineage, serial, bindings and deployed images before
resuming releases. Never replay a historical plan.

## Bootstrap a new backend

Only use this procedure for an unused bucket, absent credentials and a new
operator state. Confirm all three independently. Keep deployments paused
and coordinate exclusive writes. Back up two independent random 48-byte
keys as lowercase hex. Set the same inputs above with
`TF_VAR_manage_backend_settings=true`. Verify the permission group ID for
**Workers R2 Storage Bucket Item Write** independently in `permission`.

For edge projects set `TF_VAR_separate_state_account=true` at bootstrap and on all subsequent plans. This delivers `PROJECT_STATE_ACCOUNT_ID` in place of the normal `CLOUDFLARE_ACCOUNT_ID` setting. It leaves any application-owned account setting untouched. Do not change this option on an existing state.

Use a fresh private directory, the shell protections and `TF_DATA_DIR`
above. Collect the complete Actions secret metadata before planning.
The gate rejects truncated lists and existing target names in any case.
GitHub can overwrite an existing value during a create.

```bash
test ! -e "$PRIVATE/recovery.tfstate"
tofu init -input=false -lockfile=readonly -backend-config="path=$PRIVATE/recovery.tfstate"
metadata="repos/$TF_VAR_repository/actions/secrets?per_page=100"
gh api "$metadata" > "$PRIVATE/before.json"
tofu plan -input=false -parallelism=1 -out="$PRIVATE/bootstrap.tfplan"
tofu show -json "$PRIVATE/bootstrap.tfplan" |
  jq -e -f review.jq --arg permission "${permission:?}" \
    --slurpfile inventory "$PRIVATE/before.json" >/dev/null
tofu show "$PRIVATE/bootstrap.tfplan"
```

Review exactly eight creates. Expect one bucket, its token, one local
binding and five Actions secrets. The token must grant only object access
on that bucket. The runner gets `STATE_BUCKET`, `CLOUDFLARE_ACCOUNT_ID`,
`PROJECT_STATE_PASSPHRASE`, `PROJECT_STATE_ACCESS_KEY_ID` (token ID) and
`PROJECT_STATE_SECRET_ACCESS_KEY` (SHA-256 of the raw token). Never log
plan JSON or send the raw R2 token or operator key to the caller.

After approval, compare metadata again and apply only the reviewed plan.

```bash
gh api "$metadata" | cmp - "$PRIVATE/before.json"
tofu apply -input=false -parallelism=1 "$PRIVATE/bootstrap.tfplan"
```

Back up the encrypted state immediately. Verify the token's actual policy,
secret metadata, independent restore and unchanged replan. Reconcile any
interruption against live metadata before another plan. Continue with the
[issuance](../issuance/README.md) and [delivery](../access/README.md) roots
once project and service identities have been verified.

## Offline checks

With OpenTofu, jq, Python 3 and the locked providers available, run from
the parent hosting directory. For a local mirror, append
`-plugin-dir="$MIRROR"` to each init. The tests use mocked providers and a
loopback server. The plan checks reuse the initialized provider directories.

```bash
export TF_VAR_operator_key=offline-only-validation-passphrase
for root in recovery access; do
  tofu -chdir="$root" init -input=false -backend=false -lockfile=readonly
  tofu -chdir="$root" validate
  tofu -chdir="$root" test
done
python3 recovery/test-operators.py
```
