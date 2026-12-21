# Workstation

`personal workstation` manages this machine’s shared developer toolchain,
network connectivity, and source-owned `personal` launcher.

```bash
bun run personal:install
personal workstation --help
personal workstation status --json
personal workstation doctor
personal workstation cleanup --dry-run
```

| Command                                           | Purpose                                         |
| ------------------------------------------------- | ----------------------------------------------- |
| `personal workstation status`                     | Show version, launcher and Vault token status   |
| `personal workstation doctor`                     | Check the launcher and Vault token availability |
| `personal workstation cleanup`                    | Find and clean up leaked development processes  |
| `personal workstation openrouter status\|models`  | Show model catalog status or browse models      |
| `personal workstation vault`                      | Show resolved Vault coordinates                 |
| `personal workstation install\|uninstall\|update` | Manage the global launcher                      |

Use `--json` for machine-readable output. Use `--non-interactive` to fail when
input is required, or `--yes` to skip a command’s confirmation.

## Launcher

`bun run personal:install` installs frozen dependencies and symlinks the tracked
`packages/personal-cli/bin.mjs` as `personal`. It removes recognized legacy
`ws` launchers and refuses unrelated executable collisions. Windows requires
Developer Mode or symlink privileges. `personal workstation update` pulls with
`--ff-only`, refreshes the shared toolchain and dependencies, and reinstalls the
launcher. A dirty checkout or diverged branch blocks the update.

### Process cleanup

`personal workstation cleanup` replaces hand-picking processes in Activity Monitor. One `ps`
snapshot is grouped into dev process **trees** (node/bun/deno/pnpm/turbo/
vite/tsx/python/…, native binaries under `node_modules`, Playwright/Puppeteer
browsers), each rooted at its topmost dev ancestor, and every tree is labelled
by owner:

| Owner    | Meaning                                                    | Default |
| -------- | ---------------------------------------------------------- | ------- |
| `orphan` | parent is launchd — leaked after its shell/agent exited    | killed  |
| `shell`  | started from a terminal or an agent's shell tool           | killed  |
| `tool`   | spawned directly by an agent CLI/editor (MCP, LSP servers) | kept    |

Never killed: `personal` itself, its ancestors and its own pipeline, agent CLIs
(`claude`, `opencode`, `codex`, …), GUI app bundles, other users' processes,
local infra (`9router`, `cloudflared`, colima/docker, the notifier) and
anything whose command contains a `--protect <text>` (case-insensitive). A tree containing any of those is
skipped whole.

Kill sequence: SIGSTOP the whole set (so watchers and test runners cannot
respawn), freeze any children forked in the meantime, SIGTERM + SIGCONT
everything at once, then SIGKILL whatever is left after `--grace` seconds
(default 3). It reports the SIGKILLed and surviving PIDs.

```bash
personal workstation cleanup --dry-run          # show trees, memory, CPU; kill nothing
personal workstation cleanup                    # confirm, then kill
personal workstation cleanup --yes              # no prompt (scripts, aliases)
personal workstation cleanup --include-tools    # also agent-owned MCP/language servers
personal workstation cleanup --protect 'vite' --protect 'storybook'
```

### Machine connectivity (`personal workstation net`)

`personal workstation net` checks Tailscale, SSH, T3 Code and VS Code Remote-SSH
for this machine and for hosts listed in `~/.config/workstation/hosts.json`
(`WORKSTATION_HOSTS` overrides that path). The file is `{ "hosts": [ ... ] }`
with `alias`, `tailscaleName`, `sshPort`, `user`, `identityFile`, `os`
(`macOS`, `linux` or `windows`) and `t3Port`. Private keys stay on the machine.
Hosts without an identity file use existing SSH configuration or Tailscale SSH;
login is checked separately. An absent file checks this machine only.

`personal workstation net check` is read-only. For each host it checks, in order:

1. Tailscale: peer online, direct connection (warns when only a DERP relay works), latency
2. MagicDNS resolves the full name, and the SSH port is open
3. SSH login by alias, several tries (`--tries`, default 3) to catch flaky connections
4. SSH as `user@full-name`, which is how VS Code Remote-SSH and T3 connect
5. Machine health over SSH (`cli/lib/net/remote-probe.sh`): CPU load per core, RAM/swap, free disk
6. T3 server reachable over Tailscale at `:<t3Port>/.well-known/t3/environment`, or through verified SSH to the remote loopback endpoint for loopback-only servers; reports the route and compares versions with this machine. This is a readiness probe, not a T3 pairing test.

It also checks this machine: Tailscale running, `tailscale` on `PATH` (T3
Code shells out to it), local T3 server, the Remote-SSH extension and free
disk. The machine running `personal` is recognized by its Tailscale name and skipped
as a remote. Exit code 1 means at least one check failed.

