# {{infraRepo}} — Cloud operations

> **For operators of this repository.** Use this guide to maintain its services and verify historical allocations during migration. This repository also owns application hosting. Each application declares its requirements and maintains its own development, migration and test procedures.

**This guide never covers developer machines.** Toolchains (mise), workstation config, Docker engine setup, Turborepo caching and disposable test databases are **local development infrastructure** → {{localGuideUrl}}. If your task is about any of those, stop and use that guide instead. Do not mix the two.

On `main` · [This guide]({{cloudGuideUrl}}) · [Guide index]({{indexGuideUrl}})

> **Migration in progress.** Application CI and releases must use credentials from their own repository. Historical data remains available to the operator for recovery. Use the shared hosting workflow with separate state, credentials, storage, identity and observability for each project. Keep the existing shared allocations fixed. Do not add platform keys, schemas, bucket prefixes, replication roles or relay clients.

## Cloud vs local: the boundary

| Question | Cloud (this guide) | Local (the other guide) |
| --- | --- | --- |
| Where does it run? | Railway (infrastructure services), Cloudflare (DNS, R2), managed PostgreSQL, GHCR, GitHub Actions | A developer's computer |
| Who owns it? | OpenTofu in `{{infraRepo}}`, managed through reviewed plans | mise (`mise.toml`), `packages/workstation` |
| How is it changed? | Review a saved OpenTofu plan and apply it through the owning root | The documented local commands |

Traps:

- **`dev` does not mean local.** The Vault `dev` config, the `dev` R2 bucket and the `dev` `DATABASE_URL` are **cloud** resources. A process on your laptop reaching them is still using cloud infrastructure, and everything in this guide applies.
- **Commands can reach the cloud from your machine.** `personal infra-vault run` reads cloud credentials. Check the selected configuration before running any child process.
- **A developer machine is not a hosting target.** Never deploy an app to a developer machine, and never configure a machine through OpenTofu.

## Ground rules

- **Never invent, print, log, or commit secret values.** If an optional secret is missing or invalid, report its key and source, skip only its dependent integration or skill check, and continue unrelated work. Required credentials for an active deployment fail that deployment; never claim a skipped check passed.
- **This guide never installs tools or configures a machine.** A missing CLI (`vault`, `docker`, `gh`, `psql`) is a local-development concern: report it and point to {{localGuideUrl}}.
- Manage this repository’s resources through its OpenTofu roots. Manage application hosting through the generic roots in §4. Keep application-specific requirements in each caller. Never use provider dashboards or administration APIs for provisioning.
- Keep secrets out of images. Scope runtime credentials to the service that needs them.
- Import existing resources before adoption. Review an encrypted saved plan before applying it. Run Railway operations serially with `-parallelism=1`. See {{path:packages/infra/tofu/README.md}}.

## Operator tasks

