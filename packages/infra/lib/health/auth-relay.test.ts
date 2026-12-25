import { expect, test } from 'bun:test';
import type { InfraConfig } from '../schema.js';
import { checkAuthRelay } from './check-auth-relay.js';
import { CONFIG, fakeContext, fakeFetch, statusOf, type Routes } from './fixtures.test-support.js';

const production = {
  hostname: 'auth.example.dev', realm: 'projects', vault_config: 'prd',
  google_client_id_key: 'GOOGLE_ID', google_client_secret_key: 'GOOGLE_SECRET',
  database_schema: 'auth_production', console_database_schema: 'auth_relay_production', setup_token_key: 'SETUP_TOKEN', signing_key_generations: { initial: { active: true, priority: 200 } },
};
const config = { ...CONFIG, auth_relay: { enabled: true, status: 'preproduction', instances: { production } } };
const credentials = { SETUP_TOKEN: 'setup-secret', AUTH_RELAY_DATABASE_URL: 'test-db', AUTH_CONSOLE_CLIENT_ID: 'console', AUTH_CONSOLE_CLIENT_SECRET: 'console-secret', AUTH_MANAGER_CLIENT_ID: 'manager', AUTH_MANAGER_CLIENT_SECRET: 'manager-secret', GOOGLE_ID: 'test-id', GOOGLE_SECRET: 'do-not-print-this-test-secret' };
const issuer = `https://${production.hostname}/realms/${production.realm}`;
const discovery = { issuer, token_endpoint: `${issuer}/protocol/openid-connect/token`, jwks_uri: `${issuer}/protocol/openid-connect/certs`, code_challenge_methods_supported: ['S256'] };

function context(doc = discovery) {
  const routes: Record<string, Routes[string]> = {};
  const base = `https://${production.hostname}`;
  const id = `${base}/realms/${production.realm}`;
  routes[`${base}/health/ready`] = { status: 200 };
  routes[`${id}/.well-known/openid-configuration`] = { body: { issuer: id, token_endpoint: `${id}/protocol/openid-connect/token`, jwks_uri: `${id}/protocol/openid-connect/certs`, code_challenge_methods_supported: ['S256'] } };
  routes[`${id}/protocol/openid-connect/certs`] = { body: { keys: [{ kid: 'key-1', use: 'sig' }] } };
  routes[`${issuer}/.well-known/openid-configuration`] = { body: doc };
  return fakeContext({ config, kv: async () => ({ ok: true, data: credentials }), fetch: fakeFetch(routes) });
}

