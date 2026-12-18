import { expect, test } from "bun:test";
import { CLI_PROXY_SERVICE_ID, checkCliProxyAuthentication } from "./check-cliproxy.js";
import { CONFIG, fakeContext, fakeFetch, statusOf } from "./fixtures.test-support.js";

const web = CONFIG.services[0]!;
const config = {
  ...CONFIG,
  services: [...CONFIG.services, { ...web, id: CLI_PROXY_SERVICE_ID, hostname: "cli-proxy.example.dev" }],
};
const URL = "https://cli-proxy.example.dev/v1/models";
const run = (status: number) =>
  checkCliProxyAuthentication(fakeContext({ config, fetch: fakeFetch({ [URL]: { status } }) }));

test("the proxy passes only when it refuses a request without a client key", async () => {
  expect(statusOf(await run(401), "cli-proxy authentication")).toBe("pass");
  expect(statusOf(await run(200), "cli-proxy authentication")).toBe("fail");
  expect(statusOf(await run(502), "cli-proxy authentication")).toBe("fail");
});

test("no proxy in the inventory means no check", async () => {
  expect(await checkCliProxyAuthentication(fakeContext())).toEqual([]);
});
