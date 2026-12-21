#!/usr/bin/python3
"""Keep every Codex CLI login healthy on every machine (runs on the manager Mac).

  personal workstation providers check          report only
  personal workstation providers heal           report, and repair T3 settings (hourly)
  personal workstation providers login [host..] heal, then sign in only where a login is broken

Every command is safe to rerun. Each machine has its own login: renewing a copied
one can sign the other copies out. A login is installed only after its email matches.
"""
import base64, copy, fcntl, json, os, re, select, shlex, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# Provider id -> {email, home, shadow}. Shadow homes share ~/.codex but keep their own auth.json.
LOGINS = {}
BROKEN = ('missing', 'wrong account', 'signed out')
AUTH_ERROR = re.compile(r'\b401\b|unauthori[sz]ed|refresh token|sign(ed)? in again|log ?in again|not logged in|authentication required|token_(expired|invalidated|revoked)', re.I)

# ---------------------------------------------------------------- on each machine

def auth_email(path):
    part = json.loads(path.read_text())['tokens']['id_token'].split('.')[1]
    return json.loads(base64.urlsafe_b64decode(part + '=' * (-len(part) % 4))).get('email')

def replace(path, data, expected):
    fd, name = tempfile.mkstemp(dir=str(path.parent))
    try:
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
        if path.is_symlink() or path.read_bytes() != expected:
            raise RuntimeError('concurrent change to ' + path.name)
        os.replace(name, str(path))
    finally:
        if os.path.exists(name):
            os.unlink(name)

def heal_settings(key, login):
    """Point the T3 entry at the CLI login. The policy baseline moves with it."""
    H = Path.home()
    want = {'setupMode': 'existing', 'shadowHomePath': str(H / login['home'])}
    changed = []
    for path, rows in ((H / '.local/share/t3-provider-policy/providers.json', lambda d: d),
                       (H / '.t3/userdata/settings.json', lambda d: d['providerInstances'])):
        raw = path.read_bytes()
        data = json.loads(raw)
        row = rows(data).get(key)
        if row is None:
            continue  # the provider policy restores missing entries
        if row.get('driver') != 'codex' or login['email'] not in (row.get('displayName') or ''):
            raise RuntimeError('unexpected T3 entry ' + key)
        cfg = copy.deepcopy(row.get('config') or {})
        if all(cfg.get(k) == v for k, v in want.items()) and not cfg.get('homePath'):
            continue
        cfg.update(want)
        cfg.pop('homePath', None)
        row['config'] = cfg
        backup = path.with_name(path.name + '.backup-codex-logins')
        if not backup.exists():
            backup.write_bytes(raw)
        replace(path, (json.dumps(data, ensure_ascii=False, indent=2) + '\n').encode(), raw)
        changed.append(path.name)
    return changed