test('an undeclared relay skips without making live requests', async () => {
  expect((await checkAuthRelay(fakeContext()))[0]?.status).toBe('skip');
});
test('staged deployment still verifies the Vault environment without probing undeployed hosts', async () => {
  const reads: string[] = [];
  const seen: string[] = [];
  const ctx = context();
  const results = await checkAuthRelay({ ...ctx,
    config: { ...config, auth_relay: { ...config.auth_relay, enabled: false } },
    kv: async (name) => { reads.push(name); return { ok: true, data: credentials }; },
    fetch: fakeFetch({}, seen),
  });
  expect(reads).toEqual(['prd']);
  expect(seen).toEqual([]);
  expect(statusOf(results, 'production credentials')).toBe('pass');
  expect(statusOf(results, 'auth-relay')).toBe('skip');
  expect(JSON.stringify(results)).not.toContain(credentials.GOOGLE_SECRET);
});
test('missing and blank credentials fail in the correct environment; injected environment values cannot mask missing Vault values', async () => {
  const ctx = context();
  const results = await checkAuthRelay({ ...ctx, env: credentials,
    kv: async () => ({ ok: true, data: { GOOGLE_SECRET: '  ' } }),
  });
  expect(statusOf(results, 'production credentials')).toBe('fail');
  const detail = results.find((result) => result.name === 'production credentials')!.detail;
  expect(detail).toContain('secret/data/personal/prd');
  expect(detail).toContain('GOOGLE_ID');
  expect(detail).toContain('GOOGLE_SECRET');
  expect(JSON.stringify(results)).not.toContain(credentials.GOOGLE_SECRET);
});
test('unavailable Vault access skips, a missing document fails, and thrown errors never expose secrets', async () => {
  const ctx = context();
  for (const [unverifiable, expected] of [[true, 'skip'], [false, 'fail']] as const) {
    const results = await checkAuthRelay({ ...ctx, kv: async () => ({ ok: false, unverifiable, reason: credentials.GOOGLE_SECRET }) });
    expect(statusOf(results, 'production credentials')).toBe(expected);
    expect(JSON.stringify(results)).not.toContain(credentials.GOOGLE_SECRET);
  }
  const results = await checkAuthRelay({ ...ctx, kv: async () => { throw new Error(credentials.GOOGLE_SECRET); } });
  expect(statusOf(results, 'production credentials')).toBe('fail');
  expect(JSON.stringify(results)).not.toContain(credentials.GOOGLE_SECRET);
});
test('invalid isolation, Vault mapping and signing-key configuration fails before external reads', async () => {
  for (const instance of [
    { ...production, hostname: 'not a hostname' },
    { ...production, vault_config: 'unknown' },
    { ...production, setup_token_key: ' ' },
    { ...production, console_database_schema: production.database_schema },
    { ...production, signing_key_generations: {} },
    { ...production, google_client_secret_key: production.google_client_id_key },
  ]) {
    const invalid: InfraConfig = { ...config, auth_relay: { ...config.auth_relay, instances: { production: instance } } };
    const results = await checkAuthRelay({ ...context(), config: invalid,
      kv: async () => { throw new Error('no reads expected'); },
    });
    expect(results).toHaveLength(1);
    expect(statusOf(results, 'auth-relay configuration')).toBe('fail');
  }
});
test('expected discovery and keys pass; a foreign issuer fails', async () => {
  expect(statusOf(await checkAuthRelay(context()), 'production')).toBe('pass');
  expect(statusOf(await checkAuthRelay(context({ ...discovery, issuer: 'https://attacker.test' })), 'production')).toBe('fail');
});
test('missing PKCE support and broker outages fail', async () => {
  expect(statusOf(await checkAuthRelay(context({ ...discovery, code_challenge_methods_supported: [] })), 'production')).toBe('fail');
  expect(statusOf(await checkAuthRelay({ ...context(), fetch: fakeFetch({}) }), 'production')).toBe('fail');
});

test('enabled relay requires console and database secrets in Vault without leaking values', async () => {
  const ctx = context();
  const results = await checkAuthRelay({ ...ctx, kv: async () => ({ ok: true, data: { ...credentials, AUTH_MANAGER_CLIENT_SECRET: ' ' } }) });
  expect(statusOf(results, 'production credentials')).toBe('fail');
  expect(JSON.stringify(results)).toContain('AUTH_MANAGER_CLIENT_SECRET');
  expect(JSON.stringify(results)).not.toContain(credentials.AUTH_CONSOLE_CLIENT_SECRET);
});

test('a staged relay does not require credentials that are projected only once live', async () => {
  const ctx = context();
  const results = await checkAuthRelay({ ...ctx,
    config: { ...config, auth_relay: { ...config.auth_relay, live: false } },
    kv: async () => ({ ok: true, data: { GOOGLE_ID: 'id', GOOGLE_SECRET: 'secret', SETUP_TOKEN: 'setup' } }),
  });
  expect(statusOf(results, 'production credentials')).toBe('pass');
});

test('disabled relay still fails missing runtime credentials before local dev attempts startup', async () => {
  const ctx = context();
  const results = await checkAuthRelay({ ...ctx,
    config: { ...config, auth_relay: { ...config.auth_relay, enabled: false } },
    kv: async () => ({ ok: true, data: { GOOGLE_ID: 'id', GOOGLE_SECRET: 'secret', SETUP_TOKEN: 'setup' } }),
  });
  expect(statusOf(results, 'production credentials')).toBe('fail');
  const detail = results.find((result) => result.name === 'production credentials')!.detail;
  for (const key of ['AUTH_RELAY_DATABASE_URL', 'AUTH_CONSOLE_CLIENT_ID', 'AUTH_CONSOLE_CLIENT_SECRET', 'AUTH_MANAGER_CLIENT_ID', 'AUTH_MANAGER_CLIENT_SECRET'])
    expect(detail).toContain(key);
});
