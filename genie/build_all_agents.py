#!/usr/bin/env python3
"""Create or update ALL workshop Genie agents from genie/agents/*.json (idempotent, looked up by title).

There is no SQL path for creating Genie agents, so this uses the Genie REST API via the Databricks CLI (flagged in the lab guide).

Parameters
  --catalog         Unity Catalog catalog holding the workshop schemas          (default fleet_workshop)
  --schema-prefix   Prefix of the schema names, e.g. 'jdoe_' -> <catalog>.jdoe_gold, jdoe_docs   (default '' = shared schemas)
  --warehouse       SQL warehouse id the agents run on
  --parent          Workspace folder that will hold the agents ('Genie agents' folder per attendee/prefix is recommended)
  --only NAME       Build one agent (config file stem, e.g. fleet_maintenance)
  --recreate        Delete and re-create instead of updating in place (new space id!)
  --no-benchmarks   Skip the native Benchmarks section
  --dry-run         Resolve templates and write genie/agents/_resolved/*.json; make no API calls

When a prefix is given, titles get a suffix so personal agents do not collide: 'Fleet Maintenance (jdoe)'.
Templating tokens used in configs: {C} = catalog, {P} = schema prefix; table names in configs are written as '<layer>.<table>'.
Writes genie/agents_built<_prefix>.json (title -> space_id) for the domain-grouping step.
"""
import argparse, json, subprocess, sys, glob, os, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('--profile', default=os.environ.get('DATABRICKS_CONFIG_PROFILE')); ap.add_argument('--warehouse', default=os.environ.get('WAREHOUSE_ID'))
ap.add_argument('--catalog', default='fleet_workshop'); ap.add_argument('--schema-prefix', default='')
ap.add_argument('--parent', default=None, help="default: /Users/<you>/Fleet Genie Agents[/<prefix>]")
ap.add_argument('--only'); ap.add_argument('--recreate', action='store_true'); ap.add_argument('--no-benchmarks', action='store_true'); ap.add_argument('--dry-run', action='store_true')
a = ap.parse_args()
C, P = a.catalog, a.schema_prefix
if P and not re.fullmatch(r'[a-z0-9_]+', P): sys.exit("schema prefix must be lowercase letters, digits, underscore")
SUFFIX = f" ({P.rstrip('_')})" if P else ""

def cli(*args, body=None):
    cmd = ['databricks', *args, '-p', a.profile] + (['--json', json.dumps(body)] if body is not None else [])
    r = subprocess.run(cmd, capture_output=True, text=True)
    try: return json.loads(r.stdout)
    except Exception: return {'error': (r.stdout + r.stderr)[:500]}

def sql_t(s):   # resolve templating in SQL / text
    return s.replace('{C}.gold.', f'{C}.{P}gold.').replace('{C}.docs.', f'{C}.{P}docs.').replace('{C}.silver.', f'{C}.{P}silver.').replace('{C}', C).replace('{P}', P)
def ident(name):  # '<layer>.<table>' -> '<C>.<P><layer>.<table>'
    layer, tbl = name.split('.', 1); return f'{C}.{P}{layer}.{tbl}'
def hid(prefix, i): return f"{prefix}{i:031x}"

