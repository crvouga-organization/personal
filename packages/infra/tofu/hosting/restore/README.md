# Temporary database restore access

Use this isolated root only during an approved restore. It owns one temporary `planetscale_postgres_branch_role.restore` and no database, permanent role, DNS or compute resources. A normal release or state relocation never needs a new role.

Follow the [operator storage rules](../compute/README.md). If a restore is already in progress, recover its original encrypted state and independent `TF_VAR_passphrase`. For a new restore, use a fresh private local state and a separate random key of at least 32 characters. Supply the destination `TF_VAR_organization`, `TF_VAR_database`, dedicated temporary `TF_VAR_role_name` and protected `TF_VAR_service_token_id` and `TF_VAR_service_token`.

1. Run `tofu init -input=false -lockfile=readonly -backend-config="path=$PRIVATE/restore.tfstate"`. For new access save a plan with `tofu plan -input=false -parallelism=1 -out="$PRIVATE/restore.tfplan"`. Verify the destination and that only the temporary role will be created. Apply only the reviewed plan.
2. Pass the sensitive `connection` output directly to the restore process as libpq environment variables. Never log it. Keep writers paused and verify the restored data before resuming traffic.
3. Run `tofu plan -destroy -input=false -parallelism=1 -out="$PRIVATE/revoke.tfplan"` in this isolated root. Verify that only the temporary role will be removed. Apply the reviewed plan serially, confirm the role is absent and retain encrypted evidence privately.
