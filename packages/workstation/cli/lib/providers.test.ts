import { expect, test } from 'bun:test';
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';

import { workstationRoot } from './paths';

// The provider scripts run on macOS and Linux only.
test.skipIf(process.platform === 'win32')(
  'provider policy and Codex login scripts',
  () => {
    const result = spawnSync(
      'python3',
      ['-B', join(workstationRoot(), 'providers/test_providers.py')],
      { encoding: 'utf8' }
    );
    expect(result.stderr).toContain('OK');
    expect(result.status).toBe(0);
  },
  60_000
);