def serialize(cfg, with_benchmarks=True):
    tables = []
    for t in cfg['tables']:
        e = {"identifier": ident(t['name']), "description": [t['description']]}
        if t.get('exclude_columns'): e["column_configs"] = [{"column_name": c, "exclude": True} for c in sorted(t['exclude_columns'])]
        tables.append(e)
    mvs = [{"identifier": ident(m['name']), "description": [m['description']]} for m in cfg.get('metric_views', [])]
    ds = {"tables": sorted(tables, key=lambda x: x['identifier'])}
    if mvs: ds["metric_views"] = sorted(mvs, key=lambda x: x['identifier'])
    js = []
    for i, j in enumerate(cfg.get('join_specs', [])):
        l, r = ident(j['left']), ident(j['right']); la, ra = l.split('.')[-1], r.split('.')[-1]
        js.append({"id": hid("d", i), "left": {"identifier": l, "alias": la}, "right": {"identifier": r, "alias": ra},
                   "sql": [f"`{la}`.`{j['on']}` = `{ra}`.`{j['on']}`", "--rt=FROM_RELATIONSHIP_TYPE_MANY_TO_ONE--"]})
    ser = {"version": 2,
           "config": {"sample_questions": [{"id": hid("a", i), "question": [q]} for i, q in enumerate(cfg['sample_questions'])]},
           "data_sources": ds,
           "instructions": {"text_instructions": [{"id": hid("b", 0), "content": [sql_t(t) + "\n" for t in cfg['instructions']]}],
                            "example_question_sqls": [{"id": hid("c", i), "question": [e['q']], "sql": [sql_t(e['sql'])]} for i, e in enumerate(cfg['example_sqls'])],
                            "join_specs": js}}
    if with_benchmarks:
        bq = [b for b in cfg['benchmarks'] if b.get('sql') and not b.get('heldout')]
        ser["benchmarks"] = {"questions": [{"id": hid("e", i), "question": [b['q']], "answer": [{"format": "SQL", "content": [sql_t(b['sql'])]}]} for i, b in enumerate(bq)]}
    return ser

def find_space(title, parent):
    tok = None
    while True:
        d = cli('api', 'get', '/api/2.0/genie/spaces' + (f'?page_token={tok}' if tok else ''))
        for s in d.get('spaces', []):
            if s.get('title') == title: return s['space_id']
        tok = d.get('next_page_token')
        if not tok: return None

user = (cli('current-user', 'me').get('userName') or 'me')
parent = a.parent or (f"/Workspace/Users/{user}/Fleet Genie Agents" + (f"/{P.rstrip('_')}" if P else ""))
built = {}
cfgs = sorted(glob.glob(os.path.join(HERE, 'agents', '*.json')))
for f in cfgs:
    stem = os.path.splitext(os.path.basename(f))[0]
    if a.only and a.only != stem: continue
    cfg = json.load(open(f)); title = cfg['title'] + SUFFIX
    ser = serialize(cfg, not a.no_benchmarks)
    if a.dry_run:
        os.makedirs(os.path.join(HERE, 'agents', '_resolved'), exist_ok=True)
        json.dump({"title": title, "serialized_space": ser}, open(os.path.join(HERE, 'agents', '_resolved', f'{stem}{"_" + P.rstrip("_") if P else ""}.json'), 'w'), indent=1)
        print('DRY', title, '->', len(ser['data_sources']['tables']), 'tables,', len(ser['data_sources'].get('metric_views', [])), 'metric views,', len(ser.get('benchmarks', {}).get('questions', [])), 'native benchmarks'); continue
    sid = find_space(title, parent)
    body = {"title": title, "description": cfg['description'], "warehouse_id": a.warehouse, "serialized_space": json.dumps(ser)}
    if sid and a.recreate:
        cli('api', 'delete', f'/api/2.0/genie/spaces/{sid}'); sid = None
    if sid:
        r = cli('api', 'patch', f'/api/2.0/genie/spaces/{sid}', body=body); action = 'updated'
    else:
        cli('workspace', 'mkdirs', parent)
        r = cli('api', 'post', '/api/2.0/genie/spaces', body={**body, "parent_path": parent}); action = 'created'
    sid = r.get('space_id') or sid
    if not sid or r.get('error'): print('FAILED', title, str(r)[:400]); continue
    built[title] = sid; print(action.upper(), title, sid)
if not a.dry_run:
    out = os.path.join(HERE, f'agents_built{"_" + P.rstrip("_") if P else ""}.json')
    prev = json.load(open(out)) if os.path.exists(out) else {}
    json.dump({**prev, **built}, open(out, 'w'), indent=1)   # merge so --only does not drop other agents
