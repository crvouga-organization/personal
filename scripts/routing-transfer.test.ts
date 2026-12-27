import { expect, test } from 'bun:test';

const args = {
  repository: 'example/repo',
  service: 'web',
  host: 'web.example.com',
  zone: 'zone',
  traffic: 'traffic',
  verification: 'verification',
  binding: 'domain',
  source: 'original',
  environment: 'production',
};

function item(type: string, action: string, before: Record<string, string>) {
  return {
    mode: 'managed',
    address: `module.service["web"].${type}`,
    change: { actions: [action], before },
  };
}

const records = [
  item('cloudflare_dns_record.traffic', 'forget', {
    id: args.traffic,
    type: 'CNAME',
    zone_id: args.zone,
    name: args.host,
  }),
  item('cloudflare_dns_record.verification', 'forget', {
    id: args.verification,
    type: 'TXT',
    zone_id: args.zone,
    name: '_railway-verify.' + args.host,
  }),
  item('railway_custom_domain.this', 'delete', {
    id: args.binding,
    domain: args.host,
    service_id: args.source,
    environment_id: args.environment,
  }),
];

function review(changes: unknown[], extra: object = {}, inputs = args) {
  const result = Bun.spawnSync(
    [
      'jq',
      '-e',
      '-f',
      'packages/infra/tofu/app-release/review.jq',
      ...Object.entries(inputs).flatMap(([key, value]) => [
        '--arg',
        key,
        value,
      ]),
    ],
    {
      stdin: Buffer.from(
        JSON.stringify({
          errored: false,
          variables: {
            repository: { value: args.repository },
            manifest: { value: { services: { web: { hostname: args.host } } } },
          },
          resource_changes: changes,
          ...extra,
        })
      ),
    }
  );
  expect(result.stderr.toString()).toBe('');
  return result.exitCode === 0;
}

test('a routing transfer releases exactly two DNS records and one binding', () => {
  expect(review(records)).toBe(true);
  for (const key of Object.keys(args))
    expect(review(records, {}, { ...args, [key]: 'different' })).toBe(false);
  expect(review(records.slice(1))).toBe(false);
  expect(review([...records, item('railway_service.this', 'delete', {})])).toBe(
    false
  );
  expect(review(records, { resource_drift: [records[0]] })).toBe(false);
  expect(review(records, { errored: true })).toBe(false);
  for (const actions of [['delete'], ['create', 'delete'], ['update']]) {
    const changed = structuredClone(records);
    changed[0]!.change.actions = actions;
    expect(review(changed)).toBe(false);
  }
});
