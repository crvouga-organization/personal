import { expect, test } from 'bun:test';
import type { SQL } from 'bun';
import { Hono } from 'hono';
import { connectDatabase } from './db';
import { rateLimit } from './limits';
import type { Dependencies } from './types';

function timeout() {
  return Object.assign(new Error('handshake timed out'), {
    code: 'ERR_POSTGRES_CONNECTION_TIMEOUT',
  });
}

test('concurrent requests share one reconnect and the next request rechecks the pool', async () => {
  let attempts = 0;
  const db = {
    async connect() {
      if (++attempts === 1) throw timeout();
      return db;
    },
  } as unknown as SQL;
  await Promise.all([connectDatabase(db), connectDatabase(db)]);
  expect(attempts).toBe(2);
  await connectDatabase(db);
  expect(attempts).toBe(3);
});

test('a second timeout fails closed and does not poison future attempts', async () => {
  let attempts = 0;
  const db = {
    async connect() {
      if (++attempts <= 2) throw timeout();
      return db;
    },
  } as unknown as SQL;
  await expect(connectDatabase(db)).rejects.toMatchObject({
    operation: 'database.connect',
    cause: { code: 'ERR_POSTGRES_CONNECTION_TIMEOUT' },
  });
  expect(attempts).toBe(2);
  await connectDatabase(db);
  expect(attempts).toBe(3);
});

test('a rejected database credential is never retried', async () => {
  let attempts = 0;
  const db = {
    async connect() {
      attempts++;
      throw Object.assign(new Error('login failed'), { errno: '28P01' });
    },
  } as unknown as SQL;
  await expect(connectDatabase(db)).rejects.toMatchObject({
    cause: { errno: '28P01' },
  });
  expect(attempts).toBe(1);
});

test('admission retries the handshake but never replays a failed write', async () => {
  let attempts = 0;
  let writes = 0;
  const db = ((query: string | TemplateStringsArray) => {
    if (typeof query === 'string') return query;
    writes++;
    throw timeout();
  }) as unknown as SQL;
  db.connect = async () => {
    if (++attempts === 1) throw timeout();
    return db;
  };
  const app = new Hono();
  app.use('*', rateLimit({ db, config: { schema: 'test' } } as Dependencies));
  app.onError((_error, c) => c.text('unavailable', 503));
  app.get('*', (c) => c.text('ok'));
  expect((await app.request('/health/live')).status).toBe(200);
  expect(attempts).toBe(0);
  expect((await app.request('/auth/login')).status).toBe(503);
  expect(attempts).toBe(2);
  expect(writes).toBe(1);
});
