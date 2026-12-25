import { expect, test } from 'bun:test';
import {
  mkdtempSync,
  mkdirSync,
  readFileSync,
  writeFileSync,
  existsSync,
  rmSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

test('fresh workspace setup excludes runtime auth environments and preserves existing configuration', () => {
  const temp = mkdtempSync(join(tmpdir(), 'workspace-setup-'));
  const primary = join(temp, 'primary');
  const workspace = join(temp, 'workspace');
  const binary = join(temp, 'bin');
  mkdirSync(workspace);
  mkdirSync(binary);
  writeFileSync(
    join(binary, 'bun'),
    '#!/bin/sh\ntest "$1" = install && test "$2" = --frozen-lockfile\n',
    { mode: 0o700 }
  );
  for (const name of ['auth-relay', 'zoomies']) {
    const directory = join(primary, 'packages', name);
    mkdirSync(directory, { recursive: true });
    writeFileSync(join(directory, '.env'), 'FIXTURE=primary\n');
  }
  const run = () =>
    Bun.spawnSync(['bash', resolve(import.meta.dir, '../.superset/setup.sh')], {
      env: {
        ...process.env,
        PATH: `${binary}:${process.env['PATH']}`,
        SUPERSET_ROOT_PATH: primary,
        SUPERSET_WORKSPACE_PATH: workspace,
      },
    });
  try {
    expect(run().exitCode).toBe(0);
    expect(existsSync(join(workspace, 'packages/auth-relay/.env'))).toBe(false);
    const zoomies = join(workspace, 'packages/zoomies/.env');
    expect(readFileSync(zoomies, 'utf8')).toBe('FIXTURE=primary\n');
    writeFileSync(zoomies, 'FIXTURE=workspace\n');
    expect(run().exitCode).toBe(0);
    expect(readFileSync(zoomies, 'utf8')).toBe('FIXTURE=workspace\n');
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});
