# {{infraRepo}} — CLOUD app infrastructure guide

> **Scope: cloud-hosted application infrastructure only.** Use this guide for the OpenTofu-managed resources that apps use: Vault (OpenBao) secrets, PostgreSQL, the Cloudflare R2 object store, Railway hosting with prebuilt GHCR images, DNS/TLS on `*.{{zone}}`, GitHub OIDC for CI, and Google sign-in through the auth relay. Values are generated from `packages/infra/tofu/modules/inventory/inventory.tf.json`, the application hosting contract (`packages/infra/app/README.md`), the Vault roots and the Vault secret registry; CI fails whenever this file drifts from them.

**This guide never covers developer machines.** Toolchains (mise), workstation config, Docker engine setup, Turborepo caching and disposable test databases are **local development infrastructure** → {{localGuideUrl}}. If your task is about any of those, stop and use that guide instead. Do not mix the two.

Canonical deployed URL: {{cloudGuideUrl}} · Index of both guides: {{siteGuideUrl}} · Source snapshot (current `main`): {{cloudRawUrl}}

## Cloud vs local: the boundary

| Question | Cloud (this guide) | Local (the other guide) |
| --- | --- | --- |
| Where does it run? | Railway (apps and Vault), Cloudflare (DNS, R2), managed PostgreSQL, GHCR, GitHub Actions | A developer's computer |
| Who owns it? | OpenTofu in `{{infraRepo}}`, changed only by a reviewed PR from a GitHub issue | mise (`mise.toml`), `packages/workstation` |
| How is it changed? | Never by you directly: open a GitHub issue | The documented local commands |

Traps:

- **`dev` does not mean local.** The Vault `dev` config, the `dev` R2 bucket, the `dev` `DATABASE_URL` and the nonproduction auth relay are **cloud** resources. They are the non-production cloud environment. A process on your laptop reaching them is still using cloud infrastructure, and everything in this guide applies.
- **"Local" commands in this guide are clients of the cloud.** `personal infra-vault run`, `psql "$DATABASE_URL"` and `docker run` for an image smoke test run on your machine, but they only read cloud secrets or test a container bound for the cloud. They never set up or change your machine.
- **A fleet machine is not a hosting target.** Never deploy an app to a developer machine or fleet node, and never configure a machine through OpenTofu.

## Communicating with `{{infraRepo}}`: GitHub issues

**GitHub issues are the only channel between other projects and this one.** Hosting needs none: your repository hosts itself (§4). If your project needs `{{infraRepo}}` to change shared infrastructure for it — a portfolio listing, a shared key, a database or schema, an object-store prefix, an auth-relay grant, a policy or access change, or a fix to something here — open an issue on `{{infraRepo}}`. Do not message the owner out of band, edit another repo's files, or work around the platform with a dashboard, an admin API or your own provisioning. The agent working in `{{infraRepo}}` reads the issue, makes the OpenTofu change in a PR that closes it, and reports back **in the same issue**.

| Need | Issue title prefix | Guide |
| --- | --- | --- |
| List a project on the portfolio | `[portfolio] <id> — <summary>` | §4 |
| A new shared platform value | `[secrets] <id> — <summary>` | §1 |
| Database / schema allocation, extension, `dev`+`prd` scope | `[database] <id> — <summary>` | §2 |
| Object-store bucket, prefix or credential change | `[storage] <id> — <summary>` | §3 |
| Auth-relay agent grant or operator onboarding | `[auth] <id> — <summary>` | §5 |
| Anything else, or a bug / stale statement in this guide | `[infra] <id> — <summary>` | below |

Rules for every issue:

1. **Search first**: `gh issue list -R {{infraRepo}} --state all --search "[<prefix>] <id> in:title"`. Comment on or update the existing issue instead of opening a duplicate.
2. **One issue per request**, titled with the prefix above. State the requesting repo (`owner/name`), the app id, which of `dev` / `prd` you need, and the exact end state you expect. Write `none` / `n/a` rather than leaving a field out. For a request without its own template, include: Context, Request, Why, Acceptance (how you will verify it), and Links.
3. **Never put secret values in an issue** — it is public. List secret _names_ and where the human will write the values (Vault), and ask the human to rotate anything that leaks.
4. **Open it with `gh`**: `gh issue create -R {{infraRepo}} --label enhancement --title "[<prefix>] <id> — <summary>" --body-file /tmp/request.md` (use `--label bug` for something broken). If `gh` is unauthenticated or the human lacks access, hand the human the filled-in body and the command.
5. **Give the human the issue URL**, then keep going with unrelated work. The infra agent answers in issue comments (questions, the live URL, the Vault path to fill in, the PR number). Re-read the issue (`gh issue view <n> -R {{infraRepo}} --comments`) before you continue the dependent work, and only treat the request as done when the issue is closed or the infra agent says so.
6. **Answer questions in the issue**, not elsewhere, so the history stays attached to the request.
7. **In the other direction**, when `{{infraRepo}}` needs something from your project (a bad health path, a deprecated contract), it opens an issue on _your_ repo. Watch for those and answer them in the same issue.

## Ground rules

