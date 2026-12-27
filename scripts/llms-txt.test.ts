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
