import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

// hosting.json has one definition: packages/infra/app/hosting.schema.json.
// The app workflow validates manifests against it and the app root rejects
// fields it does not define; these tests keep the readers, the platform's
// shared keys and the documentation from drifting from it.
const root = join(import.meta.dirname, '..');
const read = (path: string) => readFileSync(join(root, path), 'utf8');
type Schema = {
  type?: string;
  properties?: Record<string, Schema>;
  additionalProperties?: boolean | Schema;
  items?: Schema;
  oneOf?: Schema[];
  enum?: string[];
  $defs?: Record<string, Schema>;
};
const schema = JSON.parse(
  read('packages/infra/app/hosting.schema.json')
) as Schema;
const defs = schema.$defs!;
const service = defs.service!.properties!;
const sorted = (values: Iterable<string>) => [...new Set(values)].sort();
const captures = (source: string, pattern: RegExp) =>
  [...source.matchAll(pattern)].map((match) => match[1]!);

test('every field the app root and the app workflow read is defined', () => {
  const app = ['main.tf', 'shared.tf', 'variables.tf', 'versions.tf']
    .map((file) => read(`packages/infra/tofu/app/${file}`))
    .join('\n');
  const workflow = read('.github/workflows/app.yml');
  const read_fields = captures(app, /(?<!\]\.)\bservice\.([a-z_]+)/g).filter(
    // Set by the app root itself for the shared modules (the lookbehind skips
    // variables.tf reading the schema's own $defs.service).
    (field) => field !== 'id'
  );
  expect(sorted(read_fields).filter((field) => !(field in service))).toEqual(
    []
  );
  for (const [parent, field] of [
    ...captures(workflow, /\.value\.(build\.[a-z_]+)/g).map((path) =>
      path.split('.')
    ),
    ...captures(app, /service\.(database\.[a-z_]+)/g).map((path) =>
      path.split('.')
    ),
  ])
    expect(Object.keys(service[parent!]!.properties!)).toContain(field!);
  for (const field of captures(app, /\balias\.([a-z_]+)/g))
    expect(Object.keys(service.aliases!.items!.properties!)).toContain(field);
  // The shared modules read these from the manifest's railway object; the
  // app root sets health_check itself, and the platform forbids registry.
  const modules = ['railway-service', 'railway-internal-service']
    .map((name) => read(`packages/infra/tofu/modules/${name}/main.tf`))
    .join('\n');
  const railway = captures(modules, /var\.service\.railway\.([a-z_]+)/g).filter(
    (field) => !['health_check', 'health_path', 'registry'].includes(field)
  );
  expect(
    sorted(railway).filter((field) => !(field in service.railway!.properties!))
  ).toEqual([]);
});

test('the schema rejects every field it does not define', () => {
  const open: string[] = [];
  const walk = (node: Schema | undefined, path: string) => {
    if (!node || typeof node !== 'object') return;
    if (node.properties && node.additionalProperties !== false) open.push(path);
    for (const [key, child] of Object.entries(node.properties ?? {}))
      walk(child, `${path}.${key}`);
    if (typeof node.additionalProperties === 'object')
      walk(node.additionalProperties, `${path}.*`);
    walk(node.items, `${path}[]`);
    node.oneOf?.forEach((child, index) => walk(child, `${path}|${index}`));
  };
  walk(schema, '$');
  for (const [name, def] of Object.entries(defs)) walk(def, `$defs.${name}`);
  expect(open).toEqual([]);
  expect(Object.keys(schema.properties!)).toEqual(['$schema', 'services']);
});

test('platform values are exactly the ones the platform publishes', () => {
  const vault = read('packages/infra/tofu/vault/applications.tf');
  const block = vault.slice(
    vault.indexOf('platform_keys = ['),
    vault.indexOf(']', vault.indexOf('platform_keys = ['))
  );
  expect(sorted(defs.platform_key!.enum!)).toEqual(
    sorted(captures(block, /"([A-Z0-9_]+)"/g))
  );
});

test('the contract documents every service field and links the schema', () => {
  const readme = read('packages/infra/app/README.md');
  const documented = captures(readme, /^\| `([a-z_]+)` +\|/gm);
  expect(sorted(documented)).toEqual(sorted(Object.keys(service)));
  expect(readme).toContain(
    'https://raw.githubusercontent.com/crvouga-organization/personal/main/packages/infra/app/hosting.schema.json'
  );
  expect(read('.github/workflows/app.yml')).toContain(
    'SCHEMA: packages/infra/app/hosting.schema.json'
  );
});

test('retirement accepts only complete hosting deletions for the caller', () => {
  const repository = 'example/repo';
  const deletion = {
    address: 'module.service["web"].railway_service.this',
    module_address: 'module.service["web"]',
    type: 'railway_service',
    change: { actions: ['delete'], before: { name: 'web' } },
  };
  const review = (changes: unknown[], requested = ['web']) => {
    const plan = {
      variables: {
        repository: { value: repository },
        manifest: { value: { services: { web: {} } } },
      },
      resource_changes: changes,
    };
    const result = Bun.spawnSync(
      [
        'jq',
        '-e',
        '--argjson',
        'requested',
        JSON.stringify(requested),
        '--arg',
        'repository',
        repository,
        '-f',
        'packages/infra/tofu/app-retire/review.jq',
      ],
      { stdin: Buffer.from(JSON.stringify(plan)) }
    );
    expect(result.stderr.toString()).toBe('');
    return result.exitCode;
  };
  expect(review([deletion])).toBe(0);
  expect(review([deletion], ['other'])).toBe(1);
  expect(review([])).toBe(1);
  expect(review([deletion, { ...deletion, type: 'postgresql_schema' }])).toBe(
    1
  );
  expect(
    review([
      deletion,
      { ...deletion, change: { actions: ['delete', 'create'] } },
    ])
  ).toBe(1);
});
