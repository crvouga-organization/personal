/**
 * Coupling points one way: application repositories depend on this platform,
 * never the reverse (AGENTS.md). The inventory hosts only this repository's
 * own services, and its OpenTofu and workflows name no other repository.
 */
import { expect, test } from 'bun:test';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  infraGithubRepo,
  loadServicesConfig,
} from '../packages/infra/lib/services';

const ROOT = join(import.meta.dirname, '..');
const config = loadServicesConfig();
const infraRepo = infraGithubRepo(config);
const repoName = infraRepo.split('/')[1]!;
const SCANNED = ['packages/infra/tofu', '.github/workflows'];
const REFERENCE =
  /(\bghcr\.io\/)?\b(crvouga-organization|crvouga)\/([A-Za-z0-9_.-]+)/g;
const platformServices = [
  ...config.services.map((service) => service.id),
  ...Object.values(config.auth_relay?.instances ?? {}).flatMap((instance) =>
    instance.service ? [instance.service.id] : []
  ),
];

/**
 * References that name no repository:
 * - `ghcr.io/<image_owner>/<image_prefix>-<service>` is a GHCR package of one
 *   of this repository's own services (Vault, the auth relay images), not a
 *   repository. Only platform service ids may follow the prefix.
 */
function generic(match: RegExpMatchArray): boolean {
  const [, registry, , name] = match;
  return (
    registry !== undefined &&
    platformServices.some((id) =>
      name!.startsWith(`${config.image_prefix}-${id}`)
    )
  );
}

/**
 * Not generic: still coupled. The inference gateway Worker source is fetched
 * from another repository; that coupling belongs to the separate machine and
 * inference migration, which removes this entry. The count is exact, so no new
 * reference can hide in the file, and a stale entry fails too.
 */
const PENDING: Readonly<Record<string, number>> = {
  'packages/infra/tofu/foundation/inference-staging.tf': 1,
};

/** `owner/name` references in one line that name another repository. */
function foreign(text: string): string[] {
  return [...text.matchAll(REFERENCE)]
    .filter((match) => match[3] !== repoName)
    .filter((match) => !generic(match))
    .map((match) => match[0].replace(/^ghcr\.io\//, ''));
}

function references(): { file: string; line: number; reference: string }[] {
  return execFileSync('git', ['ls-files', '--', ...SCANNED], {
    cwd: ROOT,
    encoding: 'utf8',
  })
    .split('\n')
    .filter(Boolean)
    .flatMap((file) =>
      readFileSync(join(ROOT, file), 'utf8')
        .split('\n')
        .flatMap((text, line) =>
          foreign(text).map((reference) => ({
            file,
            line: line + 1,
            reference,
          }))
        )
    );
}

test('the inventory hosts only services built from this repository', () => {
  const foreign: string[] = [];
  const visit = (value: unknown, path: string): void => {
    if (Array.isArray(value))
      value.forEach((item, i) => visit(item, `${path}[${i}]`));
    else if (value && typeof value === 'object')
      for (const [key, child] of Object.entries(value)) {
        if (key === 'github_repo' && child !== infraRepo)
          foreign.push(`${path}.${key} = ${String(child)}`);
        if (
          key === 'source_code_url' &&
          !String(child).startsWith(`https://github.com/${infraRepo}/`)
        )
          foreign.push(`${path}.${key} = ${String(child)}`);
        visit(child, `${path}.${key}`);
      }
  };
  visit(config, 'inventory');
  expect(foreign).toEqual([]);
});

test('OpenTofu and workflows name no other repository of the owner', () => {
  const found = references();
  expect(
    found
      .filter((ref) => !(ref.file in PENDING))
      .map((ref) => `${ref.file}:${ref.line} ${ref.reference}`)
  ).toEqual([]);
  for (const [file, count] of Object.entries(PENDING))
    expect(found.filter((ref) => ref.file === file)).toHaveLength(count);
});

test('the guard recognizes another repository and only platform images', () => {
  const sample = foreign;
  expect(
    sample('uses: crvouga/other-app/.github/workflows/x.yml@main')
  ).toEqual(['crvouga/other-app']);
  expect(
    sample('https://github.com/crvouga-organization/personal/tree/main')
  ).toEqual([]);
  expect(
    sample(`ghcr.io/crvouga/${config.image_prefix}-${platformServices[0]}:x`)
  ).toEqual([]);
  expect(sample(`ghcr.io/crvouga/${config.image_prefix}-other-app:x`)).toEqual([
    `crvouga/${config.image_prefix}-other-app`,
  ]);
});