- **Never invent, print, log, or commit secret values.** If an optional secret is missing or invalid, report its key and source, skip only its dependent integration or skill check, and continue unrelated work. Required credentials for an active deployment fail that deployment; never claim a skipped check passed.
- **This guide never installs tools or configures a machine.** A missing CLI (`vault`, `docker`, `gh`, `psql`) is a local-development concern: report it and point to {{localGuideUrl}}.
- **Shared infrastructure changes belong in `{{infraRepo}}` through OpenTofu** (deployments, secrets, policies, hosting, databases and buckets). **To get one, raise a GitHub issue on `{{infraRepo}}`** (see the section above) — never apply it yourself. A scoped auth-relay registration is an authorized runtime operation: agents may use §5 to manage their own application clients without an infrastructure deployment. Never use provider dashboards or administration APIs.
- `@pkgs/*` packages in `{{infraRepo}}` are **private workspace packages** — they cannot be installed elsewhere. Use the plain HTTP / S3 / env-var contracts below.
- Keep the app **twelve-factor**: configuration and secrets come from env vars at runtime, never from files baked into the image or the repo.

## Integration checklist

1. Needs secrets (API keys, database URLs)? → [1. Vault](#1-vault-secrets). Every other section depends on it.
2. Needs relational data? → [2. PostgreSQL](#2-postgresql). Use only the `DATABASE_URL` contract; the platform database credentials are not an app interface.
3. Stores files / blobs? → [3. Object store](#3-object-store-cloudflare-r2-s3-compatible).
4. Should be publicly hosted at `*.{{zone}}`? → [4. Hosting](#4-hosting-your-repository-hosts-itself). The project must be Dockerized; it hosts itself with its own `hosting.json` and the reusable app workflow, without any change in `{{infraRepo}}`.
5. Needs Google sign-in? → [5. Auth relay](#5-auth-relay-google-sign-in). Use public OIDC settings; register with a scoped Vault credential, never Google or relay administrator credentials.
6. Needs logs, traces or metrics? → [6. Observability](#6-observability-logs-traces-metrics). Send standard OpenTelemetry to the shared stack; agents query it with a read-only token.

## Resources at a glance

{{block:resources}}

All consumer credentials live in Vault. Each application repository reads only its own `{{kvMount}}/{{appProject}}/<config>` documents and the shared `{{kvMount}}/platform/<config>` values. Auth agent credentials use isolated `{{kvMount}}/auth-relay-agents/<credential-id>/<config>` documents, outside the platform's own document and its CI read policy. Vault supplies application secrets; application users authenticate through the shared Google-to-OIDC relay, never through Vault.

This is a consumer guide, not an inventory dump. State backends, provider credentials, the OpenBao storage database, administrative tunnels, and control-plane tokens are intentionally excluded from consumer instructions. They remain OpenTofu-owned and must never be reused by an application.

All 14 domain registrations remain at Squarespace; registrar/DNS consolidation is cancelled. Existing Cloudflare DNS for `chrisvouga.dev`, `gamezilla.app`, `moviefinder.app` and `normalizer.app` is preserved. `bun domains inventory` and `bun domains discover` are read-only. Consumers must not transfer registrations or change shared nameservers. Cancellation evidence is documented in {{path:packages/infra/docs/domain-migration.md}}.

---

## 1. Vault (secrets)

**Coordinates**

| Thing   | Value                                                                                    |
| ------- | ---------------------------------------------------------------------------------------- |
| Address | `{{vaultAddr}}` (OpenBao; Vault-compatible API + CLI)                                    |
| Engine  | KV v2 mounted at `{{kvMount}}/`                                                          |
| Path    | `{{kvMount}}/<project>/<config>` (HTTP API: `{{kvMount}}/data/<project>/<config>`)       |
| Project | `{{appProject}}` — your repository's own documents; `platform` holds the shared values; `{{kvProject}}` is the platform's own and not an application interface |
| Configs | {{kvConfigs}} — `dev` = non-production cloud environment (local processes, CI tests, previews), `prd` = production (same key names in both) |

Each KV field becomes one env var. Every config must carry the **same key names** (values may differ). Your repository's documents need no change in `{{infraRepo}}`: a human writes them with an operator login (§4 Step 3). The shared platform values are {{platformKeys}}; to propose another shared value, open a `[secrets]` issue on `{{infraRepo}}` listing the key names, which configs need them and why (names only, never values).

### The platform's own keys

The platform's own document `{{kvMount}}/{{kvProject}}/<config>` carries these keys; applications receive only the shared values above through `platform`. Adding a key here means a human updates the OpenTofu vault root secrets input **and** adds its name to `vault.kv_keys` in the OpenTofu inventory.

{{block:kvKeys}}

### From a developer machine — `personal infra-vault run` (reads cloud Vault)

This reads the **cloud** Vault from a laptop; it does not create anything local. The `personal` CLI and the `vault`/`bao` and `jq` CLIs come from local machine setup ({{localGuideUrl}}). The human logs in once per machine:

```bash
vault login --method=userpass username={{adminUser}}
```

In your project, commit a `.vault.yaml` (coordinates only, no secrets — safe to commit) naming your repository's own project. `personal infra-vault setup --project {{appProject}} --config dev` writes it; `personal infra-vault run` also injects `{{kvMount}}/platform/<config>`:

```yaml
{{block:vaultYaml}}
```

Then wrap commands:

```bash
personal infra-vault run -- bun run dev                  # injects every field as env vars
personal infra-vault run --config prd -- <cmd>           # override config
personal infra-vault run --dry-run -- <cmd>              # list injected var names only
vault kv get {{kvMount}}/{{appProject}}/dev               # inspect (human only)
vault kv patch -mount={{kvMount}} {{appProject}}/dev NAME=-   # write a value (human only)
```

Put `personal infra-vault run -- …` inside `package.json` scripts rather than asking developers to export variables. List the needed env var **names** (never values) in `.env.example`, and gitignore `.env*` except `.env.example`.

### CI (GitHub Actions) — OIDC, no stored token

A repository's workflows mint a short-lived Vault token via GitHub OIDC that reads only that repository's own documents. Never add a `VAULT_TOKEN` repository secret for CI.

```yaml
{{block:oidcExample}}
```

- JWT auth at `{{jwtPath}}/`. Role `{{appCiRole}}` (any job) reads `{{kvMount}}/platform/dev` and `{{kvMount}}/{{appProject}}/dev`. Role `{{appReleaseRole}}` (jobs on the default branch, {{appDefaultBranches}}) reads `{{kvMount}}/platform/{dev,prd}` and `{{kvMount}}/{{appProject}}/*`. The repository claim decides `<owner>/<repo>`; no role reads another repository's documents.
- Role `{{jwtRole}}` (policy `{{jwtPolicy}}`, TTL {{jwtTtl}}) reads the platform's own {{ciReadPaths}} and accepts only `{{infraRepo}}`. {{jwtRefBinding}} Never substitute a stored `VAULT_TOKEN` for OIDC.
- Vault restarts **sealed** and auto-unseals on deploy. If calls return 503, poll `GET {{vaultAddr}}/v1/sys/health?standbyok=true` until 200 before failing — {{path:.github/actions/vault-secrets/action.yml}} is a wait + retry pattern to copy.
- A repository outside `{{githubOrg}}` needs a change to {{path:packages/infra/tofu/vault/applications.tf}} — tell the human.

### App runtime — read token + HTTP

**Hosted applications never read Vault at runtime** — they declare `secrets` and `platform` in `hosting.json` (§4) and receive plain env vars. The platform's own services that load secrets at boot use a long-lived read-only token supplied as `VAULT_TOKEN` (policy `{{runtimeTokenPolicy}}`, period {{runtimeTokenPeriod}}; the human mints it) with `VAULT_ADDR={{vaultAddr}}`, `VAULT_PROJECT={{kvProject}}`, `VAULT_CONFIG=prd` as plain env. That token is not an application interface; a runtime hosted elsewhere that needs one opens a `[secrets]` issue.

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

The application database contract is the shared platform value `{{databaseSecret}}` in Vault `{{kvMount}}/platform/{dev,prd}`. Treat the entire connection string as opaque: pass it unchanged to a PostgreSQL driver, do not parse or reconstruct it, and never print it. The URL selects the environment; do not hardcode a hostname, database, role, password, TLS mode, or provider.

### Boundaries

- `{{databaseSecret}}` is the only application-facing PostgreSQL credential. `{{platformDatabaseSecret}}`, `PLANETSCALE_SERVICE_TOKEN_ID`, `PLANETSCALE_SERVICE_TOKEN`, and the `secret_store` schema belong to the OpenBao control plane. Never read, request, inject, migrate, inspect, or reuse them from an application.
- Do not create a database, branch, role, extension, replica, or provider project from another repo. Those are infrastructure resources and must be declared in `{{infraRepo}}` with OpenTofu. Application repositories own their allocated schemas and table migrations; the platform does not reconcile their application DDL.
- Each application uses a schema of its own, named after its repository, and its migrations create and evolve only that schema. An extension, a separate database or a replication role beyond the `database` field of `hosting.json` needs a `[database]` issue on `{{infraRepo}}` naming the schema, extensions and whether both `dev` and `prd` are required. Possession of the shared credential is not authorization to use another application's tables.
- Keep dev and production separate by loading the matching Vault config. Never copy production data into dev or point a local process at `prd` unless the human explicitly requests it.
- Use parameterized queries. Put schema changes in deterministic, committed migrations and make the deploy strategy explicit. Never perform destructive or irreversible migrations automatically; use expand/migrate/contract changes and a reviewed backup/rollback plan.
- Configure a small bounded connection pool, release clients in `finally`, set query/statement timeouts, retry only transient connection failures with bounded backoff, and make write retries idempotent. Do not retry constraint errors or arbitrary transactions.

### Connecting from a developer machine (cloud `dev` database)

The `dev` `DATABASE_URL` points at the **cloud** non-production database, not a database on your machine. Load it through the same `.vault.yaml` contract as §1:

```bash
personal infra-vault run -- sh -c 'psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "select 1"'
personal infra-vault run -- bun run dev
personal infra-vault run -- bun run db:migrate       # only after the app's schema is allocated
```

The quoting in the `psql` example is intentional: the child shell expands `DATABASE_URL` after `personal infra-vault run` injects it. A command such as `personal infra-vault run -- psql "$DATABASE_URL"` expands too early and usually passes an empty value.

Minimal Node/Bun shape (use the project's existing PostgreSQL library if it has one):

```ts
import { Pool } from 'pg';

const connectionString = process.env.DATABASE_URL;
if (!connectionString) throw new Error('DATABASE_URL is required');

export const db = new Pool({
  connectionString, // preserve provider-required TLS/query parameters
  max: 5,
  connectionTimeoutMillis: 10_000,
  statement_timeout: 30_000,
});
```

Do not add an unconditional custom `ssl` object: many clients let it override TLS parameters already encoded in the managed URL.

### CI and hosted runtime

- **CI:** request `{{databaseSecret}}` from `{{kvMount}}/platform/dev` with the GitHub OIDC Vault step from §1 (role `{{appCiRole}}`). Expose it only to the migration/test step that needs it; do not write it to `$GITHUB_ENV`, artifacts, caches, summaries, or logs.
- **Hosted runtime:** list `"platform": ["{{databaseSecret}}"]` for the service in `hosting.json`. The deployment copies the `prd` value into Railway. The app does not fetch Vault directly.
- **Tests:** must not mutate the shared cloud `dev` database unless the human explicitly requests an integration test and the app has an isolated schema. Unit and repository tests use a disposable PostgreSQL container on the developer machine or CI runner; that is local infrastructure ({{localGuideUrl}}), never a cloud resource.
- **Health checks:** do not make the public liveness path depend on a database query. Check database readiness separately at boot or through a diagnostic endpoint; transient database trouble must not create a restart loop.

Verify without exposing connection details:

```bash
personal infra-vault run -- sh -c 'psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -Atqc "select 1" | grep -qx 1'
```

---

## 3. Object store (Cloudflare R2, S3-compatible)

Shared buckets, one per Vault config; apps partition them by key prefix.

{{block:buckets}}

**Env vars** (shared platform values in Vault `{{kvMount}}/platform/{dev,prd}`; list them under `platform` in `hosting.json`):

{{block:s3Env}}

**Rules**

- **Prefix every key with your app id**: `<app-id>/…` (e.g. `my-app/posters/123.webp`). Never write, list, or delete outside your prefix — other apps share the bucket. Make the prefix a single constant at the composition root.
- The current credentials can reach a shared bucket; the prefix is an isolation contract, not an IAM boundary. Validate every caller-supplied key after normalization, reject `..`, leading `/`, empty segments and backslashes, and never accept a complete object key directly from an HTTP request.
- Read the bucket from `S3_BUCKET`; never hardcode bucket names. dev vs prd is selected purely by the Vault config you run with.
- Use path-style addressing: `${S3_ENDPOINT}/${S3_BUCKET}/${key}`.
- Buckets are private. Serve objects through your app (or presigned URLs), never public bucket URLs.
- Store the authoritative MIME type and size as object metadata; do not trust a download filename or user-provided `Content-Type`. Stream large bodies instead of buffering them, place explicit size limits on uploads, and use multipart upload only when the chosen SDK can abort failed uploads.
- Treat `PUT` of the same key as replacement. Generate immutable/versioned keys when overwrites would break caches, and delete only keys that your app recorded as owned. R2 listing is paginated; follow continuation tokens until complete.
- Do not create buckets or R2 tokens; provisioning lives in `{{infraRepo}}` (`{{script:infra}} apply`).

**Clients**

```ts
// Workers / Bun / Node — tiny, fetch-based (what {{infraRepo}} uses)
import { AwsClient } from 'aws4fetch';
const s3 = new AwsClient({
  accessKeyId: env.S3_ACCESS_KEY_ID,
  secretAccessKey: env.S3_SECRET_ACCESS_KEY,
  region: env.S3_REGION, // "auto"
  service: 's3',
});
const base = `${env.S3_ENDPOINT.replace(/\/$/, '')}/${env.S3_BUCKET}`;
const key = `myapp/${id}`;
const objectUrl = `${base}/${key.split('/').map(encodeURIComponent).join('/')}`;
await s3.fetch(objectUrl, {
  method: 'PUT',
  body: bytes,
  headers: { 'content-type': type },
});
const res = await s3.fetch(objectUrl); // 404 → missing
```

```ts
// @aws-sdk/client-s3
new S3Client({
  endpoint: process.env.S3_ENDPOINT,
  region: process.env.S3_REGION,
  forcePathStyle: true,
  credentials: {
    accessKeyId: process.env.S3_ACCESS_KEY_ID!,
    secretAccessKey: process.env.S3_SECRET_ACCESS_KEY!,
  },
});
```

Any other S3 SDK works with the same five values + path-style. AWS CLI: `aws s3 ls s3://$S3_BUCKET/myapp/ --endpoint-url $S3_ENDPOINT` (with `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` set from the `S3_*` vars).

Recommended shape: hide the SDK behind a small interface — `get(key) → {body, contentType, size} | null`, `put(key, bytes, contentType)` (idempotent), `head(key) → boolean`, `delete(key)` (no-op if missing), `withPrefix(prefix)` — plus an in-memory implementation for tests.

---

## 4. Hosting (your repository hosts itself)

`{{infraRepo}}` names no application. A repository hosts itself on Railway (project `{{railwayProject}}`, region `{{railwayRegion}}`) behind hostnames in a platform zone, with TLS and DNS managed by OpenTofu, by keeping two files of its own: `hosting.json` and a workflow that calls the reusable {{path:.github/workflows/app.yml}}. Nothing in `{{infraRepo}}` changes when an application is added, changed or retired, so hosting needs no issue and no pull request here. The contract is {{path:packages/infra/app/README.md}}; this section summarizes it. **Railway never builds your code**: the workflow builds a prebuilt image and OpenTofu deploys that exact image.

### Contract your project must meet

- **Dockerized.** A `Dockerfile` (multi-stage; build tools in the build stage, minimal runtime stage) that builds with plain `docker build -f <dockerfile> <context>` — no build args or secrets required. It must build for `linux/amd64`.
- **Prebuilt image.** Built and pushed only by the reusable app workflow, as `{{ghcrPattern}}:<git-sha>`. Never enable Railway's GitHub/Nixpacks builds, never run `railway up`, never push images by hand. All images must be public and allow anonymous pulls.
- **One port.** The container listens on `0.0.0.0:<port>` and that port equals `port` in `hosting.json`. Read `PORT` from env (set it through `env`) with the same default in code.
- **Health check.** `GET <health_path>` (default `/`) returns 2xx within seconds of boot, without auth and without depending on third-party services. Every deployment probes it publicly.
- **Config from env only.** Runtime secrets arrive as env vars from your repository's own Vault document (`secrets`) and the shared platform values (`platform`). Nothing secret in the image, repo, or Dockerfile; no `.env` files read in production. Fail fast at boot with a clear message naming any missing var.
- **Stateless.** Containers can be replaced at any time: no local disk state (use Postgres via `DATABASE_URL` or the object store) unless you declare a single-replica `railway.volume`; logs to stdout/stderr; handle `SIGTERM` gracefully.
- **Small and reproducible.** Pin base images (e.g. `node:22-bookworm-slim`, `oven/bun:1.3`, `nginx:alpine`), commit a lockfile and install with it frozen, and add a `.dockerignore` (`node_modules`, `.git`, `.env*`, build output).

Minimal Dockerfiles to start from:

```dockerfile
# Static site (Vite/Astro/etc.) served by nginx on port 80
FROM node:22-bookworm-slim AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginx:alpine
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 80
```

```dockerfile
# Bun HTTP server on $PORT (default 8080)
FROM oven/bun:1.3 AS build
WORKDIR /app
COPY package.json bun.lock ./
RUN bun install --frozen-lockfile --production
COPY . .

FROM oven/bun:1.3-slim
WORKDIR /app
ENV NODE_ENV=production PORT=8080
COPY --from=build /app /app
USER bun
EXPOSE 8080
CMD ["bun", "run", "src/server.ts"]
```

Smoke-test the image on your machine before wiring CI (this tests the container bound for the cloud; it is not local hosting): `docker build -t app . && docker run --rm -p 8080:8080 -e PORT=8080 app`, then `curl -fsS localhost:8080<health_path>`.

### Step 1 — `hosting.json` (in your repository)

```json
{{block:appManifest}}
```

Its schema is <https://raw.githubusercontent.com/{{infraRepo}}/main/packages/infra/app/hosting.schema.json>: keep the `$schema` line for editor checking; every deployment validates the manifest against it.

Each key of `services` is the Railway service name and the image name (`{{ghcrPattern}}`). Fields:

{{block:appFields}}

Shared platform values (`platform`): {{platformKeys}}. Use a PostgreSQL schema and an object-store key prefix of your own.

### Step 2 — the deployment workflow (in your repository)

```yaml
{{block:appWorkflowCall}}
```

### Step 3 — secrets

Your repository owns `{{kvMount}}/{{appProject}}/prd` (production) and `{{kvMount}}/{{appProject}}/dev` (development), keyed by its GitHub `owner/repo`. A human writes them with an operator Vault login, for example `vault kv patch -mount={{kvMount}} {{appProject}}/prd NAME=-`. The platform never writes or reads them except to inject the names you declare in `secrets`. Shared values come from `{{kvMount}}/platform/{dev,prd}`, which the platform publishes.

### What happens on every run

1. On the default branch ({{appDefaultBranches}}), the workflow builds every `build` service at the commit and pushes `{{ghcrPattern}}:<sha>`.
2. It plans and applies your repository's own OpenTofu state (`apps/<owner>/<repo>.tfstate` in the `{{appStateBucket}}` bucket): the Railway services, variables, custom domains and DNS records. A plan that would delete or replace anything fails before it applies; removing a service from the manifest is not a deployment.
3. It probes every public health path.

Runs on other branches only check the manifest. Check a deployment with `gh run list --workflow <your deploy workflow> --limit 3`, then `curl -fsS https://<hostname><health_path>`. Never redeploy or edit settings from the Railway dashboard. To retire an application, remove its deployment workflow first, then a human operator deletes its Railway services and DNS records.

### Listing a project on the portfolio

The portfolio at `https://www.{{zone}}` shows a few hand-picked projects. To be listed, open a `[portfolio] <id> — <summary>` issue on `{{infraRepo}}` with the display name, one plain sentence on what it does, the live URL and the public code URL (or `private`).

### Platform services

These are `{{infraRepo}}`'s own services, deployed by its own Deploy workflow. They are not templates for applications:

{{block:services}}

---

## 5. Auth relay (Google sign-in)

**Status: `{{authStatus}}`; live Google, reliability and browser acceptance remain incomplete.** Configured endpoints below do not establish readiness. Check discovery and the [acceptance record](https://github.com/{{infraRepo}}/blob/main/packages/auth-relay/acceptance.md) before relying on the relay. Missing deployment, credentials or approval are blockers; never substitute mock authentication or disable verification.

| Use | Console / agent API origin | OIDC issuer |
| --- | --- | --- |
| Production HTTPS apps | `{{authProductionOrigin}}` | `{{authProductionIssuer}}` |
| Localhost, development, CI, staging, previews | `{{authNonproductionOrigin}}` | `{{authNonproductionIssuer}}` |

### Information and credentials to collect

| Item | Source | Secret? |
| --- | --- | --- |
| Project, environment, instance, exact callbacks, registration expiry | Your app and the operator-approved grant | No |
| Relay origin and issuer | Table above; discovery at `<issuer>/.well-known/openid-configuration` | No |
| Client ID, callback, scopes | Successful registration response / console connection settings | No; safe as runtime configuration |
| `AUTH_RELAY_AGENT_TOKEN` | **Isolated** Vault `{{kvMount}}/auth-relay-agents/<credential-id>/<config>`; obtain the exact credential id/path from platform onboarding | Yes; use only in registration tooling |
| Vault CI role | `auth-relay-agent-<credential-id>`; exact repository + OIDC subject binding | Role name is public; use GitHub OIDC, no static Vault token |
| Session encryption/signing secret, if your framework requires one | A separate application secret in Vault | Yes; never use the registration token as a session secret |

Applications are **public PKCE clients**: there is no consuming OIDC client secret. Never request or copy `GOOGLE_OAUTH_*`, `AUTH_MANAGER_*`, `AUTH_CONSOLE_*`, `AUTH_RELAY_DATABASE_URL`, setup tokens, or platform database/provider credentials. A registration credential does not grant application users access, and a Google sign-in does not make someone a relay operator.

### One-time onboarding (platform operator)

1. Request a credential id, repo and exact GitHub OIDC subject, relay environment, project, approved HTTPS origins, whether changing loopback ports are needed, and expiry. Include this in the hosting request when applicable. Verify repository/deployment/domain ownership; a hostname or Google email alone is not evidence. No wildcard or shared hosting suffix approvals.
2. In `{{infraRepo}}`, add an entry to the **complete** `auth_agent_credentials` input map of the Vault OpenTofu root. Persist it in the existing OpenTofu-owned `TOFU_VAULT_INPUTS` input, preserving all other fields. Example metadata (no credential values):

   ```json
   {
     "my-app-dev": {
       "config": "dev",
       "repository": "owner/my-app",
       "subject": "repo:owner/my-app:ref:refs/heads/main",
       "generation": 1
     }
   }
   ```

   Use a separate id and `config: "prd"` for production. Protected GitHub environments can use an exact `repo:owner/my-app:environment:production` subject instead. An untrusted PR must never receive a production credential. This input controls credential delivery only; application registrations and callback scopes are never OpenTofu inventory entries.
3. Review and apply a saved Vault-root plan through the existing deployment workflow. OpenTofu generates the random credential, writes only its isolated Vault document, and creates a read-only policy/JWT role restricted to that document. Shared `personal/*` CI/runtime tokens cannot read it. If a resource already exists, import it before applying; never replace it to adopt it.
4. Read the **nonsecret** `auth_agent_credentials` OpenTofu output for path, role and SHA-256 fingerprint. In the correct relay console, sign in as an authorized operator, open **Agent access**, and approve that fingerprint with one project, allowed environments, exact owned HTTPS origins, optional nonproduction loopback access and expiry. Paste only the fingerprint, never the token. Application data goes into the relay's isolated PostgreSQL schema. The singleton first-operator setup and Google configuration remain platform-only operations.
5. Supply the integrating agent the credential id/path/role, approved project/scopes/expiry and relay origin. All of these are public metadata. Local agents use an existing authorized Vault login; grant narrowly scoped Vault read access through OpenTofu if needed, never a root/operator token. Runtime app containers never receive the registration credential.

Grant leases last at most seven days outside production and 366 days in production. Registrations cannot outlive the grant. Operators renew grants explicitly. Rotate by incrementing `generation` in the credential input, applying the reviewed plan, and replacing the fingerprint on the **existing** grant. Its id and application ownership remain stable; the old token then fails immediately. Revoke **Agent access** to stop registration operations; revoke application clients separately to stop their new sign-ins. Existing app sessions follow the app's own policy.

### Register from another project

The dependency-free [Bun agent client](https://github.com/{{infraRepo}}/blob/main/packages/auth-relay/agent.ts) can be copied into your project, inspected and pinned to a reviewed commit. No private `@pkgs/*` imports or platform checkout is needed:

```bash
# Download source for review; replace main with a reviewed commit for reproducibility.
curl -fsS https://raw.githubusercontent.com/{{infraRepo}}/main/packages/auth-relay/agent.ts -o auth-relay-agent.ts

# List only the fields that would be injected; no values.
personal infra-vault run --path {{kvMount}}/auth-relay-agents/my-app-dev/dev --dry-run -- bun auth-relay-agent.ts --help

# A fingerprint is public; it can be supplied to the operator without revealing the token.
personal infra-vault run --path {{kvMount}}/auth-relay-agents/my-app-dev/dev -- bun auth-relay-agent.ts fingerprint
personal infra-vault run --path {{kvMount}}/auth-relay-agents/my-app-dev/dev -- bun auth-relay-agent.ts list --origin {{authNonproductionOrigin}}
```

Commit a **public** `auth-registration.json`. The helper defaults to a one-hour lease capped at the grant expiry; optionally set an explicit future `expiresAt` or `--ttl-seconds` within the grant and environment limits:

```json
{
  "name": "My app local",
  "project": "my-app",
  "environment": "localhost",
  "instance": "dev-server-one",
  "callbacks": ["http://localhost:5173/auth/callback"]
}
```

```bash
personal infra-vault run --path {{kvMount}}/auth-relay-agents/my-app-dev/dev -- bun auth-relay-agent.ts register --origin {{authNonproductionOrigin}} --file auth-registration.json
# Teardown: use the public client id from the registration result.
personal infra-vault run --path {{kvMount}}/auth-relay-agents/my-app-dev/dev -- bun auth-relay-agent.ts revoke --origin {{authNonproductionOrigin}} --id app-<UUID>
```

For changing ports, supply `--callback http://localhost:<actual-port>/auth/callback` after the server binds; this overrides the single callback without editing the file. `--ttl-seconds 3600` requests a fresh one-hour lease capped at grant expiry.

The helper looks up the immutable `(project, environment, instance)`, reuses its client id and supplies its current revision. Re-running updates/renews that client, including an exact port change, without a Google change or deployment. Give each simultaneous server/preview a different instance. Choose the actual bound port before registering; do not advertise readiness until registration succeeds. Preview teardown revokes its client; expiry remains a fallback when teardown fails. A separately approved loopback grant permits changing explicit ports, never wildcard redirect URIs.

Only clients created under this grant can be listed, updated or revoked by its credential. An operator-created client or another grant's client cannot be adopted by guessing its id/project. For an identity collision, ask an operator to resolve ownership; do not generate new ids repeatedly. Writes use revision checks. On a timeout or conflict, list again and reconcile the saved state before retrying; no request is automatically retried. New-client provider failures retain a pending identity for recovery.

### CI registration without a static Vault token

Use the credential's dedicated role, **not** the shared application role from §1. Adapt the subject-bound job/ref/environment to the approved onboarding metadata:

```yaml
permissions:
  contents: read
  id-token: write
steps:
  # Checkout and install the project's pinned Bun runtime first.
  - uses: hashicorp/vault-action@v4
    id: relay-credential
    with:
      url: {{vaultAddr}}
      method: jwt
      path: {{jwtPath}}
      role: auth-relay-agent-my-app-dev
      jwtGithubAudience: {{vaultAddr}}
      exportEnv: false
      secrets: |
        {{kvMount}}/data/auth-relay-agents/my-app-dev/dev AUTH_RELAY_AGENT_TOKEN | AUTH_RELAY_AGENT_TOKEN
  - run: bun auth-relay-agent.ts register --origin {{authNonproductionOrigin}} --file auth-registration.json
    env:
      AUTH_RELAY_AGENT_TOKEN: ${{ steps.relay-credential.outputs.AUTH_RELAY_AGENT_TOKEN }}
```

Do not echo credentials, enable shell tracing, write them to `.env`, arguments, `$GITHUB_ENV`, job summaries, artifacts or caches. Inject them only into the registration step. Keep the production credential out of fork/PR jobs and browser code.

### Plain HTTP contract (any language)

Use HTTPS with `Authorization: Bearer <Vault-injected AUTH_RELAY_AGENT_TOKEN>` and `Content-Type: application/json`. No cookies, browser Origin, redirect following or CORS. Keep the credential in process memory; never send it in the URL. Paths are relative to the selected relay origin:

| Method / path | Contract |
| --- | --- |
| `GET /agent/v1/clients` | Returns `issuer`, approved `grant`, and this grant's `clients` including `id`, `revision`, `config`, `desired`, `revoked`. Pending records have null `config`; use `desired` to reconcile identity. |
| `PUT /agent/v1/clients/app-<UUID>` | Registration JSON above plus explicit `expiresAt` (ISO-8601 timestamp) and `revision` (0 for a new UUID; returned revision for updates). Returns `id`, `issuer`, next `revision`, and public `settings`. Identity is immutable; 1–8 exact callbacks. |
| `DELETE /agent/v1/clients/app-<UUID>` | Revokes only this grant's client; returns `ok`. Repeating revocation is safe. |

`401`: missing/unknown/expired/revoked credential; check Vault path, selected environment and fingerprint. `403`: browser-origin/cookie request denied. `400`: invalid registration, delegated scope, ownership or stale revision; inspect local metadata and re-list. `429`: honor `Retry-After`. `503`: dependency failure; reconcile before retrying a write. Errors contain no credential values. Agent credentials cannot access `/api/*` console/operator/setup operations.

### Configure and verify the consuming app

Use returned public `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_REDIRECT_URI` and `OIDC_SCOPES=openid email profile`. Discover endpoints at `<issuer>/.well-known/openid-configuration`. Use a maintained library supporting public clients, authorization code, mandatory S256 PKCE, `token_endpoint_auth_method=none`, random state and nonce. Optional `kc_idp_hint=google` skips the provider choice. Confidential client, implicit, password, refresh and iframe silent-renew flows are outside the supported profile.

Bind each ten-minute, single-use transaction to the exact client/callback, browser, state, nonce and verifier; separate concurrent tabs. Never retry a one-time code exchange after an error/timeout. Validate signature, exact issuer, audience, nonce and expiry; cache JWKS with bounded freshness and refresh once on an unknown key. Identify people by `(iss, sub)`, never automatically link accounts by email. A verified email alone grants no app permissions.

Each app owns its authorization and sessions. SSR sessions use host-only HttpOnly/Secure/SameSite=Lax cookies over HTTPS. Namespace local session/transaction cookies per project **and instance**: localhost ports do not isolate cookies. Browser-only clients keep transactions per tab and avoid persistent token storage. Use top-level redirects. Existing app sessions follow local policy during a relay outage; new authentication fails closed.

Before reporting success, verify discovery, registration readback, fresh login and callback/token validation, denied state/replay, concurrent tabs, and a second local instance. Confirm no registration credential enters the app bundle or runtime env. A missing deployment, Vault permission or operator approval is a precise blocker, not a passed check. Framework integration details and rollout evidence: {{path:packages/auth-relay/README.md}}, {{path:packages/auth-relay/operations.md}}, {{path:packages/auth-relay/acceptance.md}}.

---

## 6. Observability (logs, traces, metrics)

Every project shares **one** observability backend: a Grafana Cloud stack (free plan; data is kept 14 days) that receives **OpenTelemetry (OTLP)**. Projects never see Grafana-specific settings. They send OTLP using the standard `OTEL_*` environment variables, so the backend can be swapped (self-hosted Grafana stack, ClickHouse, any OTLP vendor) by changing Vault values, not application code. The stack, its write-only ingest token and the agents' read-only token are all OpenTofu resources ({{path:packages/infra/tofu/foundation/observability.tf}}); their values are written into Vault by the vault root. Nothing is created by hand.

Current state: inventory `observability.live` = `{{observabilityLive}}`. While it is `false` the keys below are absent and every exporter stays off. Integrate anyway: the same code starts exporting once the stack is live.

### Vault keys (both `dev` and `prd`)

| Key | Purpose |
| --- | --- |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | OTLP/HTTP base URL. Signals go to `/v1/logs`, `/v1/traces`, `/v1/metrics` |
| `OTEL_EXPORTER_OTLP_HEADERS` | `Authorization=Basic%20…`, the write-only ingest credential. Treat it as a secret |
| `OTEL_RESOURCE_ATTRIBUTES` | `deployment.environment.name=production` in `prd`, `development` in `dev` |
| `GRAFANA_URL` | Grafana instance URL, for querying |
| `GRAFANA_SERVICE_ACCOUNT_TOKEN` | Read-only (`Viewer`) token for agents and the Grafana MCP server |

The ingest credential cannot read data and the agent token cannot write it. Never mint other tokens in the Grafana UI; open an `[observability]` issue on `{{infraRepo}}` instead.

### Send telemetry from your project

- **Hosted through the app workflow (§4):** nothing to request. Every deployment injects `OTEL_SERVICE_NAME=<service name>`, `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_EXPORTER_OTLP_HEADERS`, `OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf` and `OTEL_RESOURCE_ATTRIBUTES` into every Railway service. A service opts out with `"observability": false` in `hosting.json`.
- **Any language:** use the official OpenTelemetry SDK or auto-instrumentation for your runtime with its default env-var configuration (Node `@opentelemetry/auto-instrumentations-node`, Python `opentelemetry-instrument`, Go/Java/.NET SDKs). Do not hardcode endpoints or credentials. With no `OTEL_EXPORTER_OTLP_ENDPOINT` the SDK must stay a no-op so tests and offline runs work.
- **Inside `{{infraRepo}}`:** `@pkgs/logger` already exports every record as OTLP logs (redacted first; `traceId` correlates with `X-Request-ID`). Call `await flushLogs()` during graceful shutdown. See {{path:packages/logger/README.md}}.
- **Locally / in CI:** `personal infra-vault run -- <cmd>` (dev config) or the OIDC Vault step (§1) supplies the same keys, tagged `development`. Set `OTEL_SDK_DISABLED=true` to turn export off for a run.
- **Hosted elsewhere** (Vercel, Workers, another host): copy the `prd` OTLP keys into that platform's secrets from Vault at deploy time and set `OTEL_SERVICE_NAME`. Never commit them.

Rules: set `service.name` to your project or service id; log structured events, never request bodies, tokens, SQL parameters or personal data; keep labels low-cardinality (no user IDs or URLs as metric labels or Loki labels).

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

### Operator setup (one time, inside `{{infraRepo}}`)

The only manual step is one credential that cannot be created as code:

1. Sign up for Grafana Cloud (free). In the portal, open **Administration → Cloud access policies**, create a policy for the **organization** realm with scopes `stacks:read`, `stacks:write`, `accesspolicies:read`, `accesspolicies:write`, `accesspolicies:delete` and `stack-service-accounts:write`, and create a token for it.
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
| OIDC: role / bound claim error                 | Repository or ref claim does not match the role: applications use `{{appCiRole}}` / `{{appReleaseRole}}` — see §1 CI           |
| R2: `SignatureDoesNotMatch`                    | Wrong secret key, region ≠ `auto`, or virtual-host addressing — use path-style                                                 |
| R2: `NoSuchBucket`                             | `S3_BUCKET` does not match the config's bucket                                                                                 |
| Deploy: `id-token` / permissions error         | The calling workflow must grant `contents: read` and `id-token: write` (§4 Step 2 does)                                       |
| Deploy: plan would delete or replace           | Restore the removed or renamed service in `hosting.json`; a deployment never deletes — an operator retires services          |
| Deploy: health check fails                     | Container not listening on `port`, or `health_path` is not 2xx — reproduce with `docker run` locally                           |

---

## Handling requests (agents working inside `{{infraRepo}}`)

Every request from another project arrives as a GitHub issue (see _Communicating with `{{infraRepo}}`_). List them with `gh issue list -R {{infraRepo}} --state open` and triage by title prefix (`[portfolio]`, `[secrets]`, `[database]`, `[storage]`, `[auth]`, `[infra]`). For each: validate it, ask for anything missing **in an issue comment** and stop (never guess), make the change through OpenTofu in one branch and PR with `Closes #<issue>`, then comment the outcome (live URL, Vault path to populate, PR link) on the issue. Never close a request that was not delivered; if you decline it, say why in a comment first. When this repo needs something from another project, open an issue on that project's repo rather than editing it. Never add an application to the inventory, OpenTofu, workflows or tests here: applications host themselves (§4).

### Portfolio requests

Portfolio requests are issues titled `[portfolio] <id> — …`. When the project should be listed, add an entry to `PROJECTS` in {{path:packages/portfolio/src/content.ts}} (`name`, `description`, `live`, `code`). The homepage is deliberately short, so keep it to the strongest four or five projects. Then run `{{script:llms:sync}}` and `bun run check`, and open the PR with `Closes #<issue>` in the body.

---

## Maintaining this file (agents working inside `{{infraRepo}}`)

`llms-cloud.txt` is generated — never edit it by hand. Prose lives in {{path:scripts/llms-cloud.template.md}}; the generator rejects local-development content here (see `BOUNDARY` in {{path:scripts/llms-txt.ts}}); values, tables and the hosting contract come from {{path:packages/infra/tofu/modules/inventory/inventory.tf.json}}, {{path:packages/infra/app/README.md}}, {{path:packages/infra/tofu/vault/applications.tf}} and {{path:scripts/secret-integrations.ts}} via {{path:scripts/llms-txt.ts}}. Run `{{script:llms:sync}}` after changing any of them; `{{script:check:llms}}` (part of `bun run check`) fails CI on drift, on a dangling file reference, or on an unknown `bun run` script.
