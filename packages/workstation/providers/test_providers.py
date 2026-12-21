"""Offline tests: throwaway home folders and a fake `codex`, no network or real settings."""
import base64, json, os, plistlib, subprocess, sys, tempfile, time, unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import codex_logins as logins
import install
import provider_config

SECOND = dict(email='second@example.com', home='.codex-accounts/second', shadow=True)
FAKE_CODEX = r'''import json, os, sys
from pathlib import Path
home = Path(os.environ['CODEX_HOME'])
if sys.argv[1] == 'login':
    print('   \x1b[94mABCD-12345\x1b[0m', flush=True)
    (home / 'auth.json').write_text(os.environ['FAKE_AUTH'])
    sys.exit(0)
for line in sys.stdin:
    m = json.loads(line)
    if m.get('id') == 1: print(json.dumps(dict(id=1, result={})), flush=True)
    if m.get('id') == 2:
        error = os.environ.get('FAKE_ERROR')
        print(json.dumps(dict(id=2, error=dict(message=error)) if error else
              dict(id=2, result=dict(rateLimits=dict(primary=dict(usedPercent=7))))), flush=True)
'''

def auth(email):
    body = base64.urlsafe_b64encode(json.dumps(dict(email=email)).encode()).decode().rstrip('=')
    return json.dumps(dict(tokens=dict(id_token='h.%s.s' % body)))

def entry(name, config=None, **extra):
    return dict(dict(driver='codex', displayName='Codex — ' + name, enabled=True), **dict(extra, **({'config': config} if config else {})))

