# {{infraRepo}} — LOCAL development infrastructure guide

> **Scope: developer machines only.** Use this guide for everything that runs on or configures a computer used for development: the locked mise toolchain, workstation configuration, the container engine, the `personal` CLI, Turborepo caching and disposable test databases. Generated from `scripts/dev/README.md` and `mise.toml`; tools and dependency graphs are pinned in `mise.lock` and `.mise/locks/`.

**This guide never covers cloud-hosted app infrastructure.** Vault/OpenBao coordinates and policies, PostgreSQL `DATABASE_URL`, the R2 object store, Railway hosting, GHCR images, DNS/TLS, GitHub OIDC and the Google sign-in auth relay are **cloud app infrastructure** → {{cloudGuideUrl}}. If your task is about any of those, stop and use that guide instead. Do not mix the two.

Canonical deployed URL: {{localGuideUrl}} · Index of both guides: {{siteGuideUrl}} · Source snapshot (current `main`): {{localRawUrl}}

## Local vs cloud: the boundary

| Question | Local (this guide) | Cloud (the other guide) |
| --- | --- | --- |
| Where does it run? | A developer's computer | Railway, Cloudflare, managed PostgreSQL, GHCR, GitHub Actions |
| Who owns it? | mise (`mise.toml`, `mise.lock`), `packages/workstation` | OpenTofu in `{{infraRepo}}` only |
| How is it changed? | The documented local commands below, when the user asks for machine setup | A GitHub issue on `{{infraRepo}}`, then a reviewed OpenTofu PR |

Rules:

- **Nothing here provisions or changes a cloud resource.** Machine setup and workstation tools sync never create, deploy or reconfigure Vault, databases, buckets, DNS or Railway services. If a local task seems to need one, it is a cloud request: use {{cloudGuideUrl}}.
- **Machines consume cloud credentials; they do not own them.** A Vault login from a developer machine is a read from cloud infrastructure. The Vault server, its policies, tokens and buckets stay OpenTofu-owned and are documented only in the cloud guide.
- **`dev` does not mean local.** The Vault `dev` config, the `dev` bucket and the `dev` `DATABASE_URL` are cloud resources. "Local" in this guide means *runs on this computer*.
- **A developer machine is never a hosting target.** Apps are hosted only through the cloud guide.
- **Global tooling changes only on request.** When the user asks for machine setup, run the checked-in bootstrap and locked mise toolchain. Otherwise report missing tools with the documented command; do not make unrelated global changes.

---

{{block:workstation}}

### Exact shared tool versions (generated from mise.toml)

{{block:workstationTools}}

### The `personal` CLI

`bun run personal` runs from the checkout. Commands are flat and prefixed by
domain: `infra-*` commands are thin clients of cloud infrastructure (for example
`infra-vault run` reads cloud Vault; their contracts are in {{cloudGuideUrl}}),
and `workstation` configures this machine. `bun run personal commands --json` is
the agent catalog. See {{path:packages/personal-cli/README.md}}.

---

## Turborepo caching (local only)

Turborepo caches locally only; there is no remote cache. The root `turbo.json` sets `remoteCache.enabled` to `false`. Use `TURBO_CACHE=local:rw` and leave `TURBO_API`, `TURBO_TOKEN` and `TURBO_TEAM` unset. GitHub Actions persists `.turbo` through `actions/cache`.

---

## Disposable databases and mock services for tests

- Unit and repository tests use an isolated, disposable PostgreSQL (or other database) container started by the project's own scripts on the developer machine or CI runner. Containers come from the container engine in machine setup above. Throw them away after the run.
- A disposable test database is never the cloud `dev` database, and its connection string is never stored in Vault. Do not point tests at the cloud `DATABASE_URL`; that is governed by the cloud guide.
- Loopback mock identity stacks (for example `AUTH_DEV_MODE=local` / `dev:fixtures` in `packages/auth-relay`) are local test fixtures, not the auth relay. Real sign-in uses the cloud relay.

---

## Maintaining this file (agents working inside `{{infraRepo}}`)

`llms-local.txt` is generated — never edit it by hand. Prose lives in {{path:scripts/llms-local.template.md}}; the embedded runbooks come from {{path:scripts/dev/README.md}} and {{path:mise.toml}} via {{path:scripts/llms-txt.ts}}. Run `{{script:llms:sync}}` after changing any of them; `{{script:check:llms}}` fails CI on drift, on a dangling reference, or when cloud-only content leaks into this guide (see `BOUNDARY` in the generator).
