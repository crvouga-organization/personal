import { expect, test } from 'bun:test';
import { imageBuilds, publishImages } from './publish';
import {
  loadServicesConfig,
  deployableServices,
} from '../../packages/infra/lib/services';
// The platform hosts no deployable services any more; inject two so image
// publishing is still exercised.
const config: ReturnType<typeof loadServicesConfig> = {
  ...loadServicesConfig(),
  services: [
    ...loadServicesConfig().services,
    ...['first', 'second'].map((id) => ({
      id,
      kind: 'railway' as const,
      hostname: `${id}.chrisvouga.dev`,
      port: 8080,
      dockerfile: `packages/${id}/Dockerfile`,
      build_context: `packages/${id}`,
      github_repo: 'crvouga-organization/personal',
      source_code_url: `https://github.com/crvouga-organization/personal/tree/main/packages/${id}`,
    })),
  ],
};
const ids = deployableServices(config)
  .slice(0, 2)
  .map((s) => s.id);

test('all image inputs validate before any build starts and select isolated cache tags', () => {
  expect(() =>
    imageBuilds(config, [...ids, 'missing-service'], 'revision')
  ).toThrow('not locally publishable');
  expect(() => imageBuilds(config, [ids[0]!, ids[0]!], 'revision')).toThrow(
    'distinct'
  );
  expect(() => imageBuilds(config, ids, 'bad\nrevision')).toThrow(
    'Invalid image revision'
  );
  const builds = imageBuilds(config, ids, 'fixture-revision');
  for (const build of builds) {
    expect(build.args.join(' ')).toContain(
      '--platform linux/amd64 --push --provenance=false --pull'
    );
    expect(build.args.join(' ')).toContain(`${build.id}:latest`);
    expect(build.args.join(' ')).toContain(`${build.id}:fixture-revision`);
    expect(build.args.join(' ')).toContain(
      `${build.id}:buildcache,mode=max,ignore-error=true`
    );
    expect(build.args).not.toContain('--no-cache-filter');
  }
  expect(
    imageBuilds(config, ids, 'revision', true).every(
      (build) =>
        build.args.includes('--no-cache-filter') &&
        build.args[build.args.indexOf('--no-cache-filter') + 1] === 'build'
    )
  ).toBe(true);
});

test('publishing overlaps two builds and waits for both to finish', async () => {
  const builds = [
    { id: 'first', args: [] as string[] },
    { id: 'second', args: [] as string[] },
  ];
  const started: string[] = [];
  const completed: string[] = [];
  let release!: () => void;
  const ready = new Promise<void>((resolve) => {
    release = resolve;
  });
  await publishImages(builds, async ({ id }) => {
    started.push(id);
    if (started.length === 2) release();
    await ready;
    completed.push(id);
  });
  expect(started).toEqual(['first', 'second']);
  expect(completed.sort()).toEqual(['first', 'second']);
});

test('publication failures stop queued builds, await active work and fail deployment', async () => {
  const builds = [
    { id: 'failing', args: [] as string[] },
    { id: 'active', args: [] as string[] },
    { id: 'must-not-start', args: [] as string[] },
  ];
  const started: string[] = [];
  let finished = false;
  await expect(
    publishImages(builds, async ({ id }) => {
      started.push(id);
      if (id === 'failing') throw new Error('fixture failure');
      await new Promise((resolve) => setTimeout(resolve, 10));
      finished = true;
    })
  ).rejects.toThrow('deployment cannot continue');
  expect(started).toEqual(['failing', 'active']);
  expect(finished).toBe(true);
});

test('service image builds pass no Docker secrets', () => {
  for (const build of imageBuilds(config, ids, 'revision')) {
    expect(build.args).not.toContain('--secret');
  }
});
