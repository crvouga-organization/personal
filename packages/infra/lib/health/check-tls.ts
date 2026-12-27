/**
 * Every public hostname presents a trusted certificate that is not about to
 * expire. An expired or untrusted certificate fails the verified handshake.
 */
import { errorMessage, mapLimit, type HealthContext, type TlsListener } from "./context.js";
import { fail, pass, warn, type CheckResult } from "./report.js";
import { httpsHostnames } from "./targets.js";

const CONCURRENCY = 8;
const DAY_MS = 24 * 60 * 60 * 1000;

export async function checkCertificate(ctx: HealthContext, hostname: string, listener?: TlsListener): Promise<CheckResult> {
  const name = listener ? `${hostname}:${listener.port}` : hostname;
  try {
    const cert = await ctx.certificate(hostname, listener);
    const daysLeft = Math.floor((cert.validTo.getTime() - ctx.now().getTime()) / DAY_MS);
    const expiry = cert.validTo.toISOString().slice(0, 10);
    if (daysLeft < 0) return fail(name, `certificate expired ${expiry}`);
    if (daysLeft < ctx.options.certificateWarnDays) {
      return warn(name, `certificate expires in ${daysLeft} day(s) (${expiry}); renewal has not happened`);
    }
    return pass(name, `valid until ${expiry} (${daysLeft} days)`);
  } catch (err) {
    return fail(name, `TLS handshake failed: ${errorMessage(err)}`);
  }
}

export async function checkTls(ctx: HealthContext): Promise<readonly CheckResult[]> {
  return mapLimit(httpsHostnames(ctx.config), CONCURRENCY, (hostname) => checkCertificate(ctx, hostname));
}
