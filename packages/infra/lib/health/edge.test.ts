import { expect, mock, test } from "bun:test";
import { once } from "node:events";
import { createServer, type AddressInfo } from "node:net";
import { checkEdge } from "./check-edge.js";
import type { HealthContext } from "./context.js";
import { fakeContext, fakeFetch, NOW } from "./fixtures.test-support.js";
import { createHealthContext } from "./ports.js";
import { selectGroups } from "./run.js";

const zone = "example.test";
const url = `https://${zone}/`;
const alias = `www.${zone}`;
const gateway = { hostname: `gateway.${zone}`, listeners: [{ port: 1024 }, { port: 65535, starttls: "postgres" }] } as const;
const edge = { zone, domains: [zone, alias], gateway };

function fixture(overrides: Partial<HealthContext> = {}): HealthContext {
  return fakeContext({
    env: { HOSTING_EDGE_MANIFEST: "hosting.json" },
    readFile: () => JSON.stringify({ edge }),
    ...overrides,
  });
}

test("edge skips an unset or disabled manifest without probing", async () => {
  const readFile = mock(() => JSON.stringify({ disabled: true, edge }));
  const certificate = mock(fakeContext().certificate);
  const seen: string[] = [];
  const ctx = fixture({ readFile, certificate, fetch: fakeFetch({}, seen) });
  const [group] = selectGroups(["edge"], []);
  expect(await group!.run({ ...ctx, env: {} })).toMatchObject([{ name: "HOSTING_EDGE_MANIFEST", status: "skip" }]);
  expect(readFile).not.toHaveBeenCalled();
  expect(await checkEdge(ctx)).toMatchObject([{ status: "skip", detail: expect.stringContaining("disabled") }]);
  expect(readFile).toHaveBeenCalledWith("hosting.json");
  expect(certificate).not.toHaveBeenCalled();
  expect(seen).toEqual([]);
});

test("validates the entire target set before any connection", async () => {
  const certificate = mock(fakeContext().certificate);
  const seen: string[] = [];
  const fetch = fakeFetch({}, seen);
  const invalid = [
    ...["127.0.0.1", "private.localhost", "invalid..test", "https://invalid.test"].map((host) => ({
      zone: host, domains: [host], gateway: { ...gateway, hostname: `gateway.${host}` },
    })),
    { domains: [alias, zone] }, { domains: [zone, zone] },
    { domains: [zone, `other${zone}`] }, { domains: [zone, `-bad.${zone}`] },
    ...[zone, alias, `other${zone}`, `a.b.${zone}`, `a@b.${zone}`, `a.${zone}/`]
      .map((hostname) => ({ gateway: { ...gateway, hostname } })),
    ...[[], [{ port: 443 }], [{ port: 65536 }], [{ port: 1024.5 }], [{ port: "1024" }],
      [{ port: 1024, starttls: "other" }], [{ port: 1024 }, { port: 1024, starttls: "postgres" }],
      Array.from({ length: 33 }, (_, index) => ({ port: index + 1024 }))]
      .map((listeners) => ({ gateway: { ...gateway, listeners } })),
  ];
  const files = [
    "malformed", "{}", JSON.stringify({ edge, services: {} }), JSON.stringify({ edge, disabled: "true" }),
    ...invalid.map((fields) => JSON.stringify({ edge: { ...edge, ...fields } })),
  ];
  for (const file of files) {
    const results = await checkEdge(fixture({ readFile: () => file, certificate, fetch }));
    expect(results).toMatchObject([{ status: "fail" }]);
    expect(JSON.stringify(results)).not.toContain(file);
  }
  expect(certificate).not.toHaveBeenCalled();
  expect(seen).toEqual([]);
});

test("checks apex TLS and HTTPS and each listener with its declared protocol", async () => {
  const certificate = mock(fakeContext().certificate);
  const fetch = Object.assign(mock(fakeFetch({
    [url]: { status: 301, headers: { location: "/next" } },
    [`${url}next`]: { status: 308, headers: { location: `https://${alias}/` } },
  })), { preconnect: mock() });
  const results = await checkEdge(fixture({ certificate, fetch }));
  expect(results.map((r) => r.status)).toEqual(["pass", "pass", "pass", "pass"]);
  expect(certificate.mock.calls).toEqual([
    [zone, undefined],
    [gateway.hostname, gateway.listeners[0]],
    [gateway.hostname, gateway.listeners[1]],
  ]);
  expect(fetch.mock.calls.map(([target]) => target)).toEqual([url, `${url}next`, `https://${alias}/`]);
  const signal = fetch.mock.calls[0]![1]!.signal;
  expect(signal).toBeInstanceOf(AbortSignal);
  for (const [, init] of fetch.mock.calls) {
    expect(init?.signal).toBe(signal);
    expect(init).toMatchObject({ redirect: "manual", credentials: "omit", tls: { rejectUnauthorized: true } });
  }
});

test("rejects unsafe redirects without requesting or printing their targets", async () => {
  for (const location of [`//other${zone}/`, `//${zone}.test/`, `http://${zone}/`, `https://u@${zone}/`, `https://${zone}:8443/`]) {
    const seen: string[] = [];
    const fetch = fakeFetch({ [url]: { status: 302, headers: { location } } }, seen);
    const results = await checkEdge(fixture({ fetch }));
    expect(results[1]?.status).toBe("fail");
    expect(JSON.stringify(results)).not.toContain(location);
    expect(seen).toEqual([url]);
  }
});

test("bounds redirect loops and reports independent HTTP, certificate and listener failures", async () => {
  const seen: string[] = [];
  const loop = fakeFetch({ [url]: { status: 302, headers: { location: "/" } } }, seen);
  expect((await checkEdge(fixture({ fetch: loop })))[1]?.status).toBe("fail");
  expect(seen).toHaveLength(5);
  const results = await checkEdge(fixture({
    fetch: fakeFetch({ [url]: { status: 503 } }),
    certificate: async (_, listener) => {
      if (listener?.starttls) throw new Error("TLS refused");
      return { validTo: new Date(NOW.getTime() + (listener ? 1 : -1) * 86400000) };
    },
  }));
  expect(results.map((r) => r.status)).toEqual(["fail", "fail", "warn", "fail"]);
  expect(results[3]?.name).toBe(`${gateway.hostname}:65535`);
});

test("PostgreSQL sends only SSLRequest before acceptance and never falls back to plain TCP", async () => {
  const requests: string[] = [];
  const server = createServer((socket) => socket.once("data", (data) => {
    requests.push(data.toString("hex"));
    socket.end("N");
  }));
  server.listen(0, "localhost");
  try {
    await once(server, "listening");
    const ctx = createHealthContext(fixture());
    const { port } = server.address() as AddressInfo;
    await expect(ctx.certificate("localhost", { port, starttls: "postgres" })).rejects.toThrow("TLS refused");
    expect(requests).toEqual(["0000000804d2162f"]);
  } finally {
    server.close();
  }
});