1. [Check Vault access](#1-vault-secrets) for an infrastructure service or CI job.
2. [Verify PostgreSQL](#2-postgresql) and preserve historical schemas.
3. [Check R2 backups](#3-object-store-cloudflare-r2-s3-compatible) against the original objects.
4. [Review hosting](#4-hosting) and the requirements for manual retirement.
5. [Audit existing relay registrations](#5-auth-relay-google-sign-in) and protect account identities.
6. [Check observability](#6-observability-logs-traces-metrics) for this repository’s services.

## Resources at a glance

{{block:resources}}

The infrastructure repository uses its own Vault documents. Applications supply their own credentials. Historical application documents are retained for operator recovery. Auth agent credentials use isolated `{{kvMount}}/auth-relay-agents/<credential-id>/<config>` documents outside the infrastructure CI read policy.

State backends, provider credentials, the OpenBao storage database, administrative tunnels and control-plane tokens remain OpenTofu-owned. Never reuse them in an application.

`chrisvouga.dev` remains registered at Squarespace; registrar/DNS consolidation is cancelled. Only `chrisvouga.dev` has Cloudflare DNS managed here. `bun domains inventory` and `bun domains discover` are read-only. Consumers must not transfer registrations or change shared nameservers. Cancellation evidence is documented in {{path:packages/infra/docs/domain-migration.md}}.

---

## 1. Vault (secrets)

**Coordinates**

| Thing   | Value                                                                                    |
| ------- | ---------------------------------------------------------------------------------------- |
| Address | `{{vaultAddr}}` (OpenBao; Vault-compatible API + CLI)                                    |
| Engine  | KV v2 mounted at `{{kvMount}}/`                                                          |
| Path    | `{{kvMount}}/{{kvProject}}/<config>` (HTTP API: `{{kvMount}}/data/{{kvProject}}/<config>`)       |
| Project | `{{kvProject}}` for infrastructure services |
| Configs | {{kvConfigs}} — check each key’s scope below. A config name alone does not guarantee resource isolation. |

Existing application documents are retained during migration. Do not add new consumers. The historical documents at `{{kvMount}}/platform/{dev,prd}` may contain {{platformKeys}}. Keep backup copies encrypted and store recovery keys separately.

### Infrastructure keys

The table describes inventory metadata for `{{kvMount}}/{{kvProject}}/<config>`. Historical usage labels grant no access. Preserve the complete existing inputs when applying the Vault root.

{{block:kvKeys}}

### From a developer machine — `personal infra-vault run` (reads cloud Vault)

This reads the **cloud** Vault from a laptop; it does not create anything local. The `personal` CLI and the `vault`/`bao` and `jq` CLIs come from local machine setup ({{localGuideUrl}}). The human logs in once per machine:

```bash
vault login --method=userpass username={{adminUser}}
```

For infrastructure work, use this repository’s `.vault.yaml` with an explicit configuration. It contains coordinates only. Application repositories supply their own environment variables.

```yaml
{{block:vaultYaml}}
```

Then wrap commands:

```bash
personal infra-vault run -- bun run dev                  # injects every field as env vars
personal infra-vault run --config prd -- <cmd>           # override config
personal infra-vault run --dry-run -- <cmd>              # list injected var names only
vault kv metadata get {{kvMount}}/{{kvProject}}/dev       # operator metadata only
```

### Infrastructure CI with GitHub OIDC

Use {{path:.github/actions/vault-secrets/action.yml}} within this repository. Application jobs have no shared development, release or stack role. The historical retirement workflow accepts only manual dispatches on the allowed default branches. Its restricted policy reads the deployment document and maintains the caller’s registry entry.

- JWT auth uses `{{jwtPath}}/`.
- Role `{{jwtRole}}` (policy `{{jwtPolicy}}`, TTL {{jwtTtl}}) reads the platform's own {{ciReadPaths}} and accepts only `{{infraRepo}}`. {{jwtRefBinding}} Never substitute a stored `VAULT_TOKEN` for OIDC.
- Vault restarts **sealed** and auto-unseals on deploy. If calls return 503, poll `GET {{vaultAddr}}/v1/sys/health?standbyok=true` until 200 before failing — {{path:.github/actions/vault-secrets/action.yml}} is a wait + retry pattern to copy.

### Infrastructure runtime access

Infrastructure services read their own document with a restricted token (policy `{{runtimeTokenPolicy}}`, period {{runtimeTokenPeriod}}). Keep this credential restricted to the services that own it.

```ts
const res = await fetch(
  `${VAULT_ADDR}/v1/{{kvMount}}/data/${VAULT_PROJECT}/${VAULT_CONFIG}`,
  { headers: { 'X-Vault-Token': VAULT_TOKEN } }
);
if (!res.ok) throw new Error(`vault ${res.status}`); // 503 = sealed → retry with backoff
const secrets = (await res.json()).data.data as Record<string, string>;
```

Honor `Retry-After` on 429 and cache the result for the process lifetime.

---

## 2. PostgreSQL

The central database root manages isolated application branches, roles and credentials. Applications own their schemas and migrations. Never issue this repository’s `{{databaseSecret}}` to another project. Both Vault configurations receive the same connection from the foundation root. Treat the connection string as opaque and keep it out of logs, arguments, artifacts and caches.

- Protect the OpenBao storage connection (`{{platformDatabaseSecret}}`), the `secret_store` schema and the provider’s administration credentials. Keep the relay schemas and historical application schemas intact.
- Before moving any data, confirm the owner, source and destination. Back up the database, restore to an isolated instance and compare schema definitions, row counts and content. Keep the original while ownership or recovery is unresolved.
- Use disposable databases for tests. Never run application migrations against these cloud credentials.

Run `{{script:health}} --only storage` to check that OpenBao is unsealed on PostgreSQL and probe any database connections declared by services. The bucket checks list at most one object per bucket. This verifies connectivity only. Check backups separately.

---

## 3. Object store (Cloudflare R2, S3-compatible)

The central recovery root manages separate release buckets with bucket-scoped credentials. Preserve the existing buckets below for infrastructure services and historical recovery. A prefix provides no access control.

{{block:buckets}}

### Existing storage inputs for verification

{{block:s3Env}}

1. Check the Vault configuration, bucket and endpoint before reading. Use SigV4 with path-style addressing. Keep both the source and backup private.
2. Follow every continuation token when listing objects. Record keys, sizes and checksums in a protected manifest. Keep any prefix with uncertain ownership in place.
3. Compare the decrypted backup against the manifest by object count, key, size and content hash. Record any missing or changed objects. A matching count alone cannot establish recovery.
4. Leave the original objects and access policies intact until the owner verifies recovery and approves disposition. Never grant an application these credentials.

---

## 4. Hosting

The Railway project `{{railwayProject}}` in `{{railwayRegion}}` hosts this repository’s own infrastructure. Applications supply a provider-neutral `hosting.json`, a Dockerfile or tested edge build, and a thin caller of {{path:.github/workflows/hosting.yml}}. This repository owns image publication, the hosting providers, release policy and readiness checks. Each project keeps its own credentials and encrypted state. Use {{path:packages/infra/tofu/hosting/README.md}} for development, rollback, recovery and first setup. Never add a consumer to the infrastructure inventory. Disabled projects may validate only. For existing edge services follow {{path:packages/infra/tofu/hosting/edge/README.md}}. Use `HOSTING_EDGE_MANIFEST=/absolute/path/to/hosting.json bun run health --only edge` for public HTTPS and gateway certificates.

The [legacy workflow](https://github.com/{{infraRepo}}/blob/main/{{appWorkflow}}) validates historical manifests. Legacy deployments are frozen. An explicit manual retirement from the repository’s default branch ({{appDefaultBranches}}) requires a complete list of services. Verify backups of the encrypted state in `{{appStateBucket}}` and any persistent data first. The retirement plan may remove hosting and routing only. Preserve remaining allocations and documents until their owners verify recovery. See {{path:packages/infra/app/README.md}}.

### Platform services

These are `{{infraRepo}}`'s own services, deployed by its own Deploy workflow. They are not templates for applications:

{{block:services}}

---

## 5. Auth relay (Google sign-in)

**Registration is frozen.** Projects must use their own identity provider. Do not issue new grants, register clients or expand existing callback lists. Preserve existing registrations, grant history and account mappings during migration.

The configured relay at `{{authProductionOrigin}}` has status `{{authStatus}}`. Its issuer is `{{authProductionIssuer}}`. Check the issuer against `{{authProductionIssuer}}/.well-known/openid-configuration`. Successful discovery alone does not verify Google sign-in, browser compatibility or failover.

### Recovery checks

- Compare the existing client ID, issuer, exact callbacks, expiry, revision and owner with the approved record. Never accept wildcard redirects. Preserve identities by issuer and subject. Never link accounts by email alone.
- Use the existing authorized operator session or the scoped client’s read-only `GET /agent/v1/clients` request. An agent sees only its grant. Check pending changes against the committed record before taking action. Keep registration credentials out of URLs, logs, browser code and application environments.
- Keep the complete `auth_agent_credentials` map in `TOFU_VAULT_INPUTS`. Verify the public fingerprint, repository and subject bindings without exposing the token. Revoking a grant, revoking a client and ending an application session are separate operations.
- Back up and restore the console and identity provider schemas together in isolation. Verify account ownership and callback behavior before any issuer change. If validation fails, deny the sign-in.

See {{path:packages/auth-relay/README.md}}, {{path:packages/auth-relay/operations.md}} and {{path:packages/auth-relay/acceptance.md}} for recovery procedures and outstanding live checks.

---

## 6. Observability (logs, traces, metrics)

This repository’s services use the Grafana Cloud stack defined in {{path:packages/infra/tofu/foundation/observability.tf}}. The foundation root manages the write-only ingest credential and the read-only service account. The Vault root delivers their values. Other projects must use independent ingest credentials or disable telemetry.

Inventory sets `observability.live` to `{{observabilityLive}}`. When disabled, the keys below are absent and exporters stay off. Report a skipped probe as skipped.

### Vault keys (both `dev` and `prd`)

| Key | Purpose |
| --- | --- |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | OTLP/HTTP base URL. Signals go to `/v1/logs`, `/v1/traces`, `/v1/metrics` |
| `OTEL_EXPORTER_OTLP_HEADERS` | `Authorization=Basic%20…`, the write-only ingest credential. Treat it as a secret |
| `OTEL_RESOURCE_ATTRIBUTES` | `deployment.environment.name=production` in `prd`, `development` in `dev` |
| `GRAFANA_URL` | Grafana instance URL, for querying |
| `GRAFANA_SERVICE_ACCOUNT_TOKEN` | Read-only (`Viewer`) token for agents and the Grafana MCP server |

The ingest credential cannot read data and the agent token cannot write it. Manage token changes with the owning OpenTofu root.

### Instrumenting infrastructure services

- `@pkgs/logger` redacts and exports OTLP logs. Use `traceId` and `X-Request-ID` to correlate requests. Call `await flushLogs()` during graceful shutdown. See {{path:packages/logger/README.md}}.
- Keep exporters off when the endpoint is missing. Set `OTEL_SDK_DISABLED=true` to disable export for a run.
- Set `service.name` to the inventory service ID. Keep labels low-cardinality and exclude personal data, request bodies, tokens and SQL parameters from logs.

### Query it (agents)

Read `GRAFANA_URL` and `GRAFANA_SERVICE_ACCOUNT_TOKEN` from Vault (`personal infra-vault run --config prd -- …`). Then use either option:

- **Grafana MCP server** (preferred). Configure the official `mcp-grafana` server with env `GRAFANA_URL` and `GRAFANA_SERVICE_ACCOUNT_TOKEN`. It exposes LogQL, PromQL and TraceQL queries, data-source listing and dashboards as tools. Installing the binary is local machine setup ({{localGuideUrl}}).
- **HTTP API.** List data sources, then query through the data-source proxy:

```bash
curl -sH "Authorization: Bearer $GRAFANA_SERVICE_ACCOUNT_TOKEN" "$GRAFANA_URL/api/datasources" | jq '.[] | {uid, type}'
curl -sG -H "Authorization: Bearer $GRAFANA_SERVICE_ACCOUNT_TOKEN" \
  "$GRAFANA_URL/api/datasources/proxy/uid/<loki-uid>/loki/api/v1/query_range" \
  --data-urlencode 'query={service_name="<service id>"} | json | level="error"' \
  --data-urlencode "start=$(date -u -d '-1 hour' +%s)000000000"
```

Useful LogQL: `{service_name="<id>"} |= "<X-Request-ID>"` finds one request across services; `{deployment_environment_name="production"} | json | level="error"` lists recent errors everywhere. Traces are in the Tempo data source (`{resource.service.name="<id>"}` in TraceQL). `bun run health --only observability` verifies the whole path read-only.

### Uptime and alerts (synthetic monitoring)

When `observability.synthetic_monitoring.enabled` is on, the foundation root installs Grafana Synthetic Monitoring and creates one HTTP check per public service: the same health URL `bun run health-check --all-public` probes (`https://<hostname><health_path>`), from the probes listed in inventory, every 15 minutes (about 70k executions a month, inside the free plan). Each check alerts after repeated failures and when its TLS certificate is close to expiry, through the stack's default notification policy (the Grafana Cloud account owner's email). A new public service gets its check on the next Deploy; nothing is added by hand. Results are in the Synthetic Monitoring app and its data source (`probe_success{job="<service id>"}`).

### Operator setup for this repository

If restoring this repository’s monitoring, first verify whether the organization credential is already available. Preserve existing credentials and import any existing stack before applying changes.

1. The existing **organization** policy needs `stacks:read`, `stacks:write`, `accesspolicies:read`, `accesspolicies:write`, `accesspolicies:delete` and `stack-service-accounts:write`. If operator access is missing, stop before provisioning.
2. Run `bun run observability:bootstrap` (hidden prompt, `GRAFANA_CLOUD_ACCESS_POLICY_TOKEN` or `--token-file`; `--yes` applies without asking, `--dry-run` previews). It checks the token's scopes, records the stack to adopt (the sign-up stack, or the inventory slug when the organization has none, which OpenTofu then creates) with its real region in inventory `observability.stack`, stores the token in Vault `prd` and the `GRAFANA_CLOUD_ACCESS_POLICY_TOKEN` Actions secret through reviewed OpenTofu plans, sets `observability.live` and regenerates these guides.
3. Open a PR with that change. On merge, Deploy applies foundation (stack, ingest and agent tokens, synthetic monitoring), then vault (writes the keys above), then services (injects them). Verify with `bun run health --only observability`.

---

## Troubleshooting

| Symptom                                        | Meaning / fix                                                                                                                  |
| ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| `personal infra-vault run`: `No value found at {{kvMount}}/…` | KV empty, or wrong project/config in `.vault.yaml` — tell the human                                                            |
| `personal infra-vault run`: permission denied / 403           | Token expired — the human runs `vault login …`                                                                                 |
| Vault HTTP 503                                 | Sealed (restart in progress) — wait and retry; the human can run `gh workflow run deploy.yml -R {{infraRepo}} -f action=unseal` |
| OIDC: audience error                           | Missing `jwtGithubAudience: {{vaultAddr}}`                                                                                     |
| OIDC role or bound claim error | Verify the infrastructure repository and ref against §1. Application jobs must use their own credentials. |
| R2: `SignatureDoesNotMatch`                    | Wrong secret key, region ≠ `auto`, or virtual-host addressing — use path-style                                                 |
| R2: `NoSuchBucket`                             | `S3_BUCKET` does not match the config's bucket                                                                                 |
| Deploy: `id-token` / permissions error         | The calling workflow must grant `contents: read` and `id-token: write` for a manual retirement                                       |
| Legacy hosting is frozen | Call the shared hosting workflow with isolated project state (§4). |

---

## Maintaining this file (agents working inside `{{infraRepo}}`)

`llms-cloud.txt` is generated — never edit it by hand. Prose lives in {{path:scripts/llms-cloud.template.md}}; the generator rejects local-development content here (see `BOUNDARY` in {{path:scripts/llms-txt.ts}}); values and tables come from {{path:packages/infra/tofu/modules/inventory/inventory.tf.json}}, {{path:packages/infra/tofu/vault/applications.tf}} and {{path:scripts/secret-integrations.ts}} via {{path:scripts/llms-txt.ts}}. Run `{{script:llms:sync}}` after changing any of them; `{{script:check:llms}}` (part of `bun run check`) fails CI on drift, on a dangling file reference, or on an unknown `bun run` script.
