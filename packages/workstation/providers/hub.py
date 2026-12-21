#!/usr/bin/python3
"""Propagate new T3 providers from any machine to all the others (runs on the manager Mac)."""
import copy, fcntl, hashlib, json, os, re, subprocess, sys, tempfile, time
from pathlib import Path

from provider_config import STATE as ROOT, load

SCRIPT = Path(__file__).resolve().parent / 'reconcile.py'
REMOTE = '$HOME/.local/share/t3-provider-policy'
HOSTS = (json.loads(os.environ['T3_HUB_HOSTS']) if os.environ.get('T3_HUB_HOSTS')
         else [dict(name=n) for n in load()['hosts']])

def run(h, args, stdin=None):
    if h.get('home'):  # test mode: fake local machine
        env = dict(os.environ, HOME=h['home'])
        cmd = ['/usr/bin/python3', h['home'] + '/.local/share/t3-provider-policy/reconcile.py'] + args
    elif h['name'] == 'local':
        env = None
        cmd = ['/usr/bin/python3', str(SCRIPT)] + args
    else:
        env = None
        cmd = ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', h['name'],
               '/usr/bin/python3 ' + REMOTE + '/reconcile.py ' + ' '.join(args)]
    return subprocess.run(cmd, input=stdin, capture_output=True, text=True, timeout=60, env=env)

def push(h):
    src = SCRIPT.read_text()
    if h.get('home'):
        d = Path(h['home']) / '.local/share/t3-provider-policy'
        (d / 'reconcile.py').write_text(src)
        return
    cmd = ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=6', h['name'],
           'cd ' + REMOTE + ' && umask 077 && cat > reconcile.py.new && mv reconcile.py.new reconcile.py']
    subprocess.run(cmd, input=src, capture_output=True, text=True, timeout=60, check=True)

def export(h, version):
    for attempt in (0, 1):
        r = run(h, ['--export'])
        try:
            out = json.loads(r.stdout)
            if out.get('version') == version:
                return out
        except Exception:
            if r.returncode == 255:
                raise RuntimeError('unreachable')
        if attempt == 0:
            push(h)
    raise RuntimeError('could not update checker')

def translate(v, src, dst):
    if isinstance(v, str):
        return re.sub(r'(?<![^\s=:,;"\'])' + re.escape(src) + r'(?=$|[/\s=:,;"\'])', lambda m: dst, v)
    if isinstance(v, list):
        return [translate(x, src, dst) for x in v]
    if isinstance(v, dict):
        return {k: translate(x, src, dst) for k, x in v.items()}
    return v

REDACTED = '\u2022' * 6

def blank_private_values(v, found, name=''):
    """Private values live outside settings.json; drop the "saved" markers so a copy shows them as unset."""
    if v == REDACTED:
        found.append(name)
        return ''
    if isinstance(v, list):
        return [blank_private_values(x, found, name) for x in v]
    if isinstance(v, dict):
        out = {k: blank_private_values(x, found, k) for k, x in v.items()}
        if 'name' in out and 'value' in out and 'secret' not in out and (out.get('sensitive') or out.get('valueRedacted')):
            found.append(out['name'])
            out['value'] = ''
            out.pop('valueRedacted', None)
        return out
    return v

def identity(key, row):
    return json.dumps([row.get('driver'), row.get('displayName') or key])

def main():
    os.umask(0o077)
    lock = open(ROOT / 'hub.lock', 'w')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0
    version = hashlib.sha256(SCRIPT.read_bytes()).hexdigest()
    state_file = ROOT / 'hub-state.json'
    try:
        seen = json.loads(state_file.read_text())
    except Exception:
        seen = {}
    status = dict(time=time.time(), unreachable=[], approved=[], added=[], review=[], blankFields=[], missingPath=[])
    states = {}
    for h in HOSTS:
        try:
            states[h['name']] = export(h, version)
        except Exception as e:
            status['unreachable'].append(h['name'])
    hosts = {h['name']: h for h in HOSTS}
    newseen = {}
    pool = {}  # identity -> (host, row)
    for name, st in states.items():
        pending = []
        for p in st['providers']:
            ident = identity(p['key'], p['row'])
            if not p['approved']:
                if p['reason']:
                    status['review'].append('%s %s: %s' % (name, p['key'], p['reason']))
                    continue
                sig = hashlib.sha256(json.dumps(p['row'], sort_keys=True).encode()).hexdigest()
                newseen[name + '/' + p['key']] = sig
                if seen.get(name + '/' + p['key']) != sig:
                    continue  # wait one more cycle to be sure it is stable
                pending.append(p['key'])
            pool.setdefault(ident, (name, p['row'], p['key']))
        if pending:
            r = run(hosts[name], ['--approve'] + pending)
            done = json.loads(r.stdout or '[]') if r.returncode == 0 else []
            status['approved'] += ['%s %s' % (name, k) for k in done]
    for name, st in states.items():
        have = {identity(p['key'], p['row']) for p in st['providers']}
        items = []
        blank_names = {}  # provider id -> names (never values) of fields to fill in by hand
        for ident, (src, row, key) in pool.items():
            if ident in have:
                continue
            found = []
            row = translate(blank_private_values(copy.deepcopy(row), found), states[src]['home'], st['home'])
            if found:
                blank_names[key] = found
            items.append(dict(key=key, row=row))
        if items:
            r = run(hosts[name], ['--adopt'], stdin=json.dumps(items))
            if r.returncode == 0:
                out = json.loads(r.stdout)
                status['added'] += ['%s %s' % (name, k) for k in out['added']]
                status['review'] += ['%s %s: id already used by another provider' % (name, k) for k in out['skipped']]
                status['missingPath'] += ['%s %s' % (name, k) for k in out['missing']]
                for k, v in blank_names.items():
                    if k in out['added']:
                        status['blankFields'].append('%s %s: %s' % (name, k, ', '.join(v)))
            else:
                status['review'].append('%s: could not add providers' % name)
    pending = ROOT / 'hub-followups.log'
    notes = status['blankFields'] + status['missingPath']
    if notes:
        with open(pending, 'a') as f:
            f.write(''.join(time.strftime('%F %T ') + n + '\n' for n in notes))
    for k, v in (('hub-state.json', newseen), ('hub-status.json', status)):
        f = tempfile.NamedTemporaryFile('w', dir=ROOT, delete=False)
        json.dump(v, f, indent=2); f.close(); os.replace(f.name, ROOT / k)
    print(json.dumps(status))
    return 0

if __name__ == '__main__':
    sys.exit(main())
