import { expect, test } from 'bun:test';
import {
  existsSync,
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { runInNewContext } from 'node:vm';
import { parse } from 'yaml';
const read = (path: string) =>
  parse(readFileSync(join(import.meta.dirname, '..', path), 'utf8'));
const workflow = read('.github/workflows/ci.yml');
const deploy = read('.github/workflows/deploy.yml');
const maintenance = read('.github/workflows/maintenance.yml');

test('PR and merge queue checks always report, including documentation-only changes', () => {
  expect(workflow.on.pull_request).toEqual({});
  expect(workflow.on.merge_group).toEqual({});
  expect(workflow.jobs.check.name).toBe('Check');
  expect(workflow.jobs.check.if).toBe('always()');
  expect(workflow.jobs.fleet).toBeUndefined();
  expect(workflow.jobs.Required).toBeUndefined();
  expect(workflow.jobs.changes.needs).toBeUndefined();
});

test('no repository can call CI or publish through this platform', () => {
  expect(workflow.on.workflow_call).toBeUndefined();
  expect(workflow.jobs.publish).toBeUndefined();
  expect(deploy.on.repository_dispatch).toBeUndefined();
  expect(
    existsSync(join(import.meta.dirname, '../.github/workflows/publish.yml'))
  ).toBe(false);
});

test('the repository check validates the supplied Vault inputs and fails closed on main', () => {
  const step = workflow.jobs.repository.steps.find(
    (s: { run?: string }) => s.run === 'bun run check:vault-inputs'
  );
  expect(step.env.TF_VAR_vault_inputs).toBe('${{ secrets.TOFU_VAULT_INPUTS }}');
  expect(step.env.VAULT_INPUTS_REQUIRED).toBe(
    "${{ github.event_name == 'push' }}"
  );
  expect(step.env.VAULT_INPUTS_STRICT).toBe(
    "${{ needs.changes.outputs.vault_inputs == 'true' }}"
  );
  const check = (input: string, required: boolean) =>
    Bun.spawnSync([process.execPath, 'scripts/vault-inputs-check.ts'], {
      cwd: join(import.meta.dirname, '..'),
      env: {
        TF_VAR_vault_inputs: input,
        VAULT_INPUTS_REQUIRED: String(required),
        VAULT_INPUTS_STRICT: 'true',
      },
    });
  expect(check('', false).exitCode).toBe(0);
  expect(check('', true).exitCode).toBe(1);
  const incomplete = check(
    JSON.stringify({ secrets: { dev: {}, prd: { TOKEN: 'do-not-log' } } }),
    true
  );
  expect(incomplete.exitCode).toBe(1);
  expect(incomplete.stderr.toString()).toContain('missing required fields');
  expect(incomplete.stderr.toString()).not.toContain('do-not-log');
});

test('optional integrations cannot suppress core checks or require production credentials', () => {
  const optional = workflow.jobs.optional.steps.filter((s: { name: string }) =>
    /optional/i.test(s.name)
  );
  expect(optional).toHaveLength(2);
  for (const step of optional) expect(step['continue-on-error']).toBe(true);
  expect(optional[0].with.optional).toBe('true');
  expect(JSON.stringify(workflow.jobs.packages.env)).not.toContain('secrets.');
});

test('deployment requires successful checks on a main push and cannot cancel active mutations', () => {
  expect(workflow.jobs.deploy.needs).toEqual(['check', 'slow']);
  expect(workflow.jobs.deploy.if).toContain("github.event_name == 'push'");
  expect(workflow.jobs.deploy.if).toContain("github.ref == 'refs/heads/main'");
  expect(deploy.jobs.deploy.if).toContain("github.ref == 'refs/heads/main'");
  expect(deploy.jobs.deploy.concurrency).toEqual({
    group: 'production',
    'cancel-in-progress': false,
  });
  const steps = deploy.jobs.deploy.steps;
  const index = (name: string) =>
    steps.findIndex((s: { name: string }) => s.name === name);
  expect(index('Check deployment credentials')).toBeLessThan(
    index('Publish Vault')
  );
  expect(index('Check deployment credentials')).toBeLessThan(
    index('Apply foundation')
  );
  expect(index('Apply foundation')).toBeLessThan(index('Apply bootstrap'));
  expect(index('Apply bootstrap')).toBeLessThan(index('Deploy auth'));
  expect(index('Deploy auth')).toBeLessThan(index('Apply vault'));
  expect(index('Publish service images')).toBeLessThan(
    index('Deploy services')
  );
  expect(index('Deploy services')).toBeLessThan(index('Check public services'));
  expect(index('Smoke test')).toBe(-1);
  const probe = steps[index('Check deployment credentials')];
  expect(probe.run).toBe('bun scripts/ci/deploy-preflight.ts');
  // Room to wait out Railway's hourly API quota.
  expect(probe['timeout-minutes']).toBe(70);
  expect(probe.if).toBe("steps.plan.outputs.apply == 'true'");
  expect(
    steps.some(
      (step: { uses?: string }) =>
        step.uses === './.github/actions/integration-vault-secrets'
    )
  ).toBe(false);
});

test('deployment refuses failed, skipped or cancelled fast and slow gates', () => {
  const condition = workflow.jobs.deploy.if;
  // GitHub otherwise inserts success(), which includes skipped ancestors even
  // when the direct Check and Slow checks gates both succeeded.
  expect(condition).toContain('!cancelled()');
  for (const check of ['success', 'failure', 'skipped', 'cancelled'])
    for (const slow of ['success', 'failure', 'skipped', 'cancelled'])
      for (const cancelled of [false, true])
        for (const event of ['push', 'pull_request', 'workflow_dispatch'])
          for (const ref of ['refs/heads/main', 'refs/heads/feature']) {
            const actual = runInNewContext(condition, {
              cancelled: () => cancelled,
              success: () => false,
              needs: { check: { result: check }, slow: { result: slow } },
              github: { event_name: event, ref },
            });
            expect(actual).toBe(
              !cancelled &&
                check === 'success' &&
                slow === 'success' &&
                event === 'push' &&
                ref === 'refs/heads/main'
            );
          }
});

test('health remains read-only and repair runs only through an explicit main-branch manual task', () => {
  const health = maintenance.jobs.health;
  const prepared = health.steps.filter(
    (s: { uses?: string }) => s.uses === './.github/actions/tofu'
  );
  expect(prepared.map((s: { with: { root: string } }) => s.with.root)).toEqual([
    'foundation',
    'bootstrap',
    'vault',
    'services',
  ]);
  for (const step of prepared) expect(step.with.mode).toBe('prepare');
  expect(JSON.stringify(health)).not.toMatch(/\bapply\b/);
  expect(maintenance.jobs.repair.if).toBe(
    "github.event_name == 'workflow_dispatch' && inputs.task == 'vault-inputs' && github.ref == 'refs/heads/main'"
  );
  expect(maintenance.jobs.repair.concurrency).toEqual(
    deploy.jobs.deploy.concurrency
  );
  for (const name of ['Plan', 'Apply'])
    expect(
      read('.github/actions/tofu/action.yml').runs.steps.find(
        (s: { name: string }) => s.name === name
      ).if
    ).toBe("inputs.mode == 'apply'");
});

test('all core gates are retained across independent validation jobs', () => {
  const steps = Object.values(workflow.jobs).flatMap(
    (job: any) => job.steps ?? []
  );
  const runs = steps.map((s: { run?: string }) => s.run ?? '').join('\n');
  for (const command of [
    'bun run ci:format',
    'bun run check:agents',
    'bun run check:llms',
    'bun run check:scripts',
    'bash packages/infra/tofu/check.sh',
    'bunx turbo run tc lint',
    'bunx turbo run test build',
  ])
    expect(runs).toContain(command);
  expect(read('.github/actions/setup/action.yml').runs.steps.at(-1).run).toBe(
    'bun install --frozen-lockfile'
  );
  expect(workflow.jobs.packages.env.TURBO_CACHE).toBe('local:rw');
});

test('slow lanes skip PR pushes and gate deploy and release on main', () => {
  expect(workflow.jobs.auth.if).toContain(
    "github.event_name != 'pull_request'"
  );
  expect(workflow.jobs.slow.if).toContain(
    "github.event_name != 'pull_request'"
  );
  expect(workflow.jobs.slow.needs).toEqual(['changes', 'auth']);
  expect(workflow.jobs.personal_cli_release).toBeUndefined();
  expect(workflow.jobs.slow.steps[0].run).toBe(
    workflow.jobs.check.steps[0].run
  );
});

test('main, merge-queue and manual runs never cancel or replace each other', () => {
  expect(workflow.concurrency.group).toContain('github.run_id');
  expect(workflow.concurrency['cancel-in-progress']).toBe(
    "${{ github.event_name == 'pull_request' }}"
  );
});

test('validation preserves the protected main branch constraints', () => {
  const script = workflow.jobs.repository.steps.find(
    (step: { name: string }) => step.name === 'Check branches'
  ).run;
  for (const [base, head, expected] of [
    ['main', 'feature', 0],
    ['refs/heads/main', 'refs/heads/gh-readonly-queue/main/pr-1', 0],
    ['other', 'feature', 1],
    ['main', 'main', 1],
  ]) {
    expect(
      Bun.spawnSync(['bash', '-c', script], {
        env: { ...process.env, BASE_REF: String(base), HEAD_REF: String(head) },
      }).exitCode
    ).toBe(Number(expected));
  }
});

test('renamed hosting root keeps the existing shared state while auth retains its explicit instance key', () => {
  const step = read('.github/actions/tofu/action.yml').runs.steps.find(
    (step: { name: string }) => step.name === 'Configure backend and inputs'
  );
  const directory = mkdtempSync(join(tmpdir(), 'hosting-backend-'));
  try {
    for (const [root, stateKey, expected] of [
      ['services', '', 'fleet.tfstate'],
      ['auth', 'auth-production', 'auth-production.tfstate'],
    ]) {
      mkdirSync(join(directory, 'packages/infra/tofu', root!), {
        recursive: true,
      });
      const result = Bun.spawnSync(
        [
          'bash',
          '-c',
          step.run.replaceAll(
            '/tmp/tofu-backend.json',
            join(directory, 'shared-backend.json')
          ),
        ],
        {
          cwd: directory,
          env: {
            ...process.env,
            TOFU_ROOT: root!,
            TOFU_STATE_KEY: stateKey!,
            TOFU_MODE: 'prepare',
            TF_VAR_cloudflare_account_id: 'test-account',
            GITHUB_ENV: join(directory, 'job-env'),
          },
        }
      );
      expect(result.exitCode).toBe(0);
      const backend = JSON.parse(
        readFileSync(
          join(directory, 'packages/infra/tofu', root!, 'backend.backend.json'),
          'utf8'
        )
      );
      expect(backend.key).toBe(expected);
      expect(backend.use_lockfile).toBe(true);
      expect(backend.bucket).toBe('crvouga-tofu-state');
    }
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});
