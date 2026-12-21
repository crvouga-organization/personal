"""Local configuration and state paths. Hosts and accounts never live in Git."""
import json, os, re
from pathlib import Path

STATE = Path.home() / '.local/share/t3-provider-policy'

def config_path():
    override = os.environ.get('WORKSTATION_PROVIDERS')
    if override:
        return Path(override)
    base = os.environ.get('XDG_CONFIG_HOME') or str(Path.home() / '.config')
    return Path(base) / 'workstation/providers.json'

def load():
    path = config_path()
    if not path.is_file():
        raise SystemExit('Missing %s. Copy packages/workstation/providers/config.example.json there and edit it.' % path)
    data = json.loads(path.read_text())
    hosts, logins = data.get('hosts'), data.get('codexLogins')
    if not isinstance(hosts, list) or not all(isinstance(h, str) and re.fullmatch(r'[A-Za-z0-9][\w.-]*', h) for h in hosts):
        raise SystemExit('providers.json: "hosts" must be a list of SSH aliases')
    if not isinstance(logins, dict):
        raise SystemExit('providers.json: "codexLogins" must be an object')
    for key, row in logins.items():
        home = row.get('home') if isinstance(row, dict) else None
        if (not re.fullmatch(r'\w+', key) or not isinstance(home, str) or home.startswith('/') or '..' in home.split('/')
                or not isinstance(row.get('email'), str) or not isinstance(row.get('shadow'), bool)):
            raise SystemExit('providers.json: codexLogins.%s needs email, home (relative to ~) and shadow' % key)
    return dict(hosts=['local'] + hosts, logins=logins)
