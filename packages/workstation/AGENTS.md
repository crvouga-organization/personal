# Workstation agent notes

- `packages/workstation/README.md` is the canonical context for this area — read it before modifying workstation configuration.
- Inspect existing monorepo conventions (root `README.md`, root `AGENTS.md`) before introducing new mechanisms.
- Keep `packages/workstation/README.md` current whenever supported tools, structure, setup behavior, or conventions materially change.
- Keep workstation tooling simple; reuse existing workspace packages where appropriate; do not scaffold speculative infrastructure.
- `personal` is the only public executable. This package is an internal owner exposed through `personal workstation`; do not restore a `ws` bin or launcher. `bun run personal:install` installs the source-owned public launcher and migrates only owned legacy launchers. Fleet machine policy, IDEs, the T3 mesh, the CLI proxy and monitoring live in [homelab](https://github.com/crvouga/homelab). Run that command through `scripts/dev/fleet.sh`. Do not import homelab, and do not copy fleet policy here.
- Platform-specific behavior lives behind the local `Platform` interface (`cli/lib/platform`); commands never branch on `process.platform` directly — add/extend an adapter instead. VS Code locations are the exception: `cli/lib/net/vscode.ts` derives them from `platform.name`.
- T3 Code or the selected meta-harness owns coding-agent installation, configuration, updates, sign-in and launch.
- Never commit secrets.
