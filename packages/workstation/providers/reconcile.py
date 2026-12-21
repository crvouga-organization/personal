#!/usr/bin/python3
import copy, json, os, sys, tempfile, time
from pathlib import Path

ROOT = Path.home()/'.local/share/t3-provider-policy'
FILE = Path.home()/'.t3/userdata/settings.json'
BASE = ROOT/'providers.json'

def encode(data):
    return (json.dumps(data, ensure_ascii=False, indent=2)+'\n').encode()

def write(path, data, expected=None):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
    try:
        if expected is not None and (path.is_symlink() or path.read_bytes()!=expected):
            raise RuntimeError('Concurrent settings change')
        os.replace(f.name,path)
    finally:
        Path(f.name).unlink(missing_ok=True)

def reconcile(data, baseline):
    live = data['providerInstances']
    if not isinstance(live,dict) or not live or not baseline:
        raise ValueError('Unexpected settings layout')
    review = []
    changes = []
    for key in list(live):
        if key in baseline:
            continue
        row = live[key]
        old = {'cursor':('cursor','Grok Build'), 'antigravity':('antigravity','Antigravity')}
        if (key in old and row.get('enabled') is False
            and (row.get('driver'),row.get('displayName'))==old[key]
            and not row.get('config') and not row.get('environment')
            and not any(key in (v.get('providerInstances') or {}) for v in data.get('projectSettingsOverrides',{}).values())):
            del live[key]
            changes.append('removed '+key)
        else:
            review.append('unrecognized provider '+key)
    for key, target in baseline.items():
        if key not in live:
            if any(r.get('driver')==target['driver'] and k not in baseline for k,r in live.items()):
                review.append('possible replacement '+key)
                continue
            live[key]=copy.deepcopy(target)
            changes.append('restored '+key)
            continue
        row=live[key]
        cfg=row.get('config') if isinstance(row.get('config'),dict) else {}
        want=target.get('config') if isinstance(target.get('config'),dict) else {}
        if row.get('driver')!=target['driver'] or any(cfg.get(k)!=want.get(k)
            for k in ('homePath','shadowHomePath','setupMode','commandPath','commandArgs','source')):
            review.append('check account or runtime '+key)
            continue
        if row.get('enabled')!=target.get('enabled') or row.get('usageAccess')!=target.get('usageAccess') or cfg.get('enabled') is False:
            review.append('check permissions '+key)
        if target.get('displayName') and row.get('displayName')!=target['displayName']:
            row['displayName']=target['displayName']
            changes.append('named '+key)
        if key=='codex':
            env=row.setdefault('environment',[])
            sql=target['environment'][0]
            matches=[e for e in env if e.get('name')==sql['name']]
            if any(e.get('secret') or e.get('sensitive') for e in matches):
                review.append('check SQLite variable')
            elif matches!=[sql]:
                env[:]=[e for e in env if e.get('name')!=sql['name']]+[sql]
                changes.append('repaired SQLite location')
    if not review and list(live)!=list(baseline):
        data['providerInstances']={k:live[k] for k in baseline}
        changes.append('ordered providers')
    return changes,review

import hashlib
def ident(key,row):
    return [row.get('driver'),row.get('displayName') or key]

def unusable(row):
    if not isinstance(row,dict) or not row.get('driver'):
        return 'missing driver'
    return None

def canonical(key,row,baseline):
    row=copy.deepcopy(row)
    if key in baseline:
        row.pop('displayName',None)
        if baseline[key].get('displayName'):
            row['displayName']=baseline[key]['displayName']
    return row

def load():
    raw=FILE.read_bytes()
    return raw,json.loads(raw),json.loads(BASE.read_bytes())

def save(raw,data,baseline):
    write(ROOT/'previous.json',raw)
    write(BASE,encode(baseline))
    write(FILE,encode(data),raw)

def export():
    raw,data,baseline=load()
    rows=[dict(key=k,approved=k in baseline,reason=unusable(r),row=canonical(k,r,baseline))
          for k,r in data['providerInstances'].items() if isinstance(r,dict) and r.get('enabled') is not False]
    print(json.dumps(dict(version=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),home=str(Path.home()),providers=rows)))

def approve(keys):
    raw,data,baseline=load()
    live=data['providerInstances']
    done=[]
    for k in keys:
        if k in live and k not in baseline and not unusable(live[k]) and live[k].get('enabled') is not False:
            baseline[k]=copy.deepcopy(live[k]); done.append(k)
    if done: save(raw,data,baseline)
    print(json.dumps(done))

def adopt(items):
    raw,data,baseline=load()
    live=data['providerInstances']
    have=[ident(k,canonical(k,r,baseline)) for k,r in live.items()]
    have+=[ident(k,r) for k,r in baseline.items()]
    done=[]; skipped=[]; missing=[]
    for it in items:
        row,key=it['row'],it['key']
        if unusable(row) or ident(key,row) in have:
            continue
        if key in live or key in baseline:
            if not row.get('displayName'):
                skipped.append(key); continue
            while key in live or key in baseline:
                key+='_x'
        live[key]=copy.deepcopy(row); baseline[key]=copy.deepcopy(row)
        have.append(ident(key,row)); done.append(key)
        cfg=row.get('config') if isinstance(row.get('config'),dict) else {}
        for name in ('binaryPath','commandPath'):
            path=cfg.get(name)
            if isinstance(path,str) and path.startswith('/') and not os.path.exists(path):
                missing.append(key+' '+name)
    if done: save(raw,data,baseline)
    print(json.dumps(dict(added=done,skipped=skipped,missing=missing)))

def main():
    os.umask(0o077)
    a=sys.argv[1:]
    if a==['--export']: return export() or 0
    if a[:1]==['--approve']: return approve(a[1:]) or 0
    if a==['--adopt']: return adopt(json.load(sys.stdin)) or 0
    raw=FILE.read_bytes()
    data=json.loads(raw)
    if sys.argv[1:]==['--init']:
        rows=data['providerInstances']
        if BASE.exists() or not rows or not all(r['enabled'] for r in rows.values()):
            raise ValueError('Invalid initial state')
        for key,row in rows.items():
            if set(row)-{'driver','displayName','enabled','usageAccess','config','environment'} or (key!='codex' and row.get('environment')):
                raise ValueError('Unexpected provider fields')
        if rows['codex']['environment']!=[dict(name='CODEX_SQLITE_HOME',value=str(Path.home()/'.codex'),sensitive=False)]:
            raise ValueError('Check initial SQLite setting')
        write(BASE,encode(rows))
    changes,review=reconcile(data,json.loads(BASE.read_bytes()))
    if changes:
        write(ROOT/'previous.json',raw)
        write(FILE,encode(data),raw)
        write(ROOT/'last-repair.json',encode(dict(time=time.time(),changes=changes)))
    status=dict(time=time.time(),changes=changes,review=review)
    write(ROOT/'status.json',encode(status))
    print(json.dumps(status))
    return 1 if review else 0

if __name__=='__main__':
    try:
        result=main()
    except Exception as exc:
        write(ROOT/'status.json',encode(dict(time=time.time(),error=type(exc).__name__)))
        raise
    sys.exit(result)

