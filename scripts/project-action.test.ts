import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

test('project actions are documented', () => {
  const script = readFileSync(
    join(import.meta.dir, 'dev/project-action.sh'),
    'utf8'
  );
  const list = /^warm \|.*\) ;;$/m.exec(script)?.[0] ?? '';
  const actions = list.replace(/\) ;;$/, '').split(' | ');
  expect(actions.length).toBeGreaterThan(3);
  expect(actions.some((action) => action.startsWith('fleet-'))).toBe(false);
  expect(actions).not.toContain('infra-cliproxy');
  const readme = readFileSync(join(import.meta.dir, 'dev/README.md'), 'utf8');
  for (const action of actions) expect(readme).toContain(`\`${action}\``);
});
