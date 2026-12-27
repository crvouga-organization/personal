import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parse } from 'yaml';

const read = (path: string) =>
  readFileSync(join(import.meta.dirname, '..', path), 'utf8');
const workflow = parse(read('.github/workflows/hosting.yml'));
const { manifest, build, deploy, edge } = workflow.jobs;
const schema = JSON.parse(
  read('packages/infra/tofu/hosting/hosting.schema.json')
);

test('one closed application contract leaves provider choices here', () => {
  expect(schema.additionalProperties).toBe(false);
  expect(schema.$defs.service.additionalProperties).toBe(false);
  expect(Object.keys(schema.$defs.service.properties).sort()).toEqual([
    'build',
    'env',
    'health_check',
    'health_path',
    'hostname',
    'observability',
    'port',
    'secrets',
  ]);
  expect(schema.$defs.service.properties.build.additionalProperties).toBe(
    false
  );
  expect(schema.$defs.service.required.sort()).toEqual([
    'build',
    'env',
    'port',
  ]);
  expect(JSON.stringify(manifest)).toContain('hosting.schema.json');
  expect(JSON.stringify(manifest)).toContain('manifest.py');
});

test('pull requests and validation-only callers cannot publish or deploy', () => {
  expect(Object.keys(workflow.on)).toEqual(['workflow_call']);
  expect(workflow.permissions).toEqual({ contents: 'read' });
  expect(Object.keys(workflow.jobs).sort()).toEqual([
    'build',
    'deploy',
    'edge',
    'manifest',
  ]);
  expect(JSON.stringify(manifest)).not.toMatch(
    /secrets\.|vault-action|docker\//
  );
  for (const job of [build, deploy, edge]) {
    expect(job.if).toContain('!inputs.validate_only');
    expect(job.if).toContain(
      "github.ref == format('refs/heads/{0}', github.event.repository.default_branch)"
    );
    expect(job.if).toContain(
      "(github.event_name == 'push' || github.event_name == 'workflow_dispatch')"
    );
    expect(job.permissions).toBeUndefined();
  }
  expect(build.needs).toBe('manifest');
  expect(JSON.stringify(build)).not.toMatch(
    /RAILWAY_|PROJECT_STATE_|CLOUDFLARE_|vault-action/
  );
  expect(deploy.if).toContain('!inputs.publish_only');
  expect(deploy.needs).toEqual(['manifest', 'build']);
  expect(deploy.concurrency['cancel-in-progress']).toBe(false);
});

test('only the manifest crosses into the isolated release job', () => {
  const [caller, guard, platform] = deploy.steps;
  expect(caller.with['sparse-checkout']).toBe('/hosting.json');
  expect(caller.with['sparse-checkout-cone-mode']).toBe(false);
  expect(guard.run).toContain('! -L app/hosting.json');
  expect(platform.with.ref).toContain('needs.manifest.outputs.source');
  expect(platform.with.repository).toBe(manifest.steps[1].with.repository);
  expect(platform.with['sparse-checkout']).toBe('packages/infra/tofu/hosting');
  expect(caller.with['persist-credentials']).toBe(false);
  expect(platform.with['persist-credentials']).toBe(false);
  const release = deploy.steps.at(-1);
  expect(JSON.stringify(deploy)).not.toMatch(
    /vault-action|RAILWAY_TOKEN|DATABASE_URL|DOCKER_PASSWORD|review-first/
  );
  expect(release.env.TF_VAR_credential).toContain('secrets.RAILWAY_RELEASE');
  expect(release.run).toContain('use_lockfile: true');
  expect(release.run).toContain('key: "app.tfstate"');
  let index = -1;
  for (const fragment of [
    'tofu init -input=false -lockfile=readonly',
    'tofu plan -input=false -lock-timeout=15m -parallelism=1 -out=app.tfplan',
    'tofu show -json app.tfplan | jq -e -f review.jq',
    'verify.py dns',
    'tofu apply -input=false -lock-timeout=15m -parallelism=1 app.tfplan',
    'verify.py deployment',
  ]) {
    const position = release.run.indexOf(fragment);
    expect(position).toBeGreaterThan(index);
    index = position;
  }
});

test('edge release requires a separate validated build and isolated inputs', () => {
  expect(schema.properties.disabled.const).toBe(true);
  expect(schema.oneOf).toEqual([
    { required: ['services'] },
    { required: ['edge'] },
  ]);
  expect(schema.$defs.edge.additionalProperties).toBe(false);
  for (const job of [build, deploy]) {
    expect(job.if).toContain("needs.manifest.outputs.runtime == 'container'");
  }
  expect(edge.if).toContain("needs.manifest.outputs.runtime == 'edge'");
  expect(edge.if).toContain('!inputs.publish_only');
  expect(edge.needs).toBe('manifest');
  expect(edge.concurrency).toEqual(deploy.concurrency);
  expect(edge.steps[0].with['sparse-checkout']).toBe('/hosting.json');
  expect(edge.steps[2].with.ref).toContain('needs.manifest.outputs.source');
  expect(edge.steps.at(-2).with.name).toBe('edge-build');
  expect(edge.steps.at(-1).run).toContain('bash release.sh');
  expect(JSON.stringify(edge)).not.toMatch(
    /RAILWAY_|DOCKER_|vault-action|secrets\[|toJSON/
  );
  const release = read('packages/infra/tofu/hosting/edge/release.sh');
  let previous = -1;
  for (const step of [
    'plan stage',
    'apply_reviewed stage',
    'inspect_edge.py stage',
    'plan promote',
    'apply_reviewed promote',
    'inspect_edge.py live',
    'plan verify',
  ]) {
    expect(release.indexOf(step)).toBeGreaterThan(previous);
    previous = release.indexOf(step);
  }
});
