# Retire redundant repository credentials

Only an operator runs this root. It imports repository secret metadata and removes one exact group of obsolete copies. It cannot export secret values. Keep the original provider credentials and their independent recovery material intact.

| `TF_VAR_purpose` | Exact entries                                                                           | Evidence required before removal                                                                                                                                                                |
| ---------------- | --------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `database`       | `PLANETSCALE_ORGANIZATION`, `PLANETSCALE_SERVICE_TOKEN_ID`, `PLANETSCALE_SERVICE_TOKEN` | The repository uses no database, or its operator has verified a complete transfer of database administration as described below.                                                                |
| `dispatch`       | `DEPLOY_DISPATCH_TOKEN`                                                                 | The repository's release and package jobs both succeeded without the previous dispatch credential.                                                                                              |
| `publishing`     | `DEPLOY_DISPATCH_TOKEN`, `GHCR_TOKEN`                                                   | Neither credential is used by any release path, including image pulls and registry access. Verify the new deployment and its image source.                                                      |
| `backend`        | `STATE_ACCESS_KEY_ID`, `STATE_SECRET_ACCESS_KEY`                                        | A new single-bucket pair deployed successfully. Restore the current encrypted object independently and confirm its lineage, service and routing identities first.                               |
| `registry`       | `GHCR_PUBLISH_TOKEN`                                                                    | Confirm the project uses the automatic GitHub job token to push and read the image, or has explicitly stopped publishing. Check any private image pulls separately.                             |
| `docker`         | `DOCKER_PASSWORD`, `DOCKER_USERNAME`                                                    | No builds, caches, pulls or runtime settings use this Docker Hub login. Verify the replacement release and its registry independently.                                                          |
| `dns`            | `CLOUDFLARE_API_TOKEN`                                                                  | DNS and account administration are operator-owned. Verify a complete release without this token and compare live routing before removal. Keep the account ID and dedicated backend credentials. |
| `railway`        | `RAILWAY_TOKEN`                                                                         | Complete the scoped release and recovery checks below. Keep `RAILWAY_RELEASE` and the operator's original account token.                                                                        |

Never include state encryption keys, active credentials, or a mixture of groups. Use a fresh encrypted operator state for each repository and group.

1. Confirm the exact repository and default revision. Inspect all workflows, composite actions, dynamic lookups, reusable workflow calls and release branches. Stop if anything still needs these values or if the current provider credential is not recoverable by its owner. GitHub cannot export repository secret values.
2. Use a separate private working directory and independent random passphrase for each repository. Authenticate through the operator's `GITHUB_TOKEN` environment. Set `TF_VAR_purpose` to the reviewed group and `TF_VAR_repository` to the full owner/name and `TF_VAR_copies` to a JSON map from the exact selected secret names to their independently verified GitHub `updated_at` timestamps. Set `TF_VAR_passphrase`. Keep metadata, state and plans out of Git.
3. Initialize with `tofu init -lockfile=readonly -backend-config="path=$PRIVATE/retire.tfstate"`. Save and review these two plans separately. The first imports metadata only. The empty value in the configuration satisfies the provider's required input. The guard prohibits creating or writing a secret. The second plan removes only the selected objects. Never apply a regular creation plan.

```bash
set -euo pipefail
review() {
  tofu show -json "$PRIVATE/$1.tfplan" | jq -e -f review.jq \
    --arg purpose "$TF_VAR_purpose" --arg repository "$TF_VAR_repository" --argjson copies "$TF_VAR_copies" \
    --arg phase "$1" >/dev/null
}
tofu plan -parallelism=1 -out="$PRIVATE/import.tfplan"
review import
tofu apply -parallelism=1 "$PRIVATE/import.tfplan"
tofu plan -destroy -parallelism=1 -out="$PRIVATE/retire.tfplan"
review retire
```

4. Recheck the default revision and live metadata immediately before applying. Stop on any difference. Back up the encrypted state and plans. Apply the reviewed retirement plan with `tofu apply -parallelism=1 "$PRIVATE/retire.tfplan"`. Confirm only the approved copies disappeared, all other names and timestamps stayed the same, and the service still responds. Retain the encrypted evidence, then retire this working directory. For interrupted operations inspect the exact state and remaining metadata before making a new plan.

## Railway account access

Retire only the repository copy. This operation must leave the Railway account token and all project tokens valid.

- Verify that the owner can recover the account credential independently. Audit the default branch and all active release branches, including manual deploys, rollbacks, scripts and reusable actions. Stop if any path still needs account access from the repository.
- Confirm a successful production deployment with `RAILWAY_RELEASE` alone for Railway access. Match the scoped token ID, project and environment to the operator inventory. Verify the exact running image revision, service settings, DNS records and HTTPS responses, including redirects.
- Restore the encrypted token, administration and release states independently. Compare resource IDs, state lineages and deployed inputs. Require no pending changes in the operator and release plans. Keep the recovery keys outside the release workflow.
- After removing the copy, recheck the scoped identity, active image and public endpoints. Retain the deployment credential and all state credentials unchanged.

## Projects that still use PostgreSQL

Removing a service token is safe only when the operator can administer and recover the existing database independently. Keep all branch and role destruction guards. Preserve the original role password in protected storage before transferring state. PlanetScale returns that password only at creation.

- Match the branch, application role, TLS connection and source revision to the live project. Verify an encrypted database backup and state restore before the transfer.
- Use reviewed state-only removals and unchanged imports for existing resources. Require a second plan with no changes. If either database resource still belongs to the release root, stop.
- Use the existing role for the project connection. Keep the provider credentials in operator storage. Confirm that the connection is identical to the original, the release can plan without administration credentials, and the new deployment and its public checks passed.
- Independently restore the deployed state. Check the application variables, database role, branch and public service again. Only then retire the exact three repository copies using the `database` group. Leave the application connection and operator credentials intact.
