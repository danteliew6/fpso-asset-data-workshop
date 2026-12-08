#!/usr/bin/env python3
"""Run genie/benchmarks.json against a Genie agent through the Conversation API and score vs ground-truth SQL.
Usage: run_benchmark.py SPACE_ID [--profile P] [--warehouse W] [--out results_vX.json]
Scoring: a question passes if Genie's result has the same number of rows as the ground-truth result and every ground-truth row's values
appear in the matching Genie row (numbers within 0.5% relative, text case-insensitive, extra columns allowed). 'decline' questions pass if Genie returns no SQL result.
"""
import argparse, json, subprocess, time, re, sys
ap=argparse.ArgumentParser(); ap.add_argument('space'); ap.add_argument('--profile',default=os.environ.get('DATABRICKS_CONFIG_PROFILE')); ap.add_argument('--warehouse',default=os.environ.get('WAREHOUSE_ID')); ap.add_argument('--out',default='results.json'); ap.add_argument('--bench',default='benchmarks.json')
a=ap.parse_args()
def api(method,path,body=None):
    cmd=['databricks','api',method,path,'-p',a.profile]+(['--json',json.dumps(body)] if body is not None else [])
    r=subprocess.run(cmd,capture_output=True,text=True)
    try: return json.loads(r.stdout)
    except Exception: return {'error':r.stdout+r.stderr}
def sql(stmt):
    d=api('post','/api/2.0/sql/statements',{'warehouse_id':a.warehouse,'statement':stmt,'wait_timeout':'50s'})
    while d.get('status',{}).get('state') in ('PENDING','RUNNING'):
        time.sleep(2); d=api('get',f"/api/2.0/sql/statements/{d['statement_id']}")
    return d.get('result',{}).get('data_array',[]) if d.get('status',{}).get('state')=='SUCCEEDED' else None
def norm(x):
    if x is None: return None
    s=str(x).strip()
    if re.match(r'^\d{4}-\d{2}-\d{2}',s): return s[:10]
    try: return float(s)
    except ValueError: return s.lower()
def eq(e,g):
    if isinstance(e,float) and isinstance(g,float): return abs(e-g)<=max(0.005*abs(e),0.005)
    return e==g
def match(exp,got):
    if got is None or len(exp)!=len(got): return False
    got=[[norm(c) for c in r] for r in got]; used=set()
    for er in exp:
        er=[norm(c) for c in er]; hit=None
        for i,gr in enumerate(got):
            if i in used: continue
            pool=list(gr); ok=True
            for ev in er:
                j=next((k for k,gv in enumerate(pool) if eq(ev,gv)),None)
                if j is None: ok=False;break
                pool.pop(j)
            if ok: hit=i;break
        if hit is None: return False
        used.add(hit)
    return True
bm=json.load(open(a.bench)); res=[]
for b in bm:
    t0=time.time(); st=api('post',f'/api/2.0/genie/spaces/{a.space}/start-conversation',{'content':b['q']})
    cid,mid=st.get('conversation_id'),st.get('message_id'); rec={'q':b['q'],'status':'ERROR'}
    if not cid: rec['error']=str(st)[:300]; res.append(rec); continue
    while time.time()-t0<240:
        m=api('get',f'/api/2.0/genie/spaces/{a.space}/conversations/{cid}/messages/{mid}')
        if m.get('status') in ('COMPLETED','FAILED','CANCELLED'): break
        time.sleep(3)
    rec['latency_s']=round(time.time()-t0,1); rec['status']=m.get('status')
    gsql=None; got=None; text=None
    for at in m.get('attachments',[]) or []:
        if at.get('query'): 
            gsql=at['query'].get('query'); 
            r=api('get',f"/api/2.0/genie/spaces/{a.space}/conversations/{cid}/messages/{mid}/attachments/{at['attachment_id']}/query-result")
            got=r.get('statement_response',{}).get('result',{}).get('data_array')
        if at.get('text'): text=at['text'].get('content')
    rec['genie_sql']=gsql; rec['genie_text']=(text or '')[:300]
    if b.get('decline'): rec['pass']= gsql is None; rec['expected']='decline'
    else:
        exp=sql(b['sql']); rec['expected_rows']=exp[:6] if exp else exp; rec['genie_rows']=(got or [])[:6]; rec['pass']=bool(exp is not None and match(exp,got))
    print(('PASS' if rec['pass'] else 'FAIL'), rec['latency_s'], b['q'][:70], flush=True); res.append(rec)
n=len(res); p=sum(1 for r in res if r.get('pass')); lat=sorted(r['latency_s'] for r in res if 'latency_s' in r)
summ={'score':f'{p}/{n}','median_latency_s':lat[len(lat)//2] if lat else None,'max_latency_s':lat[-1] if lat else None}
print(summ); json.dump({'summary':summ,'results':res},open(a.out,'w'),indent=1)
