import { spawnSync } from 'node:child_process';
import { join } from 'node:path';

import type { Command } from 'commander';

import { workstationRoot } from '../lib/paths';

/** Run a tracked provider script with the system Python its schedules use. */
function runScript(script: string, args: readonly string[]): void {
  const result = spawnSync(
    '/usr/bin/python3',
    ['-B', join(workstationRoot(), 'providers', script), ...args],
    { stdio: 'inherit' }
  );
  process.exitCode = result.status ?? 1;
}

export function registerProviders(program: Command): void {
  const providers = program
    .command('providers')
    .description(
      '[providers] T3 provider settings and Codex logins across machines'
    );
  providers
    .command('check')
    .description('[providers] Report every Codex login; changes nothing')
    .argument('[hosts...]', 'SSH aliases, or local')
    .action((hosts: string[]) =>
      runScript('codex_logins.py', ['check', ...hosts])
    );
  providers
    .command('heal')
    .description('[providers] Repair T3 settings for verified Codex logins')
    .argument('[hosts...]', 'SSH aliases, or local')
    .action((hosts: string[]) =>
      runScript('codex_logins.py', ['heal', ...hosts])
    );
  providers
    .command('login')
    .description('[providers] Start sign-in only where a login is broken')
    .argument('[hosts...]', 'SSH aliases, or local')
    .action((hosts: string[]) =>
      runScript('codex_logins.py', ['login', ...hosts])
    );
  providers
    .command('install')
    .description('[providers] Install or refresh all schedules from Git')
    .action(() => runScript('install.py', []));
}
