# Transfer an existing hostname

This temporary operator root releases two records to another state and detaches one Railway domain during a maintenance window. The original service, variables, registry and database remain intact. The normal retirement workflow deletes DNS records and must stay paused during a transfer.

1. Freeze releases and confirm the new private service, database copy, traffic drain, encrypted backups and rollback owner. Confirm the domain has no aliases or other writers. Record both DNS record IDs, zone, Railway domain ID, source service ID and environment ID independently. Prepare the destination import and validate its saved plan before starting downtime.
2. Initialize with the exact existing encrypted application backend and native lock. Use the original repository, image tag and manifest inputs, independent operator credentials and the existing passphrase. Supply the following shell variables from the verified inventory. Keep plans in a private directory.
3. Only use the three targets together. A full plan would schedule unrelated resources for deletion. Reject drift, substitutions or any extra action. Inspect the saved plan and run the guard with pipe failure detection.

```bash
set -euo pipefail
prefix="module.service[\"${service}\"]"
tofu plan -parallelism=1 -out="$plan" \
  -target="$prefix.cloudflare_dns_record.traffic" \
  -target="$prefix.cloudflare_dns_record.verification" \
  -target="$prefix.railway_custom_domain.this"
tofu show -json "$plan" | jq -e -f review.jq \
  --arg repository "$repository" --arg service "$service" --arg host "$host" \
  --arg zone "$zone" --arg traffic "$traffic" --arg verification "$verification" \
  --arg binding "$binding" --arg source "$source" --arg environment "$environment" >/dev/null
```

4. Apply only that reviewed saved plan with `tofu apply -parallelism=1 "$plan"`. Verify release in state and read back both live DNS IDs. Drain outstanding requests, reconcile and verify the last writes, then adopt both existing records into the destination and attach its service. Check HTTPS and application readiness. On failure keep both services and backups intact, inspect both states and repair the binding through the current owner. Retire private hosting separately after verification.
