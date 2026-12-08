#!/usr/bin/env python3
"""Ask the Genie agent the same questions as persona A (all vessels, cost viewer) and persona B (V01+V02, no cost). Always resets to A."""
import json, os, subprocess, sys, time
SPACE=sys.argv[1]; SEC=os.environ.get('CATALOG','fleet_workshop')+'.'+os.environ.get('SCHEMA_PREFIX','')+'security'  # set CATALOG / SCHEMA_PREFIX env vars
P=os.environ.get('DATABRICKS_CONFIG_PROFILE'); WH=os.environ.get('WAREHOUSE_ID')
def api(m,path,body=None):
    r=subprocess.run(['databricks','api',m,path]+(['-p',P] if P else [])+(['--json',json.dumps(body)] if body else []),capture_output=True,text=True)
    try: return json.loads(r.stdout)
    except Exception: return {'error':r.stdout+r.stderr}
def sql(s):
    d=api('post','/api/2.0/sql/statements',{'warehouse_id':WH,'statement':s,'wait_timeout':'50s'})
    while d.get('status',{}).get('state') in ('PENDING','RUNNING'): time.sleep(2); d=api('get',f"/api/2.0/sql/statements/{d['statement_id']}")
    return d
def ask(q):
    st=api('post',f'/api/2.0/genie/spaces/{SPACE}/start-conversation',{'content':q}); c,m=st['conversation_id'],st['message_id']
    for _ in range(80):
        r=api('get',f'/api/2.0/genie/spaces/{SPACE}/conversations/{c}/messages/{m}')
        if r.get('status') in ('COMPLETED','FAILED','CANCELLED'): break
        time.sleep(3)
    rows=None; text=None
    for at in r.get('attachments',[]) or []:
        if at.get('query'): rows=api('get',f"/api/2.0/genie/spaces/{SPACE}/conversations/{c}/messages/{m}/attachments/{at['attachment_id']}/query-result").get('statement_response',{}).get('result',{}).get('data_array')
        if at.get('text'): text=at['text'].get('content')
    return rows,(text or '')[:220]
QS=["How many work orders are there in total?","What was the total maintenance cost in 2025?","What is the average unit cost of spare parts?","How many active assets does each vessel have?"]
def setp(persona):
    sql(f"DELETE FROM {SEC}.vessel_access WHERE principal = current_user()")
    sql(f"INSERT INTO {SEC}.vessel_access SELECT current_user(),'*',TRUE" if persona=='A' else f"INSERT INTO {SEC}.vessel_access SELECT current_user(),'V01',FALSE UNION ALL SELECT current_user(),'V02',FALSE")
out={}
try:
    for p in ['B','A']:
        setp(p); out[p]=[]
        for q in QS:
            rows,text=ask(q); out[p].append({'q':q,'rows':rows,'text':text}); print(p,q,'->',rows,flush=True)
finally:
    setp('A')
json.dump(out,open('persona_check_results.json','w'),indent=1)
