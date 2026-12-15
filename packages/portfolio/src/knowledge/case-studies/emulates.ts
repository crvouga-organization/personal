import type { CaseStudy } from './types';

const REPO = 'https://github.com/crvouga-organization/emulates';

export const EMULATES_CASE_STUDY: CaseStudy = {
  projectId: 'emulates',
  slug: 'emulates',
  title: 'emulates: emulating vendor APIs faithfully',
  subline:
    'Stateful API tests check responses against vendor contracts and compare behavior with live sandboxes.',
  description:
    'How emulates keeps stateful emulators of third-party APIs honest: contract-driven random walks, self-parity in CI, and live parity against vendor sandboxes.',
  problem: [
    'Software that takes payments, sends email or stores files through third-party services is hard to test end to end. Real sandboxes are slow, rate-limited and need credentials that CI should not hold. Hand-written stubs are fast, but they drift from the real API, so tests pass against behavior that does not exist.',
  ],
  constraints: [
    'A test that passes against an emulator has to mean what a test against the vendor means.',
    'It must run in CI with no credentials and no network.',
    'Parallel tests must not see each other’s state, and a failing run must replay exactly.',
    'It has to scale across many vendors without a hand-written stub per endpoint.',
  ],
  design: [
    'Install one npm package and import the services a test needs, such as emulates/stripe. Each runtime keeps its own state. Create a customer through the Stripe SDK and the next list request includes it.',
    'Tests can reset state, restore snapshots, advance a virtual clock and inject failures. A fleet runs multiple emulators together.',
  ],
  correctness: [
    'The parity runner uses fast-check to generate random, stateful sequences of API calls from each contract. In CI, with no credentials, two independent emulator instances must agree after every call, and every response must conform to the contract. With sandbox keys, the same walk runs against the vendor’s sandbox and a fresh emulator, and responses are compared once volatile ids, timestamps and tokens are stripped. A failure shrinks to the smallest sequence that still fails and prints a seed that replays it.',
    'SDK tests send requests through real client libraries. Database tests compare SQL behavior with SQLite and PostgreSQL.',
  ],
  outcome: [
    'The public catalog documents supported operations and gaps for each service.',
  ],
  differently: [
    'Self-parity can miss behavior that both instances get wrong. Stripe is in the weekly live tier. The Junction check is manual because its sandbox trial expired.',
    'I would show the most recent successful sandbox comparison beside each service so readers can judge how current the evidence is.',
  ],
  links: [
    { label: 'emulates source on GitHub', href: REPO },
    {
      label: 'emulates documentation',
      href: 'https://emulates.dev/',
    },
    {
      label: 'Testing and parity guide',
      href: `${REPO}/blob/main/docs/TESTING.md`,
    },
    {
      label: 'Parity runner',
      href: `${REPO}/tree/main/packages/parity/runner`,
    },
    {
      label: 'Service catalog and operation coverage',
      href: 'https://emulates.dev/services',
    },
  ],
  hero: {
    src: '/emulates-screenshot.optimized.webp',
    alt: 'emulates homepage with links to browse in-process emulators and create a hosted fleet',
    width: 1400,
    height: 788,
  },
};
