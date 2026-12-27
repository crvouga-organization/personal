/** Check the saved foundation plan before releasing either website object. */
type Change = {
  address: string;
  mode: string;
  change: { actions: string[]; importing?: unknown };
};

const addresses = new Set([
  'cloudflare_dns_record.redirect',
  'cloudflare_ruleset.redirects',
]);

export function checkRedirectTransfer(changes: Change[]): void {
  const managed = changes.filter((item) => item.mode === 'managed');
  const website = managed.filter((item) => addresses.has(item.address));
  if (!website.length) return;
  if (new Set(website.map((item) => item.address)).size !== addresses.size)
    throw new Error(
      'The DNS record and redirect ruleset must leave state together.'
    );
  for (const { address, change } of managed) {
    const required = addresses.has(address) ? 'forget' : 'no-op';
    if (
      change.importing != null ||
      change.actions.length !== 1 ||
      change.actions[0] !== required
    )
      throw new Error(`State-only website transfer refused at ${address}.`);
  }
}

if (import.meta.main) {
  const plan = JSON.parse(await Bun.stdin.text());
  checkRedirectTransfer(plan.resource_changes ?? []);
}
