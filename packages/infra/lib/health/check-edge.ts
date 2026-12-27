/** Optional, unauthenticated probes for one operator-supplied hosting manifest. */
import schema from "../../tofu/hosting/hosting.schema.json" with { type: "json" };
import { checkCertificate } from "./check-tls.js";
import { asRecord, mapLimit, type HealthContext, type TlsListener } from "./context.js";
import { fail, pass, skip, type CheckResult } from "./report.js";

const MANIFEST = "HOSTING_EDGE_MANIFEST";
const HOSTNAME = new RegExp(schema.$defs.hostname.pattern);
const LISTENERS = schema.$defs.edge.properties.gateway.properties.listeners;
const MAX_REDIRECTS = 4;

function validHost(host: unknown): host is string {
  return typeof host === "string" && host.length <= 253 && HOSTNAME.test(host)
    && !/\.(localhost|local|internal|home\.arpa)$/.test(host);
}

function inZone(host: unknown, zone: string): boolean {
  return validHost(host) && (host === zone || host.endsWith(`.${zone}`));
}

function parseListeners(values: unknown): TlsListener[] | undefined {
  if (!Array.isArray(values) || values.length < LISTENERS.minItems || values.length > LISTENERS.maxItems) return;
  const { minimum, maximum } = LISTENERS.items.properties.port;
  const ports = new Set<number>();
  const listeners: TlsListener[] = [];
  for (const value of values) {
    const listener = asRecord(value);
    const { port, starttls } = listener;
    if (typeof port !== "number" || !Number.isInteger(port) || port < minimum || port > maximum || ports.has(port)) return;
    if (starttls !== undefined && starttls !== "postgres") return;
    if (Object.keys(listener).some((key) => key !== "port" && key !== "starttls")) return;
    ports.add(port);
    listeners.push({ port, starttls });
  }
  return listeners;
}

async function checkHttps(ctx: HealthContext, zone: string): Promise<CheckResult> {
  const name = `https://${zone}/`;
  const signal = AbortSignal.timeout(ctx.options.timeoutMs);
  try {
    let url = new URL(name);
    for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
      const response = await ctx.fetch(url.href, {
        redirect: "manual", credentials: "omit", tls: { rejectUnauthorized: true }, signal,
      });
      await response.body?.cancel();
      if (response.ok) return pass(name, `HTTP ${response.status}`);
      const location = response.headers.get("location");
      if (![301, 302, 303, 307, 308].includes(response.status) || !location) return fail(name, `HTTP ${response.status}`);
      url = new URL(location, url);
      if (url.protocol !== "https:" || url.port || url.username || url.password || !inZone(url.hostname, zone)) {
        return fail(name, "Unsafe HTTPS redirect");
      }
    }
    return fail(name, "Too many HTTPS redirects");
  } catch {
    // Never echo a redirect URL or response body into a potentially public report.
    return fail(name, signal.aborted ? "HTTPS probe timed out" : "HTTPS request or redirect failed");
  }
}

export async function checkEdge(ctx: HealthContext): Promise<readonly CheckResult[]> {
  const path = ctx.env[MANIFEST]?.trim();
  if (!path) return [skip(MANIFEST, "Set HOSTING_EDGE_MANIFEST to the path of one edge hosting manifest")];
  let manifest: ReturnType<typeof asRecord>;
  try {
    manifest = asRecord(JSON.parse(ctx.readFile(path)));
  } catch {
    return [fail(MANIFEST, "Cannot read or parse the hosting manifest")];
  }
  if (manifest.disabled === true) return [skip(MANIFEST, "Hosting is disabled for this manifest")];
  if (manifest.disabled !== undefined || manifest.services !== undefined || !manifest.edge) {
    return [fail(MANIFEST, "Expected an enabled edge hosting manifest")];
  }

  // Validate every network target before connecting, including the apex-first zone contract.
  const { zone, domains, gateway } = asRecord(manifest.edge);
  const { hostname, listeners } = asRecord(gateway);
  if (!validHost(zone) || !Array.isArray(domains) || domains[0] !== zone
    || new Set(domains).size !== domains.length || !domains.every((host) => inZone(host, zone))) {
    return [fail(MANIFEST, "Expected distinct in-zone domains with the zone apex first")];
  }
  if (!validHost(hostname) || hostname !== `${hostname.split(".")[0]}.${zone}` || domains.includes(hostname)) {
    return [fail(MANIFEST, "Expected a dedicated gateway hostname directly under the zone")];
  }
  const targets = parseListeners(listeners);
  if (!targets) return [fail(MANIFEST, "Invalid or duplicate gateway listeners")];

  const [tls, https, gatewayTls] = await Promise.all([
    checkCertificate(ctx, zone),
    checkHttps(ctx, zone),
    mapLimit(targets, 4, (target) => checkCertificate(ctx, hostname, target)),
  ]);
  return [tls, https, ...gatewayTls];
}
