import { expect, test } from 'bun:test';
import { join } from 'node:path';
import {
  infraGithubRepo,
  loadServicesConfig,
} from '../packages/infra/lib/services.js';
import { renderGuide } from './llms-txt.js';

const config = loadServicesConfig(
  join(
    import.meta.dirname,
    '../packages/infra/tofu/modules/inventory/inventory.tf.json'
  )
);
const base = `https://raw.githubusercontent.com/${infraGithubRepo(config)}/main/`;

test('the index and both guides link directly to this repository', () => {
  const index = renderGuide('index');
  for (const id of ['local', 'cloud'] as const) {
    expect(index).toContain(`${base}llms-${id}.txt`);
    expect(renderGuide(id)).toContain(`${base}llms.txt`);
  }
  for (const id of ['index', 'local', 'cloud'] as const) {
    const links = renderGuide(id).match(/https?:\/\/[^\s)]+\/llms[\w-]*\.txt/g);
    for (const link of links ?? []) {
      expect(link).toStartWith(base);
      expect(link.slice(base.length)).toMatch(/^llms(?:-local|-cloud)?\.txt$/);
    }
  }
});

test('the guides do not route application requests through this repository', () => {
  for (const id of ['index', 'local', 'cloud'] as const) {
    expect(renderGuide(id)).not.toMatch(/gh issue create|\[[a-z-]+\] <id> —/i);
  }
});

test('the cloud guide preserves operator recovery without shared onboarding', () => {
  const guide = renderGuide('cloud');
  expect(guide).toContain(
    'central database root manages isolated application branches'
  );
  expect(guide).toContain(
    'separate release buckets with bucket-scoped credentials'
  );
  expect(guide).toContain('provider-neutral `hosting.json`');
  expect(guide).toContain('.github/workflows/hosting.yml');
  expect(guide).toContain('packages/infra/tofu/hosting/README.md');
  expect(guide).toContain('Projects must use their own identity provider');
  expect(guide).toContain(
    'independent ingest credentials or disable telemetry'
  );
  expect(guide).toContain('GET /agent/v1/clients');
  expect(guide).toContain('manual retirement');
  expect(guide).toContain(config.applications!.state_bucket);
  for (const store of config.object_stores ?? []) {
    expect(guide).toContain(store.bucket!);
  }

  expect(guide).not.toMatch(
    /shared platform value|app-specific allocation|db:migrate|prefix every key|apps partition|method:\s*['"]PUT['"]/i
  );
  expect(guide).not.toMatch(
    /register from another project|auth-registration\.json|auth-relay-agent\.ts register|(?:PUT|DELETE) \/agent\/v1|hashicorp\/vault-action/i
  );
  expect(guide).not.toMatch(
    /every project shares|send .*to the shared stack|send telemetry from your project/i
  );
});