class Home(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.bin = self.home / 'bin'; self.bin.mkdir()
        (self.bin / 'codex').write_text('#!%s\n' % sys.executable + FAKE_CODEX); (self.bin / 'codex').chmod(0o755)
        env = mock.patch.dict(os.environ, HOME=str(self.home), PATH='%s:%s' % (self.bin, os.environ['PATH']))
        env.start(); self.addCleanup(env.stop)
        reg = mock.patch.dict(logins.LOGINS, codex=SECOND); reg.start(); self.addCleanup(reg.stop)
        self.settings, self.baseline = self.machine(self.home)
        self.login = self.home / SECOND['home']

    def machine(self, home):
        rows = dict(
            codex=entry(SECOND['email'], dict(setupMode='managed'), environment=[
                dict(name='CODEX_SQLITE_HOME', value=str(home / '.codex'), sensitive=False)]),
            codex_2=entry('main@example.com', dict(setupMode='existing')))
        settings = home / '.t3/userdata/settings.json'; baseline = home / '.local/share/t3-provider-policy/providers.json'
        for p, d in ((settings, dict(other=1, providerInstances=rows)), (baseline, rows)):
            p.parent.mkdir(parents=True); p.write_text(json.dumps(d))
        return settings, baseline

    def signed_in(self, text):
        self.login.mkdir(parents=True, exist_ok=True); (self.login / 'auth.json').write_text(text)

    def loaded_by_t3(self):
        (self.home / '.codex/sessions').mkdir(parents=True)
        (self.login / 'sessions').symlink_to(self.home / '.codex/sessions')

    def reconcile(self):
        r = subprocess.run([sys.executable, '-B', str(HERE / 'reconcile.py')], capture_output=True, text=True)
        return json.loads(r.stdout)

class Logins(Home):
    def test_broken_logins_never_change_settings(self):
        before = self.settings.read_bytes()
        self.assertEqual(logins.inspect('codex', SECOND, True)['state'], 'missing')
        for text, state in ((auth('main@example.com'), 'wrong account'), ('{', 'signed out')):
            self.signed_in(text)
            self.assertEqual(logins.inspect('codex', SECOND, True)['state'], state)
        self.assertEqual(self.settings.read_bytes(), before)

    def test_heal_is_idempotent_and_agrees_with_the_policy(self):
        self.signed_in(auth(SECOND['email'])); self.loaded_by_t3()
        first = logins.inspect('codex', SECOND, True)
        self.assertEqual((first['state'], first['detail']), ('ok', '7% used'))
        self.assertEqual(first['changed'], ['providers.json', 'settings.json'])
        self.assertEqual(logins.inspect('codex', SECOND, True)['changed'], [])
        data = json.loads(self.settings.read_text())
        self.assertEqual(data['providerInstances']['codex']['config'],
                         dict(setupMode='existing', shadowHomePath=str(self.login)))
        self.assertEqual(data['providerInstances']['codex_2'], entry('main@example.com', dict(setupMode='existing')))
        self.assertEqual(data['other'], 1)
        status = self.reconcile()
        self.assertEqual((status['changes'], status['review']), ([], []))

    def test_check_does_not_write(self):
        self.signed_in(auth(SECOND['email'])); before = self.settings.read_bytes()
        self.assertEqual(logins.inspect('codex', SECOND, False)['state'], 'unknown')
        self.assertEqual(self.settings.read_bytes(), before)

    def test_only_auth_failures_ask_for_sign_in(self):
        self.signed_in(auth(SECOND['email'])); self.loaded_by_t3()
        for error, state in (('failed: 401 Unauthorized', 'signed out'), ('authentication required', 'signed out'),
                             ('503 Service Unavailable', 'unknown'), ('connection timed out', 'unknown')):
            with mock.patch.dict(os.environ, FAKE_ERROR=error):
                self.assertEqual(logins.inspect('codex', SECOND, True)['state'], state, error)

    def test_sign_in_installs_only_the_expected_account(self):
        with mock.patch.dict(os.environ, FAKE_AUTH=auth('main@example.com')), mock.patch('builtins.print') as out:
            self.assertFalse(logins.sign_in('codex')['done'])
            self.assertIn('ABCD-12345', str(out.call_args_list))
        self.assertFalse((self.login / 'auth.json').exists())
        with mock.patch.dict(os.environ, FAKE_AUTH=auth(SECOND['email'])), mock.patch('builtins.print'):
            self.assertTrue(logins.sign_in('codex')['done'])
        self.assertEqual((self.login / 'auth.json').stat().st_mode & 0o777, 0o600)
        self.assertEqual(list((self.home / '.codex-accounts').glob('.staging-*')), [])

class Policy(Home):
    def test_missing_provider_is_restored(self):
        data = json.loads(self.settings.read_text()); del data['providerInstances']['codex_2']
        self.settings.write_text(json.dumps(data))
        self.assertIn('restored codex_2', self.reconcile()['changes'])
        self.assertEqual(self.reconcile()['changes'], [])

    def test_hub_copies_an_approved_provider_to_other_machines(self):
        other = self.home / 'other'; other_settings, _ = self.machine(other)
        for s, b in ((self.settings, self.baseline),):
            row = dict(driver='claudeAgent', displayName='Claude — new', enabled=True, config=dict(homePath=str(self.home / 'x')))
            d = json.loads(s.read_text()); d['providerInstances']['claude_new'] = row; s.write_text(json.dumps(d))
            d = json.loads(b.read_text()); d['claude_new'] = row; b.write_text(json.dumps(d))
        env = dict(os.environ, T3_HUB_HOSTS=json.dumps([dict(name=n, home=str(h)) for n, h in (('a', self.home), ('b', other))]))
        def hub():
            r = subprocess.run([sys.executable, '-B', str(HERE / 'hub.py')], capture_output=True, text=True, env=env)
            self.assertEqual(r.returncode, 0, r.stderr); return json.loads(r.stdout)
        self.assertEqual(hub()['added'], ['b claude_new'])
        self.assertEqual(json.loads(other_settings.read_text())['providerInstances']['claude_new']['config']['homePath'], str(other / 'x'))
        self.assertEqual(hub()['added'], [])

    def test_hub_never_copies_or_records_private_values(self):
        other = self.home / 'other'; other_settings, _ = self.machine(other)
        row = dict(driver='claudeAgent', displayName='Claude — new', enabled=True, environment=[
            dict(name='API_TOKEN', value='private-value', sensitive=True)])
        d = json.loads(self.settings.read_text()); d['providerInstances']['claude_new'] = row; self.settings.write_text(json.dumps(d))
        d = json.loads(self.baseline.read_text()); d['claude_new'] = row; self.baseline.write_text(json.dumps(d))
        env = dict(os.environ, T3_HUB_HOSTS=json.dumps([dict(name=n, home=str(h)) for n, h in (('a', self.home), ('b', other))]))
        r = subprocess.run([sys.executable, '-B', str(HERE / 'hub.py')], capture_output=True, text=True, env=env)
        self.assertEqual(json.loads(r.stdout)['blankFields'], ['b claude_new: API_TOKEN'])
        state = self.home / '.local/share/t3-provider-policy'
        written = r.stdout + r.stderr + ''.join(p.read_text() for p in state.glob('hub-*'))
        written += ''.join(p.read_bytes().decode('utf-8', 'replace') for p in other.rglob('*') if p.is_file())
        self.assertIn('API_TOKEN', written)
        self.assertNotIn('private-value', written)

class Setup(Home):
    def test_schedules_run_tracked_files(self):
        for label in install.JOBS:
            args = plistlib.loads(install.plist(label))['ProgramArguments']
            self.assertTrue(Path(args[2]).is_file()); self.assertEqual(Path(args[2]).parent, HERE)

    def test_config_is_validated(self):
        path = self.home / 'providers.json'
        with mock.patch.dict(os.environ, WORKSTATION_PROVIDERS=str(path)):
            with self.assertRaises(SystemExit):
                provider_config.load()
            path.write_text((HERE / 'config.example.json').read_text())
            self.assertEqual(provider_config.load()['hosts'][0], 'local')
            for bad in (dict(hosts=['-oProxyCommand=x'], codexLogins={}),
                        dict(hosts=[], codexLogins=dict(codex=dict(email='a', home='../x', shadow=True)))):
                path.write_text(json.dumps(bad))
                with self.assertRaises(SystemExit):
                    provider_config.load()

if __name__ == '__main__':
    unittest.main()