def probe(home):
    """Ask OpenAI for the limits, which is what T3 needs to be able to do."""
    env = dict(os.environ, CODEX_HOME=str(home), CODEX_SQLITE_HOME=str(Path.home() / '.codex'))
    p = subprocess.Popen(['codex', 'app-server'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, env=env)
    buf = b''
    def call(i, method, params=None):
        nonlocal buf
        msg = dict(id=i, method=method)
        if params is not None:
            msg['params'] = params
        p.stdin.write(json.dumps(msg).encode() + b'\n'); p.stdin.flush()
        end = time.time() + 30
        while time.time() < end:
            while b'\n' in buf:
                line, buf = buf.split(b'\n', 1)
                m = json.loads(line)
                if m.get('id') == i and 'method' not in m:
                    return m
            if select.select([p.stdout], [], [], 1)[0]:
                chunk = os.read(p.stdout.fileno(), 65536)
                if not chunk:
                    break
                buf += chunk
        raise RuntimeError('codex did not answer')
    try:
        call(1, 'initialize', {'clientInfo': {'name': 'codex-logins', 'version': '1'}})
        p.stdin.write(b'{"method":"initialized"}\n'); p.stdin.flush()
        m = call(2, 'account/rateLimits/read')
        if 'error' in m:
            text = str(m['error'].get('message'))
            return ('signed out' if AUTH_ERROR.search(text) else 'unknown'), text[:160]
        w = m['result']['rateLimits'].get('primary') or {}
        return 'ok', '%s%% used' % w.get('usedPercent', '?')
    finally:
        p.kill(); p.wait()

def inspect(key, login, repair):
    home = Path.home() / login['home']
    auth = home / 'auth.json'
    out = dict(key=key, email=login['email'], state='ok', detail='', changed=[])
    if not auth.is_file():
        out['state'] = 'missing'
        return out
    try:
        found = auth_email(auth)
    except Exception:
        out.update(state='signed out', detail='unreadable login file')
        return out
    if found != login['email']:
        out.update(state='wrong account', detail='signed in as %s' % found)
        return out
    if login['shadow']:
        if repair:
            out['changed'] = heal_settings(key, login)
        # Codex must not run here before T3 links the shared files, or it creates conflicting ones.
        end = time.time() + (45 if repair else 0)
        while not (home / 'sessions').is_symlink() and time.time() < end:
            time.sleep(1)
        if not (home / 'sessions').is_symlink():
            out.update(state='unknown', detail='T3 has not loaded this login yet')
            return out
    try:
        out['state'], out['detail'] = probe(home)
    except Exception as e:
        out.update(state='unknown', detail=str(e)[:160])
    return out

def sign_in(key):
    login = LOGINS[key]
    dest = Path.home() / login['home']
    root = Path.home() / '.codex-accounts'
    root.mkdir(mode=0o700, exist_ok=True)
    for old in root.glob('.staging-*'):
        if time.time() - old.stat().st_mtime > 3600:
            shutil.rmtree(str(old), ignore_errors=True)
    stage = Path(tempfile.mkdtemp(prefix='.staging-', dir=str(root)))
    try:
        p = subprocess.Popen(['codex', 'login', '--device-auth'], stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                             env=dict(os.environ, CODEX_HOME=str(stage)))
        last = ''
        for line in p.stdout:
            line = re.sub(r'\x1b\[[0-9;]*m', '', line).strip()
            last = line or last
            code = re.fullmatch(r'[A-Z0-9]{4}-[A-Z0-9]{4,6}', line)
            if code:
                print(json.dumps(dict(code=line)), flush=True)
        if p.wait() != 0 or not (stage / 'auth.json').is_file():
            return dict(done=False, detail=last[:160] or 'sign-in did not finish')
        found = auth_email(stage / 'auth.json')
        if found != login['email']:
            return dict(done=False, detail='signed in as %s, expected %s; nothing changed' % (found, login['email']))
        dest.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(str(stage / 'auth.json'), 0o600)
        os.replace(str(stage / 'auth.json'), str(dest / 'auth.json'))
        return dict(done=True, detail='')
    finally:
        shutil.rmtree(str(stage), ignore_errors=True)

def agent(args):
    LOGINS.update(json.loads(args[0]))
    args = args[1:]
    os.umask(0o077)
    h = str(Path.home())
    os.environ['PATH'] = ':'.join([h + '/.local/bin', h + '/.local/share/mise/shims',
                                   '/opt/homebrew/bin', os.environ.get('PATH', '/usr/bin:/bin')])
    if args[0] == 'login':
        print(json.dumps(sign_in(args[1])), flush=True)
    else:
        rows = []
        for key, login in LOGINS.items():
            try:
                rows.append(inspect(key, login, args[0] == 'heal'))
            except Exception as e:
                rows.append(dict(key=key, email=login['email'], state='unknown', detail=str(e)[:160], changed=[]))
        print(json.dumps(rows), flush=True)

# ---------------------------------------------------------------- on the manager

def command(host, args):
    tail = ['-', '--agent', json.dumps(LOGINS)] + args
    if host == 'local':
        return ['/usr/bin/python3'] + tail
    return ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', '-o', 'ServerAliveInterval=20',
            host, '/usr/bin/python3 ' + ' '.join(shlex.quote(a) for a in tail)]

