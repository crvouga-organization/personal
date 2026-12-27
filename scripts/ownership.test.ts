import { expect, test } from 'bun:test';
import { execFileSync } from 'node:child_process';
import { lstatSync, readFileSync, readlinkSync } from 'node:fs';
import { join } from 'node:path';
import {
  infraGithubRepo,
  loadServicesConfig,
} from '../packages/infra/lib/services';

const root = join(import.meta.dirname, '..');
const config = loadServicesConfig();
const repository = infraGithubRepo(config).toLowerCase();
const owner = repository.split('/')[0]!;
const ownedHosts = new Set([
  ...config.services.map((service) => service.hostname),
  ...Object.values(config.auth_relay?.instances ?? {}).flatMap((entry) => [
    entry.hostname,
    entry.admin_hostname,
  ]),
  ...Object.values(config.cloudflare?.dns?.records ?? {}).map(
    (record) => record.name
  ),
]);
const zone = config.zone.replaceAll('.', '\\.');
const hostname = new RegExp(`(?:[a-z0-9_-]+\\.)+${zone}\\b`, 'gi');
const project = new RegExp(`\\b${owner}/[a-z0-9_.-]+`, 'gi');

// Each exception is an existing recovery or validation file. New code, CI
// jobs and health checks have no reason to read a historical document.
const historicalFiles = new Set([
  '.github/workflows/app.yml',
  'llms-cloud.txt',
  'packages/infra/app/README.md',
  'packages/infra/app/hosting.schema.json',
  'packages/infra/tofu/app-retire/main.tf',
  'packages/infra/tofu/app-retire/review.jq',
  'packages/infra/tofu/app/app.tftest.hcl',
  'packages/infra/tofu/app/main.tf',
  'packages/infra/tofu/app/shared.tf',
  'packages/infra/tofu/foundation/applications.tf',
  'packages/infra/tofu/modules/inventory/inventory.tf.json',
  'packages/infra/tofu/tests/foundation.tftest.hcl',
  'packages/infra/tofu/tests/vault.tftest.hcl',
  'packages/infra/tofu/vault/applications.tf',
]);

function sharedAccess(file: string, text: string): boolean {
  // Two checks name the old release root to validate isolation and transfers.
  const namesRoot =
    file === 'scripts/llms-txt.ts' ||
    file === 'scripts/routing-transfer.test.ts';
  if (/\bapp[-](?:ci|release)\b/i.test(text) && !namesRoot) return true;
  if (
    /\bapp[-]deploy\b/i.test(text) &&
    ![
      '.github/workflows/app.yml',
      'packages/infra/tofu/tests/vault.tftest.hcl',
      'packages/infra/tofu/vault/applications.tf',
    ].includes(file)
  )
    return true;
  if (historicalFiles.has(file)) return false;
  return (
    /\bsecret\/(?:(?:data|metadata)\/)?(?:platform|apps)\b/i.test(text) ||
    /\b(?:registry\/apps|platform\/deployer|application[_]deployer|crvouga-application[-]state)\b/i.test(
      text
    )
  );
}

function outsideOwner(text: string): boolean {
  if (/home[-_ ]?lab|port[-_ ]?folio/i.test(text)) return true;
  for (const [name] of text.matchAll(project)) {
    if (
      name
        .toLowerCase()
        .replace(/\.$/, '')
        .replace(/\.git$/, '') !== repository
    )
      return true;
  }
  for (const [host] of text.matchAll(hostname)) {
    if (!ownedHosts.has(host.toLowerCase())) return true;
  }
  return false;
}

test('tracked paths, sources and generated guides stay inside the ownership boundary', () => {
  const files = execFileSync('git', ['ls-files', '-z'], {
    cwd: root,
    encoding: 'utf8',
  }).split('\0');
  const violations: string[] = [];
  for (const file of files) {
    if (!file || file === 'packages/infra/docs/decoupling-plan.md') continue;
    const path = join(root, file);
    const stat = lstatSync(path, { throwIfNoEntry: false });
    if (!stat) continue;
    // Inspect the link itself. Never follow a tracked link outside the checkout.
    const content = stat.isSymbolicLink()
      ? readlinkSync(path)
      : readFileSync(path, 'utf8');
    if (
      outsideOwner(file) ||
      (!content.includes('\0') &&
        (outsideOwner(content) || sharedAccess(file, content)))
    )
      violations.push(file);
  }
  expect(violations).toEqual([]);
});

test('new callers cannot use the historical state, registry or roles', () => {
  for (const ref of [
    ['secret', 'platform', 'dev'].join('/'),
    ['secret', 'data', 'apps', 'owner', 'repo', 'prd'].join('/'),
    ['secret', 'metadata', 'apps'].join('/'),
    ['registry', 'apps', 'owner', 'repo'].join('/'),
    ['platform', 'deployer'].join('/'),
    ['application', 'deployer'].join('_'),
    ['crvouga', 'application', 'state'].join('-'),
    ...['deploy', 'ci', 'release'].map((role) => `app-${role}`),
  ]) {
    expect(sharedAccess('.github/workflows/other.yml', ref)).toBe(true);
    expect(sharedAccess('packages/infra/lib/health/new.ts', ref)).toBe(true);
  }
  expect(sharedAccess('scripts/new.ts', 'secret/data/own/prd')).toBe(false);
});

test('the guard distinguishes this checkout from other projects and hosts', () => {
  for (const ref of [
    `uses: ${owner}/another-project/.github/workflows/build.yml@main`,
    `https://github.com/${repository}-client`,
    `https://example.${config.zone}/`,
    `https://www.${config.zone}/`,
    ['home', 'lab'].join(''),
    ['port', 'folio'].join(''),
  ])
    expect(outsideOwner(ref)).toBe(true);
  expect(outsideOwner(`https://github.com/${repository}.git`)).toBe(false);
  expect(outsideOwner('https://web.example.test/')).toBe(false);
});
