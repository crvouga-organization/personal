import { afterEach, beforeEach, expect, test } from 'bun:test';
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const PACKAGE = join(import.meta.dir, '..');
const ENTRYPOINT = join(PACKAGE, 'entrypoint.sh');
const TEMPLATE = join(PACKAGE, 'config.template.yaml');
const CLIENT = 'c'.repeat(40);
const MANAGEMENT = 'm'.repeat(40);

let dir = '';
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), 'cliproxy-'));
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

function sh(args: string[], env: Record<string, string>) {
  const result = Bun.spawnSync(['sh', ENTRYPOINT, ...args], {
    env: { PATH: process.env['PATH'] ?? '', ...env },
    stdout: 'pipe',
    stderr: 'pipe',
  });
  return { code: result.exitCode, stderr: result.stderr.toString() };
}

function render(client: string, management: string) {
  const out = join(dir, 'config.yaml');
  const result = sh(['render', TEMPLATE, out], {
    CLIPROXY_FLEET_CLIENT_API_KEY: client,
    CLIPROXY_FLEET_MANAGEMENT_KEY: management,
  });
  return { ...result, text: existsSync(out) ? readFileSync(out, 'utf8') : '' };
}

test('render puts both keys in YAML single quotes', () => {
  const client = `${'a'.repeat(32)}'&\\1$x`;
  const { code, text } = render(client, MANAGEMENT);
  expect(code).toBe(0);
  expect(text).toContain(`    - '${'a'.repeat(32)}''&\\1$x'`);
  expect(text).toContain(`  secret-key: '${MANAGEMENT}'`);
  expect(text).not.toContain('_KEY__');
  expect(text).toContain('auth-dir: /data/auths');
  expect(text).toContain('strategy: fill-first');
});

test('render refuses short or shared keys', () => {
  expect(render('short', MANAGEMENT).code).not.toBe(0);
  expect(render(CLIENT, 'short').code).not.toBe(0);
  expect(render(CLIENT, CLIENT).code).not.toBe(0);
});

// A stand-in restic: snapshots live under $FAKE/<host>, as restic would
// restore them below the target directory. Like restic 0.20, \`snapshots\`
// with a positional \`latest\` that matches nothing exits 1.
const FAKE_RESTIC = `#!/bin/sh
for arg in "$@"; do
  [ "$arg" = latest ] && latest=1
  case "$prev" in --host) host="$arg" ;; --target) target="$arg" ;; esac
  prev="$arg"
done
case "$3" in
  cat) [ -f "$FAKE/reachable" ] ;;
  snapshots) if [ -d "$FAKE/$host" ]; then echo '[{"id":"x"}]'; elif [ -n "$latest" ]; then exit 1; else echo '[]'; fi ;;
  restore) cp -R "$FAKE/$host/." "$target/" ;;
  *) exit 0 ;;
esac
`;

function service(options: { reachable: boolean }) {
  const fake = join(dir, 'fake');
  const bin = join(dir, 'bin');
  const data = join(dir, 'data');
  mkdirSync(fake, { recursive: true });
  mkdirSync(bin, { recursive: true });
  mkdirSync(data, { recursive: true });
  if (options.reachable) writeFileSync(join(fake, 'reachable'), '');
  writeFileSync(join(bin, 'restic'), FAKE_RESTIC);
  chmodSync(join(bin, 'restic'), 0o755);
  const proxy = join(bin, 'proxy');
  writeFileSync(proxy, '#!/bin/sh\nexit 0\n');
  chmodSync(proxy, 0o755);
  const run = () =>
    Bun.spawnSync(['sh', ENTRYPOINT, 'run'], {
      env: {
        PATH: `${bin}:${process.env['PATH'] ?? ''}`,
        FAKE: fake,
        CLIPROXY_DATA: data,
        CLIPROXY_TEMPLATE: TEMPLATE,
        CLIPROXY_BINARY: proxy,
        CLIPROXY_FLEET_CLIENT_API_KEY: CLIENT,
        CLIPROXY_FLEET_MANAGEMENT_KEY: MANAGEMENT,
        CLIPROXY_FLEET_RESTIC_PASSWORD: 'password',
        S3_ENDPOINT: 'https://r2.example',
        S3_BUCKET: 'bucket',
        S3_REGION: 'auto',
        S3_ACCESS_KEY_ID: 'id',
        S3_SECRET_ACCESS_KEY: 'secret',
      },
      stdout: 'pipe',
      stderr: 'pipe',
    });
  const snapshot = (
    host: string,
    path: string,
    files: Record<string, string>
  ) => {
    for (const [name, content] of Object.entries(files)) {
      const file = join(fake, host, path, name);
      mkdirSync(join(file, '..'), { recursive: true });
      writeFileSync(file, content);
    }
  };
  return { data, run, snapshot };
}

test('a first start prefers the newest Railway snapshot', () => {
  const s = service({ reachable: true });
  s.snapshot('cliproxy-railway', s.data, { 'auths/railway.json': '{}' });
  s.snapshot('cliproxy-primary', 'Users/x/recovery/c/payload/state/runtime', {
    'auths/legacy.json': '{}',
  });
  expect(s.run().exitCode).toBe(0);
  expect(existsSync(join(s.data, 'auths/railway.json'))).toBe(true);
  expect(existsSync(join(s.data, 'auths/legacy.json'))).toBe(false);
  expect(existsSync(join(s.data, '.initialized'))).toBe(true);
});

test('a first start falls back to the former manager checkpoint', () => {
  const s = service({ reachable: true });
  s.snapshot('cliproxy-primary', 'Users/x/recovery/c/payload/state/runtime', {
    'auths/claude.json': '{}',
    'auths/claude.cds': '{}',
    'static/management.html': '<html>',
  });
  expect(s.run().exitCode).toBe(0);
  expect(existsSync(join(s.data, 'auths/claude.json'))).toBe(true);
  expect(existsSync(join(s.data, 'auths/claude.cds'))).toBe(true);
  expect(existsSync(join(s.data, 'static/management.html'))).toBe(true);
});

test('a first start refuses to run when the repository is unreachable', () => {
  const s = service({ reachable: false });
  expect(s.run().exitCode).not.toBe(0);
  expect(existsSync(join(s.data, '.initialized'))).toBe(false);
});

test('an initialized volume starts without the repository', () => {
  const s = service({ reachable: false });
  writeFileSync(join(s.data, '.initialized'), '');
  expect(s.run().exitCode).toBe(0);
});