`personal workstation net fix` converges this machine, backing up every file it rewrites to
`<cache>/ws/net/backups/<time>/`:

- `~/.ssh/config`: one managed block (`# ws-net:begin` … `# ws-net:end`), appended after hand-written entries, whose `Host` lines match each alias, full and short Tailscale name, so all three get the same key and port
- VS Code `settings.json`: `remote.SSH.remotePlatform` per host, `remote.SSH.connectTimeout` ≥ 60s. JSONC files are refused, not rewritten.
- `tailscale` / `code` wrappers in the global bin dir when the apps are installed but their CLIs are not on `PATH`
- the background check (`personal workstation net watch install`): a launchd agent on macOS or a systemd user timer on Linux that runs `personal workstation net check --notify --quiet` every 5 minutes and posts a desktop notification when failures appear or clear. History: `<cache>/ws/net/check.log`.

Add a host by editing the local hosts file, then run `personal workstation net fix`.

### T3 providers and Codex logins (`personal workstation providers`)

Keeps the T3 Code provider list and the Codex CLI logins the same on every
machine. One Mac manages the others over SSH. T3 Code still owns installing and
running the agents; these scripts only repair its settings and start Codex's own
`codex login`.

| Command                                       | Purpose                                               |
| --------------------------------------------- | ----------------------------------------------------- |
| `personal workstation providers check`        | Report each login and its usage; changes nothing      |
| `personal workstation providers heal`         | Also point T3 at each verified login                  |
| `personal workstation providers login [host]` | Heal, then print sign-in codes for broken logins only |
| `personal workstation providers install`      | Install or refresh every schedule from this checkout  |

To set up or rebuild: copy `providers/config.example.json` to
`~/.config/workstation/providers.json` (`WORKSTATION_PROVIDERS` overrides that
path), list the SSH aliases and accounts, then run `install` and `login` from the
main checkout. All four commands are safe to rerun. Hosts and account emails stay
in that local file because this repository is public.

`install` creates these schedules:

- Manager: `reconcile.py` and `hub.py` every 5 minutes, `codex_logins.py heal` hourly, all run from this checkout.
- Workers: `reconcile.py` every 5 minutes from a systemd user timer. The hub replaces a worker's copy whenever it differs from the tracked file.

State, never code, is kept in `~/.local/share/t3-provider-policy`.

Each machine needs its own login because renewing a copied one can sign the other
copies out. OpenAI requires a person to approve each sign-in. A login is installed
only if its email matches. Offline machines and network errors are reported but
never treated as signed out. An entry with `shadow: true` shares `~/.codex` and
keeps its own `auth.json`. This CLI login is also what lets T3 show usage limits;
its **Connect a ChatGPT account** option cannot.

## Shared machine toolchain

The cross-platform developer toolchain is now implemented in root `mise.toml`
and `mise.lock` (including `.mise/locks/` dependency graphs). Read
[`scripts/dev/README.md`](../../scripts/dev/README.md) for the full macOS, native
Windows and Linux bootstrap, Docker/runtime prerequisites, authentication and
upgrade runbook. Both OS bootstraps share `scripts/dev/setup.ts`, publish the same
managed global mise configuration, preserve unrelated user configuration, and
install frozen workspace dependencies. Mise replaces nvm for Node management.

`personal workstation tools sync` installs the locked tools and refreshes the global configuration
and shell PATH; `personal workstation tools check [--docker] [--json]` checks actual executable
versions and container readiness. `personal workstation update` now refreshes the toolchain and
frozen dependencies before the launcher installation. The initial
toolchain bootstrap installs the shared developer tools and dependencies.
Run `bun run personal:install` to install the launcher. CLI-only setup works
without symlink privileges on Windows.

The generated local guide (root `llms-local.txt`, portfolio `/llms-local.txt`)
embeds the machine runbook and an exact version table from the manifest. It is
separate from the cloud app infrastructure guide. The site's `/llms.txt`
provides the entry link. Run `bun run llms:sync` when changing setup instructions
or tool pins, then `bun run check:llms` to verify all published copies.

Docker runtime setup on macOS is exposed through
`personal workstation tools docker-setup`. The adapter runs the shared,
checksum-pinned Docker Desktop installer in `scripts/dev/docker-desktop.sh`;
version/build/hash inputs live in `mise.toml`. Installation opens the native
first-run flow; readiness is checked separately with `tools check --docker`.

### Coding-agent executable ownership

T3 Code or the chosen meta-harness owns coding-agent installation, updates, configuration, launch and
sign-in. Workstation tool sync does not install or pin them or disable their
updaters. Shell setup migrates historical shim-first blocks and puts the user
bin directory before mise; later vendor PATH edits retain their precedence.
Existing agent credentials and installations are preserved. Retire an old mise
installation only after the external owner's command has been verified.
