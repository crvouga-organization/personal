# CLI proxy

[CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) at https://cli-proxy.chrisvouga.dev: one OpenAI-compatible endpoint in front of the subscription accounts signed in to it. Clients send the client key as a bearer token (`/v1/...`); the dashboard is `/management.html` and takes the separate management key. The portfolio's candidate panel and eval call it with `CLIPROXY_FLEET_CLIENT_API_KEY`.

Everything is declared here. It is a service, not a command: there is no CLI, installer or machine to set up.

| Concern       | Where it is declared                                                                                                                                                                                                                      |
| ------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Service       | `cli-proxy` entry in the [inventory](../infra/tofu/modules/inventory/inventory.tf.json): the `services` root creates the Railway service, custom domain and DNS-only CNAME; Railway issues TLS                                            |
| Sign-ins      | Railway volume `cli-proxy-data` at `/data`: `auths/` holds the provider credentials, `static/` the dashboard; one replica, no sleep                                                                                                       |
| Configuration | [config.template.yaml](config.template.yaml), rendered to `/data/config.yaml` at every start by [entrypoint.sh](entrypoint.sh) with the two keys from Vault. Change routing, upstream headers or limits here, in review                   |
| Backups       | Hourly restic snapshot of `auths/` and `static/` to `cliproxy-fleet/restic` in the shared production bucket, encrypted with `CLIPROXY_FLEET_RESTIC_PASSWORD`; host `cliproxy-railway`, last 48 plus 7 daily, 5 weekly and 12 monthly kept |
| Secrets       | `CLIPROXY_FLEET_CLIENT_API_KEY`, `CLIPROXY_FLEET_MANAGEMENT_KEY`, `CLIPROXY_FLEET_RESTIC_PASSWORD` and the shared `S3_*` fields of `secret/personal/prd`, injected by the `services` root                                                 |
| Image         | [Dockerfile](Dockerfile): upstream `eceasy/cli-proxy-api` and `restic/restic`, both pinned by release and digest                                                                                                                          |
| Health        | `bun run health --only services`: `/` must answer and `/v1/models` must refuse a request without the client key                                                                                                                           |

## Restore

A volume the service has never initialized is filled at start from the newest snapshot: its own (`cliproxy-railway`), otherwise the last checkpoint of the machine that hosted the proxy before (`cliproxy-primary`, read only, never pruned here). A first start refuses to run when the repository is unreachable, because starting empty would make the next backup the newest snapshot. After that first start the volume is the source of truth; the repository is only written.

To restore over a damaged volume, empty `/data` (including `/data/.initialized`) from a Railway shell and redeploy. Never detach or recreate the volume outside OpenTofu.

## Accounts

Add, remove and inspect provider accounts in the dashboard (`/management.html`, management key). They are runtime data on the volume and reach the backups within the hour.

## Upgrades

Change the tag and digest in the [Dockerfile](Dockerfile) in a pull request. Merging builds the image and Deploy rolls it out; the volume keeps the sign-ins. Raise `upstream.claude.header-defaults.user-agent` in the template when Anthropic requires a newer Claude Code version.

## Not automated

- Deleting the cloud objects the former machine-hosted proxy left (see the CLI proxy section of [the OpenTofu README](../infra/tofu/README.md#cli-proxy)).
- Pruning the former machine's `cliproxy-primary` snapshots once they are no longer needed: `restic forget --host cliproxy-primary --keep-last 1 --prune` with the repository and password above.
