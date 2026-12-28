import { SQL } from 'bun';
import type { Logger } from '@pkgs/logger';
import type { Config } from './config';
import { step } from './telemetry';

export function database(config: Config): SQL {
  return new SQL({
    url: config.database,
    // Keep one connection across the two minute-spaced maintenance ticks.
    // Release it during longer quiet periods without polling to keep it alive.
    max: 1,
    connectionTimeout: 10,
    idleTimeout: 300,
  });
}

const connecting = new WeakMap<SQL, Promise<void>>();

// Only connection establishment can be retried. Never replay a query, a
// transaction or the rest of a request after an ambiguous failure.
export function connectDatabase(db: SQL, log?: Logger): Promise<void> {
  const pending = connecting.get(db);
  if (pending) return pending;
  const attempt = step('database.connect', async () => {
    try {
      await db.connect();
    } catch (error) {
      if (
        !(error instanceof Error) ||
        !('code' in error) ||
        error.code !== 'ERR_POSTGRES_CONNECTION_TIMEOUT'
      )
        throw error;
      log?.warn('database_connect_retry', { code: error.code, attempt: 2 });
      await db.connect();
    }
  }).finally(() => connecting.delete(db));
  connecting.set(db, attempt);
  return attempt;
}

export function digest(value: string): string {
  return new Bun.CryptoHasher('sha256').update(value).digest('hex');
}

export function random(): string {
  return Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString(
    'base64url'
  );
}
