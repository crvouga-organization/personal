# Public DNS operator

Use this root for the existing per-service `cloudflare_dns_record.traffic` and `cloudflare_dns_record.verification` maps. [Compute](../compute/README.md) owns the public service binding. Leave separately bound private services with [private routing](private/README.md) and zone redirects with [apex](../apex/README.md). Never put DNS provider credentials in a release job.

## Existing DNS

Restore the project’s encrypted local routing state and the independent `TF_VAR_routing_key`. Follow the [operator storage rules](../compute/README.md). Supply `CLOUDFLARE_API_TOKEN` scoped to the zone and the validated application document as `TF_VAR_manifest`. Leave `TF_VAR_initialize` unset. Supply `TF_VAR_routes` keyed by every public service name. Each entry needs `hostname`, `zone_id`, `traffic_id`, `verification_id`, `target` and `verification`. Check the two existing record IDs, CNAME target and TXT value against the verified domain binding.

```sh
tofu init -input=false -lockfile=readonly -backend-config="path=$PRIVATE/routing.tfstate"
tofu plan -input=false -parallelism=1 -detailed-exitcode -out="$PRIVATE/routing.tfplan"
```

Require exit code zero. During a deliberate import, first verify the former owner released both records without deletion. Accept only imports of the original IDs with no DNS changes. Verify the restored encrypted state and both public answers. Never use first setup to replace missing state.

## First DNS setup for a new public project

1. Use an empty private state path and a new independent key of at least 32 characters. Verify that the zone is correct and neither record exists. Use the sensitive `initialization.routes` from [new compute setup](../compute/README.md), add the verified `zone_id` to each entry and pass the map as `TF_VAR_routes`. Omit both record IDs.
2. Set `TF_VAR_initialize` to the exact JSON array of all new hostnames, for example `["web.example.test"]`. Run the commands above. Expect exit code two. Require creation of exactly one DNS-only CNAME and one verification TXT per approved hostname, without any imports or other actions. Apply only the reviewed plan with `tofu apply -parallelism=1 "$PRIVATE/routing.tfplan"`.
3. Capture the sensitive `initialization` output privately. Check both new IDs and supply the returned map as `TF_VAR_routes`. Unset `TF_VAR_initialize` and replan against the same state. Apply only the reviewed removal of the temporary output and require a zero-change plan. Check DNS, verified domain status and HTTPS. Back up the encrypted state and verify recovery.
