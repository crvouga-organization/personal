import { expect, test } from 'bun:test';
import { checkRedirectTransfer } from './redirect-transfer';

const change = (address: string, ...actions: string[]) => ({
  address,
  mode: 'managed',
  change: { actions },
});
const record = 'cloudflare_dns_record.redirect';
const rules = 'cloudflare_ruleset.redirects';
const handoff = [change(record, 'forget'), change(rules, 'forget')];

test('release both website objects without any provider writes', () => {
  checkRedirectTransfer([
    ...handoff,
    change('cloudflare_zone.primary', 'no-op'),
    { ...change('data.cloudflare_zones.active', 'read'), mode: 'data' },
  ]);
  for (const unsafe of [
    [change(record, 'forget')],
    [change(record, 'forget'), change(rules, 'delete')],
    [change(record, 'create', 'delete'), change(rules, 'forget')],
    [...handoff, change('cloudflare_zone.primary', 'update')],
    [...handoff, change('cloudflare_zone.primary', 'forget')],
    [
      ...handoff,
      { ...change('other'), change: { actions: ['no-op'], importing: {} } },
    ],
  ]) {
    expect(() => checkRedirectTransfer(unsafe)).toThrow();
  }
});

test('normal plans have neither website address after transfer', () => {
  checkRedirectTransfer([change('cloudflare_zone.primary', 'update')]);
  expect(() => checkRedirectTransfer([change(record, 'create')])).toThrow();
});
