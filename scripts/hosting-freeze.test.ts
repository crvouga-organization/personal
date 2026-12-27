import { expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { parse } from 'yaml';
import { loadServicesConfig } from '../packages/infra/lib/services';

const workflow = parse(
  readFileSync(join(import.meta.dir, '../.github/workflows/app.yml'), 'utf8')
);
const { manifest, retire } = workflow.jobs;
const gate = manifest.steps.find((step: { id?: string }) => step.id === 'read');

test('historical hosting cannot acquire new allocations or callers', () => {
  const config = loadServicesConfig();
  expect(config.applications).toEqual({
    workflow: '.github/workflows/app.yml',
    state_bucket: ['crvouga', 'application', 'state'].join('-'),
    ref: 'refs/heads/main',
    default_branches: ['main', 'master'],
  });
  expect(
    config.postgres?.projects.map(({ id, purpose }) => [id, purpose])
  ).toEqual([['openbao', 'openbao-storage']]);
  expect(
    config.object_stores?.map(({ id, namespaces, key_prefix }) => [
      id,
      namespaces,
      key_prefix,
    ])
  ).toEqual([
    ['development', ['dev'], undefined],
    ['production', ['prd'], undefined],
  ]);
  expect(Object.keys(config.auth_relay?.instances ?? {})).toEqual([
    'production',
  ]);
  expect([...(config.observability?.ingest_scopes ?? [])].sort()).toEqual([
    'logs:write',
    'metrics:write',
    'traces:write',
  ]);
});

test('the retirement login exports only its five backend inputs', () => {
  const logins = retire.steps.filter((step: { uses?: string }) =>
    step.uses?.startsWith('hashicorp/vault-action@')
  );
  expect(logins).toHaveLength(1);
  const login = logins[0].with;
  expect(login.role).toBe(['app', 'deploy'].join('-'));
  const path = ['secret', 'data', 'platform', 'deployer'].join('/');
  expect(login.secrets.trim().split(/\s*;\s*/)).toEqual([
    `${path} STATE_BUCKET | STATE_BUCKET`,
    `${path} STATE_ENDPOINT | STATE_ENDPOINT`,
    `${path} STATE_ACCESS_KEY_ID | AWS_ACCESS_KEY_ID`,
    `${path} STATE_SECRET_ACCESS_KEY | AWS_SECRET_ACCESS_KEY`,
    `${path} STATE_PASSPHRASE | TF_VAR_state_passphrase`,
  ]);
});

function run(event: string, ref: string, names = '') {
  const dir = mkdtempSync(join(tmpdir(), 'hosting-freeze-'));
  const file = join(dir, 'hosting.json');
  const output = join(dir, 'output');
  try {
    writeFileSync(file, JSON.stringify({ services: { web: {}, worker: {} } }));
    writeFileSync(output, '');
    const result = Bun.spawnSync(['bash', '-c', gate.run], {
      env: {
        PATH: process.env.PATH,
        MANIFEST: file,
        GITHUB_OUTPUT: output,
        DEFAULT_BRANCH: 'stable',
        EVENT: event,
        REF: ref,
        RETIRE_SERVICES: names,
      },
    });
    return [result.exitCode, readFileSync(output, 'utf8').trim()];
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('legacy callers can validate but cannot allocate hosting', () => {
  expect(Object.keys(workflow.jobs).sort()).toEqual(['manifest', 'retire']);
  expect(workflow.permissions).toEqual({ contents: 'read' });
  expect(manifest.permissions).toBeUndefined();
  expect(JSON.stringify(manifest)).not.toMatch(
    /vault-action|docker\/|secrets\./
  );
  expect(run('pull_request', 'refs/pull/42/merge')).toEqual([0, '']);
  expect(run('push', 'refs/heads/feature')).toEqual([0, '']);
  for (const event of ['push', 'workflow_dispatch'])
    expect(run(event, 'refs/heads/stable')).toEqual([1, '']);
});

test('only manual retirement of every service can reach the privileged job', () => {
  const all = '["worker","web"]';
  const branch = 'refs/heads/stable';
  expect(run('workflow_dispatch', branch, all)).toEqual([0, 'retire=true']);
  expect(run('push', branch, all)).toEqual([1, '']);
  expect(run('workflow_dispatch', 'refs/heads/other', all)).toEqual([1, '']);
  for (const names of [
    '[',
    'null',
    '{}',
    '[]',
    '["web"]',
    '["web","web"]',
    '["worker","other"]',
  ])
    expect(run('workflow_dispatch', branch, names)).toEqual([1, '']);
  expect(retire.needs).toBe('manifest');
  expect(retire.if).toContain("needs.manifest.outputs.retire == 'true'");
  expect(retire.if).toContain("github.event_name == 'workflow_dispatch'");
  expect(retire.if).toContain('github.event.repository.default_branch');
  expect(retire.env.ROOT).toBe('platform/packages/infra/tofu/app-retire');
  const plan = retire.steps.find(
    (step: { name: string }) => step.name === 'Plan'
  );
  expect(plan.run).toContain('show -json app.tfplan');
  expect(plan.run).toContain('-f "$ROOT/review.jq"');
  expect(retire.steps.at(-1).run).toContain(
    'apply -input=false -lock-timeout=15m -parallelism=1 app.tfplan'
  );
});
