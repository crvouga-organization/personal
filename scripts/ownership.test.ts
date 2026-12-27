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
      (!content.includes('\0') && outsideOwner(content))
    )
      violations.push(file);
  }
  expect(violations).toEqual([]);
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