def survey(mode, hosts):
    src = Path(__file__).resolve().read_text()
    def one(host):
        try:
            r = subprocess.run(command(host, [mode]), input=src, capture_output=True, text=True, timeout=240)
            return host, json.loads(r.stdout.strip().splitlines()[-1])
        except Exception:
            return host, None
    with ThreadPoolExecutor(len(hosts)) as pool:
        return dict(pool.map(one, hosts))

def show(result):
    for host, rows in result.items():
        if rows is None:
            print('%-17s unreachable' % host)
        for r in rows or []:
            print('%-17s %-19s %-13s %s%s' % (host, r['email'], r['state'], r['detail'],
                  '  [repaired %s]' % ', '.join(r['changed']) if r['changed'] else ''))
    sys.stdout.flush()

def broken(result):
    return [(h, r['key'], r['email']) for h, rows in result.items() for r in rows or [] if r['state'] in BROKEN]

def notify(root, bad):
    """One notification when the list of broken logins changes, not one per run."""
    path = root / 'codex-logins-notified.json'
    now = json.dumps(sorted(bad))
    before = path.read_text() if path.exists() else '[]'
    if now != before:
        if bad:
            text = 'Run personal workstation providers login: ' + ', '.join('%s (%s)' % (e, h) for h, _, e in bad)
            subprocess.run(['osascript', '-e', 'on run a', '-e',
                            'display notification (item 1 of a) with title "Codex sign-in needed"',
                            '-e', 'end run', text[:240]], capture_output=True, timeout=20)
        path.write_text(now)

def login_all(todo):
    src = Path(__file__).resolve().read_text()
    print('\nOpen https://auth.openai.com/codex/device and enter each code as the account shown (15 minutes):', flush=True)
    def one(item):
        host, key, email = item
        p = subprocess.Popen(command(host, ['login', key]), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, text=True)
        p.stdin.write(src); p.stdin.close()
        last = dict(done=False, detail='connection lost')
        for line in p.stdout:
            try:
                m = json.loads(line)
            except ValueError:
                continue
            if 'code' in m:
                print('  %-17s %-19s %s' % (host, email, m['code']), flush=True)
            else:
                last = m
        p.wait()
        print('  %-17s %-19s %s' % (host, email, 'signed in' if last['done'] else 'FAILED: ' + last['detail']), flush=True)
    with ThreadPoolExecutor(len(todo)) as pool:
        list(pool.map(one, todo))

def main():
    if sys.argv[1:2] == ['--agent']:
        agent(sys.argv[2:]); return 0
    mode = sys.argv[1] if len(sys.argv) > 1 else 'check'
    from provider_config import STATE, load
    config = load()
    LOGINS.update(config['logins'])
    known = config['hosts']
    hosts = sys.argv[2:] or known
    if mode not in ('check', 'heal', 'login') or set(hosts) - set(known):
        print(__doc__); return 2
    os.umask(0o077)
    root = STATE
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if mode != 'check':
        lock = open(str(root / 'codex-logins.lock'), 'w')
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            print('another codex-logins run is in progress'); return 0 if mode == 'heal' else 1
    result = survey('check' if mode == 'check' else 'heal', hosts)
    show(result)
    if mode == 'login' and broken(result):
        login_all(broken(result))
        print()
        result = survey('heal', hosts)
        show(result)
    bad = broken(result)
    if mode != 'check' and hosts == known:
        notify(root, bad)
        fd, tmp = tempfile.mkstemp(dir=str(root))
        with os.fdopen(fd, 'w') as f:
            json.dump(dict(time=time.time(), hosts=result), f, indent=2)
        os.replace(tmp, str(root / 'codex-logins-status.json'))
    # An unreachable or unknown machine is reported, never treated as signed out.
    return 1 if bad or any(rows is None or any(r['state'] != 'ok' for r in rows) for rows in result.values()) else 0

if __name__ == '__main__':
    sys.exit(main())
