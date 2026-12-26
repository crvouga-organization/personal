import { expect, test } from 'bun:test';
import { discoverWithRetry } from './startup-discovery';

test('startup discovery retries refused and 503 failures until identity answers', async () => {
  const failures = [
    Object.assign(new Error('connect ECONNREFUSED'), { code: 'ECONNREFUSED' }),
    Object.assign(new Error('bootstrapping'), { status: 503 }),
  ];
  let attempts = 0;
  const retries: number[] = [];
  const result = await discoverWithRetry(
    async () => {
      attempts++;
      const failure = failures.shift();
      if (failure) throw failure;
      return 'configuration';
    },
    {
      sleep: async () => {},
      onRetry: (_error, attempt) => {
        retries.push(attempt);
      },
    }
  );
  expect(result).toBe('configuration');
  expect(attempts).toBe(3);
  expect(retries).toEqual([1, 2]);
});

test('startup discovery backs off and gives up at the deadline', async () => {
  let clock = 0;
  const sleeps: number[] = [];
  const error = new Error('identity down');
  let attempts = 0;
  await expect(
    discoverWithRetry(
      async () => {
        attempts++;
        throw error;
      },
      {
        deadlineMs: 10_000,
        initialDelayMs: 1000,
        maxDelayMs: 5000,
        now: () => clock,
        sleep: async (ms) => {
          sleeps.push(ms);
          clock += ms;
        },
      }
    )
  ).rejects.toBe(error);
  expect(attempts).toBeGreaterThan(1);
  // Delays double from the initial delay; the last is capped by the
  // remaining deadline, so the deadline is not overshot.
  expect(sleeps).toEqual([1000, 2000, 4000, 3000]);
  expect(clock).toBe(10_000);
});

test('startup discovery does not retry a success', async () => {
  let attempts = 0;
  await expect(
    discoverWithRetry(async () => {
      attempts++;
      return 42;
    })
  ).resolves.toBe(42);
  expect(attempts).toBe(1);
});
