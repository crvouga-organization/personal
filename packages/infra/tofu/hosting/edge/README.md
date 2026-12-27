# Existing edge applications

Use the [hosting manifest](../hosting.schema.json) with an `edge` section instead of `services`. The operator owns the providers, isolated backend and rollout. The application owns its requirements, source, build and compatibility checks. This root adopts a single existing Worker with SQLite-backed objects, static assets, existing archive storage, HTTPS domains, a wildcard route and a [TCP gateway](gateway.md). It does not allocate a new site or migrate data.

## Caller

1. Validate the manifest through the shared [workflow](../../../../../.github/workflows/hosting.yml) with `validate_only: true` and no credentials. A top-level `disabled: true` prohibits release.
2. On the default branch, complete application, storage compatibility and gateway tests without hosting credentials. Upload an artifact named `edge-build` in the same run. Include only public files. Supply `modules/index.js`, any other JavaScript modules, `assets/_headers`, `assets/_redirects`, the public site under `assets/` and the tested binary at `assets/tcp/<sha256>.bin`. No links, private configuration or keys. The first domain is the apex and serves the binary. The gateway must use a different hostname.
3. Make the shared workflow job depend on that successful build. Inherit the application's credentials only on a default-branch push or manual release. Keep runtime allowance refresh and public application tests in the caller after that job.

The release job checks out only the manifest and the central implementation at the validated revision. It downloads data from the same run, executes no caller scripts and never loads a caller-supplied OpenTofu configuration. The manifest lists binding names under `preserve`. The provider inherits these from the exact live version without reading secret values. Existing public variables, object class bindings, rate limits, archive names, routing rules and CPU limits must match. A configuration change needs a separately reviewed operator plan.

## Adoption and deployment

Use [recovery](../recovery/README.md) with a new bucket, independent encryption keys and `TF_VAR_separate_state_account=true`. The application supplies its own `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_API_TOKEN` and `DIGITALOCEAN_TOKEN`. The edge account needs read access to zone, DNS, spend policies, storage, domains, routes and Workers, and permission to publish Worker versions and deployments. Gateway access is read-only. Keep backups of the encrypted operator state and locked `edge.tfstate` object separately from their keys.

The [release](release.sh) checks the active zone, enabled spending blocks, sole serving version, binding identities, dedicated gateway, TLS and DNS. It applies two [reviewed](review.py) encrypted plans.

- **Stage** imports the exact existing resources. Every persistent resource must plan no changes. A new revision can create only an undeployed immutable version. The previous version stays available remotely. OpenTofu drops its old candidate reference from state.
- **Promote** verifies module bytes, limits, asset routing and binding identities against the serving version. A separate deployment sends all traffic to that candidate after checking the branch head again. The pinned provider keeps prior versions and deployments as immutable history. Post-release checks require the expected live version, public binary digest, gateway TLS, unchanged gateway identities and a clean plan.

On interruption, compare the active deployment, candidate, branch head and encrypted state before retrying. If the version is already live, verify it before resuming. If publication failed before promotion the existing deployment still serves traffic. Stop on a mismatched identity, unexpected change, missing state or split rollout. For rollback, review the previous version's compatibility and retained data first. Revert the application source through its normal checked release flow. Never delete an object namespace, archive or gateway to roll back a release.

Run `HOSTING_EDGE_MANIFEST=/absolute/path/to/hosting.json bun run health --only edge --verbose` from the platform root for public TLS, HTTPS and listener checks. Run `bash packages/infra/tofu/hosting/check.sh` for offline validation, loopback provider adoption, staging and promotion tests.
