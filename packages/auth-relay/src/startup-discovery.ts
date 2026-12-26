// Startup discovery must survive a sleeping private identity service.
// Railway wakes the identity service only when the gateway contacts it,
// and Keycloak then needs ~15s to bootstrap before discovery answers. A
// single attempt exits on the first ECONNREFUSED/503, so Railway burned
// all restart retries in seconds while identity was still starting.
// Retry with backoff until the deadline, then fail so Railway restarts
// with a fresh window.
export const STARTUP_DISCOVERY_DEADLINE_MS = 120_000;

export async function discoverWithRetry<T>(
  work: () => PromiseLike<T>,
  options: {
    deadlineMs?: number;
    initialDelayMs?: number;
    maxDelayMs?: number;
    now?: () => number;
    sleep?: (ms: number) => PromiseLike<unknown>;
    onRetry?: (error: unknown, attempt: number) => void;
  } = {}
): Promise<T> {
  const {
    deadlineMs = STARTUP_DISCOVERY_DEADLINE_MS,
    initialDelayMs = 1000,
    maxDelayMs = 5000,
    now = () => Date.now(),
    sleep = (ms: number) =>
      new Promise<void>((resolve) => setTimeout(resolve, ms)),
  } = options;
  return retryLoop(work, {
    deadlineMs,
    initialDelayMs,
    maxDelayMs,
    now,
    sleep,
    onRetry: options.onRetry,
  });
}

async function retryLoop<T>(
  work: () => PromiseLike<T>,
  options: {
    deadlineMs: number;
    initialDelayMs: number;
    maxDelayMs: number;
    now: () => number;
    sleep: (ms: number) => PromiseLike<unknown>;
    onRetry: ((error: unknown, attempt: number) => void) | undefined;
  }
): Promise<T> {
  const startedAt = options.now();
  let delayMs = options.initialDelayMs;
  for (let attempt = 1; ; attempt++) {
    try {
      return await work();
    } catch (error) {
      const remainingMs = options.deadlineMs - (options.now() - startedAt);
      if (remainingMs <= 0) throw error;
      options.onRetry?.(error, attempt);
      await options.sleep(Math.min(delayMs, remainingMs));
      delayMs = Math.min(delayMs * 2, options.maxDelayMs);
    }
  }
}
