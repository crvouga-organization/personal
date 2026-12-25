# Split plan: extract `portfolio` from `personal`

Status: proposed, not started. Execution is one branch per repo per phase;
no rename of `personal` (it stays the umbrella repo).

## Why this split, and why it is safe

- `packages/portfolio` (190 files, ~296 commits) has **zero workspace
  dependencies**: no `@pkgs/*` / `@crvouga/*` imports. It imports only
  `astro`, `playwright`, `pdf-lib`, `zod`. All shared libraries
  (`assert`, `logger`, `admin-ui`, `secret-*`, `vault`, `openrouter`)
  are used only by the remaining code.
- The site is a static Astro build served by nginx. It needs no Vault
  document, no database, no `platform` values. `PORTFOLIO_GITHUB_TOKEN`
  is dead: `packages/portfolio/Dockerfile` never mounts it
  (`grep -n mount` shows only a bun cache mount), so the
  `scripts/ci/publish.ts` `--secret` path and the daily rebuild exist
  only for a token nothing consumes.
- Hosting already exists for external repos: `hosting.json` +
  `.github/workflows/app.yml` (`packages/infra/app/README.md`). The app
  root creates its own Railway service, DNS and `apps/<owner>/<repo>.tfstate`
  state, and probes the public health path. Portfolio migrates onto it
  instead of staying in the inventory `services` list.

## Traps the plan must handle

1. **Two roots cannot manage one hostname.** The `services` root and
   the `app` root both create the Railway custom domain + Cloudflare
   DNS for `www.chrisvouga.dev`. The inventory entry must be removed and
   applied **before** the first app deploy, or the app plan collides.
   The site is down for that window; do the two applies back-to-back.
2. **`app.yml` deploys only on `push` / `workflow_dispatch`.** Its
   manifest job sets `deploy=true` only for those events, so a
   `schedule:` trigger in the caller only checks the manifest. The
   daily rebuild cron in `deploy.yml` is therefore **dropped**, not
   moved — its only purpose (the dead token) is gone.
3. **Monorepo-shaped build.** The current Dockerfile copies every
   `packages/*/package.json` + root `bun.lock` and installs with
   `--filter @pkgs/portfolio`; `tsconfig.json` extends
   `../../tsconfig.strict.json`; `eslint.config.cjs` requires
   `../eslint-rules/base-config.cjs`; `dev` uses
   `../../scripts/dev-server.ts`. All must be inlined/vendored.
4. **`llms*.txt` are generated into `packages/portfolio/public/`** by
   `scripts/llms-txt.ts` from the `personal` inventory. After the split
   they are committed snapshots in the portfolio repo, checked (not
   regenerated) by portfolio CI — see 2.4.

## Phase 0 — Decisions (locked)

- [ ] Keep `crvouga-organization/personal` as-is (no rename to `infra`
      or `platform`). Create `crvouga-organization/portfolio` as a new
      public repo (same visibility as `personal`; `gh repo create
    --public`, no README/license — the subtree push supplies content).
- [ ] `personal-cli`, `workstation`, `password-manager`, shared
      libraries and the other services stay in `personal` untouched.
- [ ] No Vault changes: portfolio needs no `secret/apps/...` document;
      `PORTFOLIO_GITHUB_TOKEN` is removed from the inventory and
      `scripts/secret-integrations.ts` (the live KV value may be deleted
      by an operator later; nothing reads it after this change).

## Phase 1 — Portfolio repo (standalone, no deploy yet)

### 1.1 History

- [ ] `git subtree split --prefix=packages/portfolio -b portfolio-split`
      from `main` (verified available; `git filter-repo` is not
      installed). Push that branch to the new `portfolio` repo as `main`.
      This rewrites portfolio paths to the repo root and preserves the
      ~296 portfolio commits. Do **not** rewrite `personal` history:
      deleting the directory in a normal PR is sufficient.

### 1.2 Standalone package

- [ ] `package.json`: drop `catalog:` (inline the versions from the
      root `catalog` block: `@astrojs/check`, `astro`, `playwright`,
      `prettier`, `typescript`, `@types/bun`), drop the workspace name
      to `portfolio`, keep `astro`/`playwright`/`pdf-lib`/`zod`.
      Generate a fresh `bun.lock` with `bun install --ignore-scripts`
      (then normal `bun install`).
