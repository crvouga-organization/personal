# Domains remain at Squarespace

The Cloudflare registrar/DNS consolidation was cancelled on 2026-10-14.
`chrisvouga.dev` remains registered through Squarespace Domains. The
cancellation preserved the original nameservers; Cloudflare DNS for
`chrisvouga.dev` is managed here. Other registrations and zones are outside
this repository. Registrar ownership and DNS hosting are separate services.

The ten empty pending Cloudflare zones created for the migration were removed
through a reviewed encrypted OpenTofu saved plan. Their DNSSEC resources were
also removed. Live parent delegation matched every original baseline before
cleanup. Critical website and DNS checks passed before and after the apply.
No transfer resource or transfer attempt receipt was found in the existing state
or local evidence. Existing Cloudflare zones, records, hosting, redirects and
subscriptions were retained.

The migration command now refuses execution. `bun domains inventory` and
`bun domains discover` are read-only. `bun health --only domains --verbose`
checks Squarespace registration/transfer locks, retained delegations, DNSSEC and
web endpoints. Missing Cloudflare credentials are reported as skipped API checks;
public registration and delegation checks still run. Desired policy remains in
`tofu/modules/inventory/inventory.tf.json`.

The original encrypted owner-operation state, browser profile, baselines,
receipts, private source backup and cancellation plan/apply proof remain under
ignored `.domain-migration/`. Preserve these recovery records; do not commit or
publish them or replay old migration plans.
