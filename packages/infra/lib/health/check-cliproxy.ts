/**
 * The CLI proxy holds signed-in provider accounts, so its API must refuse a
 * request without the client key. The generic service probe only proves the
 * process answers; this proves authentication is on. Read-only: one
 * unauthenticated GET, no key is ever sent.
 */
import { errorMessage, type HealthContext } from "./context.js";
import { fail, pass, type CheckResult } from "./report.js";

export const CLI_PROXY_SERVICE_ID = "cli-proxy";
const CHECK = "cli-proxy authentication";

export async function checkCliProxyAuthentication(ctx: HealthContext): Promise<readonly CheckResult[]> {
  const service = ctx.config.services.find((candidate) => candidate.id === CLI_PROXY_SERVICE_ID);
  if (!service?.hostname) return [];
  const url = `https://${service.hostname}/v1/models`;
  try {
    const res = await ctx.fetch(url, {
      method: "GET",
      redirect: "manual",
      signal: AbortSignal.timeout(ctx.options.timeoutMs),
    });
    if (res.status === 401) return [pass(CHECK, `${url} → HTTP 401 without a client key`)];
    return [fail(CHECK, `${url} → HTTP ${res.status} without a client key; expected 401`)];
  } catch (err) {
    return [fail(CHECK, `${url} → ${errorMessage(err)}`)];
  }
}
