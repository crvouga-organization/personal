#!/usr/bin/python3
"""Install or refresh every provider schedule from this checkout. Safe to rerun."""
import os, plistlib, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from provider_config import STATE, load

HERE = Path(__file__).resolve().parent
JOBS = {
    'local.t3-provider-policy': (['reconcile.py'], 300),
    'local.t3-provider-hub': (['hub.py'], 300),
    'local.codex-logins': (['codex_logins.py', 'heal'], 3600),
}
# Copies these jobs used to run from, replaced by the tracked files.
RETIRED = ('reconcile.py', 'hub.py', 'codex-logins.py')
SERVICE = """[Unit]
Description=Check local T3 provider consistency
[Service]
Type=oneshot
ExecStart=/usr/bin/python3 %h/.local/share/t3-provider-policy/reconcile.py
UMask=0077
"""
TIMER = """[Unit]
Description=Check T3 providers every five minutes
[Timer]
OnStartupSec=30s
OnUnitActiveSec=5min
AccuracySec=5s
[Install]
WantedBy=timers.target
"""
REMOTE = r"""
import json, os, subprocess, sys, tempfile
from pathlib import Path
os.umask(0o077)
files = json.loads(sys.stdin.read())
def put(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and path.read_text() == text:
        return False
    fd, name = tempfile.mkstemp(dir=str(path.parent))
    with os.fdopen(fd, 'w') as f:
        f.write(text)
    os.replace(name, str(path))
    return True
home = Path.home()
root = home / '.local/share/t3-provider-policy'
changed = [n for n in files if put(home / n, files[n])]
if not (root / 'providers.json').exists():
    subprocess.run(['/usr/bin/python3', str(root / 'reconcile.py'), '--init'], check=True, stdout=subprocess.DEVNULL)
    changed.append('baseline')
subprocess.run(['systemctl', '--user', 'daemon-reload'], check=True)
subprocess.run(['systemctl', '--user', 'enable', '--now', 't3-provider-policy.timer'], check=True, stderr=subprocess.DEVNULL)
print('updated ' + ', '.join(Path(c).name for c in changed) if changed else 'unchanged')
"""

def plist(label, home=None):
    args, interval = JOBS[label]
    return plistlib.dumps(dict(
        Label=label,
        ProgramArguments=['/usr/bin/python3', '-B', str(HERE / args[0])] + args[1:],
        EnvironmentVariables=dict(PATH='/usr/bin:/bin:/usr/sbin:/sbin'),
        RunAtLoad=True, StartInterval=interval, StandardOutPath='/dev/null',
        StandardErrorPath=str(STATE / (label + '.err.log'))))

def remote_files():
    return {
        '.local/share/t3-provider-policy/reconcile.py': (HERE / 'reconcile.py').read_text(),
        '.config/systemd/user/t3-provider-policy.service': SERVICE,
        '.config/systemd/user/t3-provider-policy.timer': TIMER,
    }

def install_local():
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    if not (STATE / 'providers.json').exists():
        subprocess.run(['/usr/bin/python3', '-B', str(HERE / 'reconcile.py'), '--init'], check=True, stdout=subprocess.DEVNULL)
    domain = 'gui/%d' % os.getuid()
    changed = []
    for label in JOBS:
        path = Path.home() / 'Library/LaunchAgents' / (label + '.plist')
        data = plist(label)
        loaded = subprocess.run(['launchctl', 'print', domain + '/' + label], capture_output=True).returncode == 0
        if loaded and path.is_file() and path.read_bytes() == data:
            continue
        path.write_bytes(data)
        if loaded:
            subprocess.run(['launchctl', 'bootout', domain + '/' + label], capture_output=True)
        subprocess.run(['launchctl', 'bootstrap', domain, str(path)], check=True)
        changed.append(label)
    for name in RETIRED:
        if (STATE / name).exists():
            (STATE / name).unlink()
            changed.append('removed old ' + name)
    return ', '.join(changed) or 'unchanged'

def install_remote(host):
    import json
    r = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', host,
                        "/usr/bin/python3 -c '%s'" % REMOTE.replace("'", "'\"'\"'")],
                       input=json.dumps(remote_files()), capture_output=True, text=True, timeout=60)
    if r.returncode:
        raise RuntimeError('unreachable' if r.returncode == 255 else 'failed; check the T3 provider settings there')
    return r.stdout.strip()

def main():
    os.umask(0o077)
    if sys.platform != 'darwin':
        raise SystemExit('Run this on the Mac that manages the other machines.')
    # A linked worktree is temporary; schedules must run from the permanent checkout.
    top = subprocess.run(['git', '-C', str(HERE), 'rev-parse', '--show-toplevel'], capture_output=True, text=True, check=True).stdout.strip()
    branch = subprocess.run(['git', '-C', top, 'branch', '--show-current'], capture_output=True, text=True, check=True).stdout.strip()
    if not (Path(top) / '.git').is_dir() or branch != 'main':
        raise SystemExit('Run this from the main checkout on branch main, not a worktree.')
    hosts = load()['hosts'][1:]
    def one(host):
        try:
            return host, install_remote(host), True
        except Exception as e:
            return host, str(e)[:160], False
    ok = True
    with ThreadPoolExecutor(max(1, len(hosts))) as pool:
        for host, detail, good in pool.map(one, hosts):
            print('%-17s %s' % (host, detail)); ok = ok and good
    print('%-17s %s' % ('local', install_local()))
    return 0 if ok else 1

if __name__ == '__main__':
    sys.exit(main())