- [ ] `tsconfig.json`: inline the `../../tsconfig.strict.json` contents
      (copy the file, adjust `include`/`exclude` only).
- [ ] `eslint.config.cjs`: vendor `packages/eslint-rules/*.cjs` into
      `eslint-rules/` at the portfolio root and fix the `require` path.
- [ ] `turbo.json`: standalone — `build` outputs `dist/**`,
      `test:site` depends on `build`. Drop the `extends: ["//"]`.
- [ ] `dev` script: `astro dev --port 4321` (drop the `dev-server.ts`
      wrapper). Keep `build`, `tc`, `lint`, `test`, `test:site`,
      `test:docker`, `health-check-urls`, `preview` (context now `.`).
- [ ] `Dockerfile`: rewrite for `context: .` — copy only the portfolio
      `package.json` + `bun.lock`, install unfiltered, keep the
      Playwright/Chromium + CSP + gzip stages and the `nginx -t` check.
      No `--filter`, no other manifests. The build must succeed with
      **no** Docker secrets and no network beyond `bun install`.
- [ ] `README.md` / `AGENTS.md`: trim to the site only; remove the
      "declared in the OpenTofu inventory" hosting paragraph.

### 1.3 Hosting

- [ ] `hosting.json` at the portfolio root:

      ```json
      {
        "$schema": "https://raw.githubusercontent.com/crvouga-organization/personal/main/packages/infra/app/hosting.schema.json",
        "services": {
          "portfolio": {
            "build": { "dockerfile": "./Dockerfile", "context": "." },
            "hostname": "www.chrisvouga.dev",
            "port": 80,
            "env": { "PORT": "80" },
            "health_check": true,
            "health_path": "/",
            "observability": false
          }
        }
      }
      ```

      No `secrets` (none needed), no `platform` values (static site).
      `observability: false` keeps OTEL env out of the nginx image.
      Service key `portfolio` preserves the image name
      `ghcr.io/crvouga/chrisvouga-portfolio` and the Railway service
      identity.

- [ ] `.github/workflows/deploy.yml` in the portfolio repo, exactly the
      caller shape from `packages/infra/app/README.md` §2 — `push` to
      `main` + `workflow_dispatch`, `contents: read`,
      `id-token: write`, `concurrency: deploy` — calling
      `crvouga-organization/personal/.github/workflows/app.yml@main`.
      **No `schedule:`** (see Trap 2).

### 1.4 CI (portfolio repo)

- [ ] `.github/workflows/ci.yml`: `push`/`pull_request` on `main` —
      `oven-sh/setup-bun` (pinned, matching `mise.toml`), `bun install`,
      `bun run tc`, `bun run lint`, `bun run test`, `bun run build`,
      `bun run test:site`, `bun run test:docker`, then
      `bun run health-check-urls`. Self-contained: do not reuse
      `.github/actions/setup` from `personal`.
- [ ] `llms*.txt` freshness check: a second job checks out `personal`
      (sparse: `scripts`, `packages/infra`) at the workspace root and
      the portfolio repo at `packages/portfolio`, then runs
      `bun scripts/llms-txt.ts --check` from the `personal` root. This
      works because the generator's `PUBLIC_DIR` is
      `packages/portfolio/public` relative to that root. If it fails,
      regenerate with the same layout and commit the three txt files.
      This job is check-only; the deploy job builds the committed files.
- [ ] `prettier` check on the repo; commitlint via `personal`'s
      `.github/workflows/agent-prs.yml` pattern is not reused — portfolio
      keeps semantic PR titles via the standard check if added later.

### 1.5 Verify (local, before any deploy)

- [ ] `bun install && bun run tc && bun run lint && bun run test`
- [ ] `bun run build` then `bun run test:site` (PDF exactly one page).
- [ ] `bun run test:docker` (builds and runs the image, checks routes
      and headers). Build the Dockerfile twice: with and without any
      token env — both must pass.
- [ ] `bun run health-check-urls` against the built site.

## Phase 2 — Remove portfolio from `personal`

- [ ] Delete `packages/portfolio/` in a draft PR.
- [ ] Inventory `packages/infra/tofu/modules/inventory/inventory.tf.json`:
      remove the `services[]` entry with `id: "portfolio"` and the
      `PORTFOLIO_GITHUB_TOKEN` KV entry (`used_by: ["ci", "portfolio"]`).
