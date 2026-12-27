# Separately bound service

Use this root only for a private manifest service whose public binding and DNS records already live together in their own encrypted operator state. Keep `railway_custom_domain.proxy`, `cloudflare_dns_record.traffic` and `cloudflare_dns_record.verification` unindexed. The normal routing root uses different addresses.

Follow the [operator storage rules](../../compute/README.md). Restore the original private routing snapshot and its independent `TF_VAR_passphrase`. Supply `CLOUDFLARE_API_TOKEN`, `TF_VAR_railway_token`, the validated `TF_VAR_manifest` and the verified `TF_VAR_route` object. Set `name` to the service key and `hostname`, `port` and `health_path` to the approved binding. Supply the original IDs as `service`, `environment`, `zone`, `traffic` and `verification`. Keep the hostname out of this service’s manifest so compute cannot claim the same binding.

Initialize with `tofu init -input=false -lockfile=readonly -backend-config="path=$PRIVATE/routing.tfstate"` and run `tofu plan -input=false -parallelism=1 -detailed-exitcode -out="$PRIVATE/routing.tfplan"`. Require exit code zero. Check the domain ID against the original binding and scoped release credential. Verify both public records, TLS and readiness. If the state or binding is missing, stop and recover from backup before planning any changes.
