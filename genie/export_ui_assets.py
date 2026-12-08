#!/usr/bin/env python3
"""Export paste-ready UI assets for each agent from genie/agents/*.json (no API calls).
Placeholders in the output: <catalog> and <schema_prefix> (attendees replace them; e.g. fleet_workshop and jdoe_).
Optionally pass --catalog X --schema-prefix Y to resolve them. Output: genie/agents/<agent>/{instructions.md,tables.txt,example_sql.sql,sample_questions.txt,benchmarks.csv}"""
import argparse, csv, glob, json, os
ap = argparse.ArgumentParser(); ap.add_argument('--catalog', default='<catalog>'); ap.add_argument('--schema-prefix', default='<schema_prefix>'); a = ap.parse_args()
HERE = os.path.dirname(os.path.abspath(__file__)); C, P = a.catalog, a.schema_prefix
def t(s): return s.replace('{C}.{P}', f'{C}.{P}').replace('{C}', C).replace('{P}', P)
def ident(n): l, x = n.split('.', 1); return f'{C}.{P}{l}.{x}'
for f in sorted(glob.glob(os.path.join(HERE, 'agents', '*.json'))):
    stem = os.path.basename(f)[:-5]; c = json.load(open(f)); d = os.path.join(HERE, 'agents', stem); os.makedirs(d, exist_ok=True)
    open(f'{d}/instructions.md', 'w').write(f"# {c['title']}: paste into Configure > Instructions > General instructions\n\n" + "\n\n".join(t(x) for x in c['instructions']) + "\n")
    lines = [f"# {c['title']}: add these under Configure > Data (Add tables / metric views)", "# Replace <catalog> and <schema_prefix> (use an empty prefix for shared schemas)", ""]
    lines += [f"{ident(m['name'])}    [metric view]  {m['description']}" for m in c.get('metric_views', [])]
    lines += [f"{ident(x['name'])}    [table]  {x['description']}" + (f"  (hide columns: {', '.join(x['exclude_columns'])})" if x.get('exclude_columns') else "") for x in c['tables']]
    if c.get('join_specs'):
        lines += ["", "# Joins (Configure > Data > table > Join relationships, many-to-one)"] + [f"{ident(j['left'])}.{j['on']} = {ident(j['right'])}.{j['on']}" for j in c['join_specs']]
    open(f'{d}/tables.txt', 'w').write("\n".join(lines) + "\n")
    open(f'{d}/example_sql.sql', 'w').write("-- Configure > Instructions > SQL queries: one entry per block (title = the comment, query = the SQL)\n\n" + "\n\n".join(f"-- {e['q']}\n{t(e['sql'])};" for e in c['example_sqls']) + "\n")
    open(f'{d}/sample_questions.txt', 'w').write("\n".join(c['sample_questions']) + "\n")
    with open(f'{d}/benchmarks.csv', 'w', newline='') as fh:
        w = csv.writer(fh); w.writerow(['question', 'expected_sql', 'note'])
        for b in c['benchmarks']:
            if b.get('heldout'): continue
            w.writerow([b['q'], t(b['sql']) if b.get('sql') else '', 'Expected: Genie declines (no SQL). Not addable as a benchmark; ask it in chat.' if b.get('decline') else ''])
    print('exported', stem)
