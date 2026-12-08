#!/usr/bin/env python3
"""Facilitator helper (optional; attendees use notebooks / the SQL editor). Runs SQL on a warehouse and binds --vars as real named parameters (:name).
usage: run_sql.py [-p profile] [-w warehouse_id] [--catalog C] (-e 'sql' | file.sql) [--vars catalog=my_catalog schema_prefix=alice_]
Defaults: profile from env DATABRICKS_CONFIG_PROFILE, warehouse from env WAREHOUSE_ID."""
import sys, os, json, subprocess, argparse, time, re
ap = argparse.ArgumentParser()
ap.add_argument('-p', default=os.environ.get('DATABRICKS_CONFIG_PROFILE')); ap.add_argument('-w', default=os.environ.get('WAREHOUSE_ID'))
ap.add_argument('--catalog'); ap.add_argument('-e'); ap.add_argument('file', nargs='?'); ap.add_argument('--vars', nargs='*', default=[])
a = ap.parse_args()
if not a.w: sys.exit('Set -w <warehouse_id> or env WAREHOUSE_ID')
PF = ['-p', a.p] if a.p else []
sql = a.e or open(a.file).read()
params = []
for v in a.vars:
    k, val = v.split('=', 1); params.append({'name': k, 'value': val, 'type': 'STRING'})
sql = re.sub(r'^\s*--.*$', '', sql, flags=re.M)
def split(t):
    out, cur, q = [], '', None
    for ch in t:
        if q:
            cur += ch
            if ch == q: q = None
        elif ch in ("'", '"', '`'): q = ch; cur += ch
        elif ch == ';': out.append(cur); cur = ''
        else: cur += ch
    out.append(cur); return [x.strip() for x in out if x.strip()]
def call(m, path, body=None):
    r = subprocess.run(['databricks', 'api', m, path, *PF] + (['--json', json.dumps(body)] if body else []), capture_output=True, text=True)
    return json.loads(r.stdout) if r.stdout.strip().startswith('{') else {'status': {'state': 'FAILED', 'error': {'message': r.stdout + r.stderr}}}
for s in split(sql):
    body = {**({'catalog': a.catalog} if a.catalog else {}), 'warehouse_id': a.w, 'statement': s, 'wait_timeout': '50s', 'on_wait_timeout': 'CONTINUE'}
    used = [q for q in params if re.search(r'(?<![:\w]):' + re.escape(q['name']) + r'\b', s)]
    if used: body['parameters'] = used
    d = call('post', '/api/2.0/sql/statements', body)
    while d.get('status', {}).get('state') in ('PENDING', 'RUNNING'): time.sleep(3); d = call('get', f"/api/2.0/sql/statements/{d['statement_id']}")
    st = d['status']; print('>>', s[:90].replace('\n', ' '), '->', st['state'])
    if st['state'] != 'SUCCEEDED': print(st.get('error', {}).get('message')); sys.exit(1)
    for r in (d.get('result', {}).get('data_array') or [])[:int(os.environ.get('MAXROWS', '20'))]: print('  ', r)
