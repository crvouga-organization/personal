# Workstation agent notes

- `packages/workstation/README.md` is the canonical context for this area — read it before modifying workstation configuration.
- Inspect existing monorepo conventions (root `README.md`, root `AGENTS.md`) before introducing new mechanisms.
- Keep `packages/workstation/README.md` current whenever supported tools, structure, setup behavior, or conventions materially change.
- Keep workstation tooling simple; reuse existing workspace packages where appropriate; do not scaffold speculative infrastructure.
- `personal` is the only public executable. This package is an internal owner exposed through `personal workstation`; do not restore a `ws` bin or launcher. `bun run personal:install` installs the source-owned public launcher and migrates only owned legacy launchers. This package configures the current machine. It does not enroll other machines or copy another repository's policy.
- Platform-specific behavior lives behind the local `Platform` interface (`cli/lib/platform`); commands never branch on `process.platform` directly — add/extend an adapter instead. VS Code locations are the exception: `cli/lib/net/vscode.ts` derives them from `platform.name`.
- T3 Code or the selected meta-harness owns coding-agent installation, configuration, updates, sign-in and launch.
- `providers/` may repair T3 provider settings and start the vendor's own `codex login`; it must not install agents, copy credentials between machines or bypass sign-in. Hosts and account emails stay in the local config file, never in Git.
- Never commit secrets.
