# Apex redirect operator

This root retains `cloudflare_dns_record.apex` and `cloudflare_ruleset.apex`. The ruleset is zone-wide. Verify that it contains only the existing redirect to the corresponding www host. Stop if another owner or rule is present.

Follow the [operator storage rules](../compute/README.md). Restore the encrypted local state and its independent `TF_VAR_apex_passphrase`. Supply a zone-scoped `CLOUDFLARE_API_TOKEN`, the validated `TF_VAR_manifest` and `TF_VAR_redirect` with the verified `zone_id`, `record_id`, `ruleset_id`, `apex` name and destination `service` key.

Run `tofu init -input=false -lockfile=readonly -backend-config="path=$PRIVATE/apex.tfstate"` followed by `tofu plan -input=false -parallelism=1 -detailed-exitcode -out="$PRIVATE/apex.tfplan"`. Require exit code zero. If recovering by import, verify the former owner has already released both objects without destruction. Accept only imports of the original IDs and no provider changes. Verify HTTPS and the exact 301 destination including path and query, then back up and restore the encrypted state.