- [ ] `scripts/ci/publish.ts`: remove the `PORTFOLIO_GITHUB_TOKEN`
      `--secret` special case. `scripts/secret-integrations.ts`: remove
      the entry. `scripts/ci/deploy-plan.ts` + tests, `service-readiness`
      tests, `workspace-manifests.test.ts`, `ci-workflow.test.ts`:
      remove portfolio expectations.
- [ ] `.github/workflows/ci.yml`: remove the `portfolio` paths-filter,
      the `portfolio_urls` job and its `changes` output, and the
      Playwright/Chromium install step if now unused by other jobs
      (`auth` still uses Playwright — keep if still referenced).
- [ ] `.github/workflows/deploy.yml`: remove the daily `schedule`
      (portfolio rebuild) and the Vault read of `PORTFOLIO_GITHUB_TOKEN`.
- [ ] `.github/workflows/maintenance.yml`: remove the
      `health-check-urls` step (covered by portfolio CI now).
- [ ] Root `package.json`: remove `portfolio` / `portfolio:build`
      scripts and the `PORTFOLIO_GITHUB_TOKEN` `globalPassThroughEnv`
      entry in `turbo.json`. `scripts/check-dev.ts`: remove portfolio
      assertions. `scripts/llms-txt.ts`: keep generating the root
      `llms*.txt` only (drop the `PUBLIC_DIR` site copies — portfolio CI
      owns them now; update `check:llms` expectations and tests).
- [ ] `README.md` / `AGENTS.md`: drop the portfolio row/paragraph.
- [ ] `bun run check` green; `bun run check:llms` green;
      `tofu fmt` / `tofu validate` clean.
- [ ] `tofu plan` on `foundation` and `services` (saved plans): the
      **only** changes are destruction of the portfolio Railway service,
      its custom domain and DNS record. Any other diff = stop.

## Phase 3 — Cutover (two applies, back-to-back)

- [ ] Merge the Phase 2 PR (draft → ready once `Check` is green, per
      `AGENTS.md` auto-merge). Apply the saved `services` plan
      (`bun run infra:services apply` — or via `deploy.yml` after merge).
      The site goes down here; this is the only downtime window.
- [ ] Immediately push the portfolio repo's `main` (or dispatch its
      Deploy workflow). `app.yml` builds `ghcr.io/crvouga/chrisvouga-portfolio:<sha>`,
      plans/applies `apps/crvouga-organization/portfolio.tfstate`,
      creates the Railway service + DNS, and probes
      `https://www.chrisvouga.dev/` (30 × 10s).
- [ ] Confirm the `app.yml` run is green end-to-end: manifest check,
      image build, plan (no deletes/replaces), apply, endpoint probe.
- [ ] E2E proof on the live site: `curl -fsSI https://www.chrisvouga.dev/`
      (200, CSP header present), fetch `/chris-vouga-resume.pdf`
      (one page), `bun run health` in `personal` (portfolio URL green),
      and portfolio CI's `health-check-urls` green.
- [ ] Rollback if the app deploy fails: `git revert` the Phase 2 PR
      in `personal` (restores `packages/portfolio/` and its
      Dockerfile), re-apply the `services` root. The old build path is
      intact in that revert; the app state is left unused and may be
      destroyed later by an operator.

## Phase 4 — Follow-ups (separate, later)

- [ ] Delete the orphaned `PORTFOLIO_GITHUB_TOKEN` Vault KV value
      (operator `vault` login, not OpenTofu).
- [ ] Reconsider a repo rename (`infra` / `platform`) only if the name
      actually hurts; it is not needed for any of the above.
- [ ] If another app leaves `personal` later, reuse Phase 1–3
      verbatim; `auth-relay` is the strongest next candidate.

## Verification gates (summary)

- [ ] Portfolio: `bun run check` equivalent (tc/lint/test/build/test:site),
      `test:docker`, `health-check-urls`, `llms --check`.
- [ ] `personal`: `bun run check`, `bun run check:llms`, tofu plan
      shows only portfolio destruction.
- [ ] Live: `app.yml` green on `main`, public probes, `bun run health`.
- [ ] No secrets committed (`gitleaks`); no Vault/KV changes needed.
