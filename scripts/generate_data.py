#!/usr/bin/env python3
"""Generate the synthetic 'asset master data' workshop dataset (fictional vessels/vendors).

Outputs (under --out, default ./data):
  landing/vessels|vendors|equipment|parts|tasks|work_orders/...   CSV drops (Auto Loader sources)
  holdback/equipment/equipment_drop_004.csv                      held back for the live "new drop" lab
  docs/{datasheets,procedures,inspections,certificates}/*.pdf    engineering documents (facts match register)
  docs/ground_truth/ground_truth.csv                                          expected extraction values (for the quality lab)

All names are fictional. Deterministic (seeded).  Run:  uv run --with reportlab python scripts/generate_data.py
"""
import argparse, csv, os, random, datetime as dt
from pathlib import Path

ap = argparse.ArgumentParser(); ap.add_argument('--out', default='data'); ap.add_argument('--seed', type=int, default=42)
a = ap.parse_args(); R = random.Random(a.seed); OUT = Path(a.out)
def w(path, rows, cols):
    path = OUT / path; path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, 'w', newline='') as f:
        wr = csv.DictWriter(f, fieldnames=cols); wr.writeheader(); wr.writerows(rows)

# ---------------- reference ----------------
VESSELS = [('V01','FPSO Meridian','Atlantic Basin','FPSO',2019),('V02','FPSO Harbour Star','West Africa','FPSO',2016),
           ('V03','FPSO Cendana','Southeast Asia','FPSO',2014),('V04','FPSO Taman Laut','Southeast Asia','FSO',2012),
           ('V05','FPSO Selatan','Atlantic Basin','FPSO',2022),('V06','FPSO Orchid','Oceania','FPSO',2018)]
vessels = [dict(vessel_id=i, vessel_name=n, region=r, vessel_type=t, in_service_year=y, operator_status='Operating') for i,n,r,t,y in VESSELS]
w('landing/vessels/vessels_drop_001.csv', vessels, list(vessels[0]))

SYSTEMS = {'GC':'Gas Compression','PG':'Power Generation','CP':'Crude Processing','WI':'Water Injection',
           'UT':'Utilities','OF':'Offloading','TM':'Turret & Mooring','SS':'Safety Systems'}
VENDOR_NAMES = ['Atlas Marine','Nordwind Turbo','Kaiyo Pumps','Sentinel Safety','Borealis Power','Tamarind Valves','Helios Controls',
  'Orca Hydraulics','Pacific Sealtech','Vanguard Filtration','Ironbridge Cranes','Meridian Bearings','Coralline Cables','Zephyr HVAC',
  'Triton Heat Exchange','Aurora Instruments','Kestrel Analytics','Lumina Electrics','Bayu Engineering','Strata Coatings']
COUNTRIES = ['Norway','Japan','Singapore','Germany','UK','USA','Netherlands','Korea','Malaysia','Brazil']
vendors = [dict(vendor_id=f'VN{i+1:03d}', vendor_name=n, country=R.choice(COUNTRIES), category=R.choice(['OEM','Distributor','Service']),
                approved=R.choice(['Y','Y','Y','N']), last_modified='2026-09-01') for i,n in enumerate(VENDOR_NAMES)]
w('landing/vendors/vendors_drop_001.csv', vendors, list(vendors[0]))

# class: (system, code, name, unit, (lo,hi), vendor idx pool)
CLASSES = [('GC','K','Gas Compressor','kW',(2000,9000),[0,1]),('GC','KT','Compressor Turbine Driver','kW',(3000,10000),[1,4]),
 ('GC','E','Gas Cooler','kW',(500,3000),[14]),('GC','V','Suction Scrubber','m3',(5,40),[19]),('GC','P','Lube Oil Pump','kW',(15,90),[2]),
 ('PG','G','Turbo Generator','kW',(4000,25000),[4,1]),('PG','TR','Transformer','kVA',(500,5000),[15]),('PG','SW','Switchboard','kV',(0.4,13.8),[15,12]),
 ('PG','UPS','UPS Unit','kVA',(20,200),[15]),
 ('CP','P','Crude Transfer Pump','kW',(55,400),[2,10]),('CP','S','Separator','m3',(20,150),[19,14]),('CP','HX','Crude Heater','kW',(800,4000),[14]),
 ('CP','CV','Control Valve','mm',(50,300),[5,6]),('CP','AN','Process Analyser','n/a',(0,0),[16]),
 ('WI','P','Water Injection Pump','kW',(300,2500),[2,10]),('WI','F','Seawater Filter','m3/h',(200,1500),[17]),('WI','DA','Deaerator','m3/h',(300,1200),[17,19]),
 ('UT','CH','Chiller','kW',(100,900),[13]),('UT','AC','Air Compressor','kW',(30,250),[0]),('UT','HV','HVAC Unit','kW',(10,120),[13]),('UT','WM','Watermaker','m3/d',(20,200),[17]),
 ('OF','H','Offloading Hose Reel','m',(100,300),[7]),('OF','P','Cargo Pump','kW',(200,1500),[2]),('OF','CR','Offloading Crane','t',(5,40),[10]),
 ('TM','SW','Fluid Swivel','bar',(10,50),[8,11]),('TM','CH','Chain Stopper','t',(500,1200),[11]),('TM','WN','Mooring Winch','t',(50,300),[10,7]),
 ('SS','FD','Fire & Gas Detector','n/a',(0,0),[3,16]),('SS','FP','Fire Pump','kW',(150,900),[2,3]),('SS','LB','Lifeboat Davit','t',(2,12),[10,3]),
 ('SS','DL','Deluge Valve','mm',(80,300),[5,3])]
CRIT_P = {'GC':[.5,.3,.2],'PG':[.45,.35,.2],'CP':[.35,.4,.25],'WI':[.3,.4,.3],'UT':[.1,.4,.5],'OF':[.3,.4,.3],'TM':[.5,.3,.2],'SS':[.55,.3,.15]}
STATUS = ['In Service']*17 + ['Standby','Out of Service']
D0 = dt.date(2026,9,1)
def d(x): return x.isoformat()

# ---------------- equipment ----------------
equipment = []; seq = {}
for v in vessels:
    for sc in SYSTEMS:
        cls = [c for c in CLASSES if c[0]==sc]
        n = R.randint(25,45)
        for _ in range(n):
            c = R.choice(cls); key=(v['vessel_id'],sc,c[1]); seq[key]=seq.get(key,0)+1
            num = 1000 + (list(SYSTEMS).index(sc)+1)*100 + seq[key]
            tag = f"{v['vessel_id'][1:]}-{sc}-{c[1]}-{num}"
            yr = R.randint(max(v['in_service_year'],2008), 2025)
            eq = dict(equipment_id=f"EQ{len(equipment)+1:05d}", tag=tag, description=f"{c[2]} {num}", equipment_class=c[2],
                vessel_id=v['vessel_id'], system_code=sc, system_name=SYSTEMS[sc], parent_equipment_id='',
                vendor_id=vendors[R.choice(c[5])]['vendor_id'], model=f"{R.choice('ABCDEFGH')}{R.randint(100,990)}-{R.choice(['M','L','X'])}",
                criticality=R.choices(['A','B','C'], CRIT_P[sc])[0], install_date=d(dt.date(yr,R.randint(1,12),R.randint(1,28))),
                status=R.choice(STATUS), rated_value=round(R.uniform(*c[4]),1) if c[4][1] else '', rated_unit=c[3],
                last_modified=d(D0), is_deleted='N')
            equipment.append(eq)
# parent links: first equipment in each (vessel, system) acts as skid parent for 40% of the rest
by = {}
for e in equipment: by.setdefault((e['vessel_id'],e['system_code']),[]).append(e)
for k, lst in by.items():
    for e in lst[1:]:
        if R.random()<.4: e['parent_equipment_id']=lst[0]['equipment_id']
EQC = list(equipment[0])
w('landing/equipment/equipment_drop_001.csv', equipment, EQC)

def mutate(prev, n_mod, n_new, n_del, when, dropno):
    rows=[]; cur={e['equipment_id']:dict(e) for e in prev}
    for e in R.sample(list(cur.values()), n_mod):
        e=dict(e); f=R.choice(['status','criticality','description'])
        if f=='status': e['status']=R.choice(['In Service','Standby','Out of Service','Under Maintenance'])
        elif f=='criticality': e['criticality']=R.choice(['A','B','C'])
        else: e['description']=e['description']+' (rev)'
        e['last_modified']=d(when); rows.append(e)
    for _ in range(n_new):
        v=R.choice(vessels); sc=R.choice(list(SYSTEMS)); c=R.choice([c for c in CLASSES if c[0]==sc]); num=1900+len(equipment)+len(rows)
        # drop 4 gets an explicit id/tag range: the legacy formula collided with ids already issued in drops 2-3.
        # (drops 2-3 keep the legacy formula so their output is unchanged)
        nid = (1680 + len([r for r in rows if r['is_deleted']=='N' and r['last_modified']==d(when) and r['model'].startswith('N')])) if dropno==4 else len(equipment)+len(rows)+1
        if dropno==4: num += 200
        rows.append(dict(equipment_id=f"EQ{nid:05d}", tag=f"{v['vessel_id'][1:]}-{sc}-{c[1]}-{num}", description=f"{c[2]} {num}",
            equipment_class=c[2], vessel_id=v['vessel_id'], system_code=sc, system_name=SYSTEMS[sc], parent_equipment_id='',
            vendor_id=vendors[R.choice(c[5])]['vendor_id'], model=f"N{R.randint(100,990)}-M", criticality=R.choices(['A','B','C'],CRIT_P[sc])[0],
            install_date=d(when-dt.timedelta(days=R.randint(1,60))), status='In Service', rated_value=round(R.uniform(*c[4]),1) if c[4][1] else '',
            rated_unit=c[3], last_modified=d(when), is_deleted='N'))
    for e in R.sample(list(cur.values()), n_del):
        e=dict(e); e['is_deleted']='Y'; e['status']='Decommissioned'; e['last_modified']=d(when); rows.append(e)
    return rows
d2 = mutate(equipment, 40, 15, 0, D0+dt.timedelta(days=7), 2)
w('landing/equipment/equipment_drop_002.csv', d2, EQC)
d3 = mutate(equipment+d2, 30, 10, 5, D0+dt.timedelta(days=14), 3)
w('landing/equipment/equipment_drop_003.csv', d3, EQC)
d4 = mutate(equipment+d2+d3, 35, 12, 4, D0+dt.timedelta(days=21), 4)
w('holdback/equipment/equipment_drop_004.csv', d4, EQC)
all_eq = {e['equipment_id']:e for e in equipment+d2+d3}   # latest-known view for downstream generators

# ---------------- tasks / parts ----------------
DISC = ['Mechanical','Electrical','Instrumentation','Inspection','Operations']
tasks=[]
for c in CLASSES:
    for t,(iv,hrs) in {'Visual inspection':(30,1.5),'Lubrication & condition check':(90,3),'Functional test':(180,4),'Overhaul / major service':(1460,60)}.items():
        tasks.append(dict(task_id=f"T{len(tasks)+1:04d}", equipment_class=c[2], task_name=f"{c[2]}: {t}", interval_days=iv,
                          discipline=R.choice(DISC if 'Overhaul' not in t else ['Mechanical','Electrical']), est_hours=round(hrs*R.uniform(.8,1.3),1), last_modified='2026-09-01'))
w('landing/tasks/tasks_drop_001.csv', tasks, list(tasks[0]))
parts=[]
for c in CLASSES:
    for k in range(R.randint(4,9)):
        parts.append(dict(part_no=f"P{len(parts)+1:05d}", description=f"{R.choice(['Seal kit','Bearing set','Filter element','Gasket set','Sensor','Impeller','Valve trim','Coupling','Fuse set','Relay'])} for {c[2]}",
            equipment_class=c[2], vendor_id=vendors[R.choice(c[5])]['vendor_id'], unit_cost_usd=round(R.lognormvariate(6,1.1),2),
            lead_time_days=R.choice([7,14,21,30,45,60,90,120]), stock_qty=R.randint(0,25), last_modified='2026-09-01'))
w('landing/parts/parts_drop_001.csv', parts, list(parts[0]))
upd=[]
for p in R.sample(parts, 60):
    p=dict(p); p['unit_cost_usd']=round(p['unit_cost_usd']*R.uniform(.92,1.18),2); p['last_modified']='2026-09-08'; upd.append(p)
w('landing/parts/parts_drop_002.csv', upd, list(parts[0]))

# ---------------- work orders (monthly CSV, 2024-01..2026-11, with dirty rows) ----------------
FAIL = ['Seal leak','Bearing wear','Vibration high','Sensor drift','Overheating','Valve stuck','Electrical fault','Corrosion','Lube oil contamination','Control fault']
WOC = ['wo_id','equipment_id','wo_type','priority','opened_date','closed_date','labour_hours','parts_cost_usd','downtime_hours','failure_mode','status']
eqs=list(all_eq.values()); wid=0
months=[(2024+i//12, i%12+1) for i in range(35)]
for (y,m) in months:
    rows=[]
    for e in eqs:
        inst = dt.date.fromisoformat(e['install_date'])
        first=dt.date(y,m,1)
        if inst>first: continue
        rate={'A':.9,'B':.6,'C':.35}[e['criticality']]
        for _ in range(int(rate)+(1 if R.random()<rate-int(rate) else 0)):
            pm = R.random()<.62; wid+=1
            op=dt.date(y,m,R.randint(1,28)); cl=op+dt.timedelta(days=R.randint(0,3 if pm else 14))
            rows.append(dict(wo_id=f"WO{wid:07d}", equipment_id=e['equipment_id'], wo_type='PM' if pm else R.choice(['CM','CM','CM','Inspection']),
                priority=R.choice(['P1','P2','P3']) if not pm else 'P3', opened_date=d(op), closed_date=d(cl) if R.random()<.97 else '',
                labour_hours=round(R.uniform(1,10) if pm else R.uniform(4,60),1), parts_cost_usd=round(R.lognormvariate(5.2,1.2) if not pm else R.lognormvariate(4,.8),2),
                downtime_hours=0 if pm else round(R.expovariate(1/18),1), failure_mode='' if pm else R.choice(FAIL), status='Closed'))
    for r in R.sample(rows, max(1,int(len(rows)*.006))):          # dirty rows for expectations lab
        k=R.choice(['neg','noeq','dateflip','dup'])
        if k=='neg': r['labour_hours']=-abs(float(r['labour_hours']))
        elif k=='noeq': r['equipment_id']=''
        elif k=='dateflip' and r['closed_date']: r['closed_date']=d(dt.date.fromisoformat(r['opened_date'])-dt.timedelta(days=3))
        else: rows.append(dict(r))
    w(f'landing/work_orders/work_orders_{y}_{m:02d}.csv', rows, WOC)

# ---------------- documents ----------------
from reportlab.lib.pagesizes import A4
from reportlab.lib import colors
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.platypus import SimpleDocTemplate, Paragraph, Table, TableStyle, Spacer, PageBreak
ST = getSampleStyleSheet(); vend = {v['vendor_id']:v for v in vendors}; truth=[]
def tbl(data, widths=None):
    t=Table(data, colWidths=widths); t.setStyle(TableStyle([('GRID',(0,0),(-1,-1),.5,colors.grey),('BACKGROUND',(0,0),(-1,0),colors.HexColor('#e8eef3')),('FONTSIZE',(0,0),(-1,-1),9),('VALIGN',(0,0),(-1,-1),'TOP')])); return t
def build(path, story):
    p=OUT/'docs'/path; p.parent.mkdir(parents=True, exist_ok=True); SimpleDocTemplate(str(p), pagesize=A4, title=Path(path).stem).build(story)

sample = R.sample([e for e in equipment if e['rated_value']!=''], 30)
for e in sample:                                   # datasheets
    v=vend[e['vendor_id']]; dp=round(R.uniform(10,120),1); tmp=R.choice([60,80,120,180,250]); wt=R.randint(200,25000)
    story=[Paragraph(f"EQUIPMENT DATASHEET: {e['equipment_class'].upper()}", ST['Title']), Paragraph(f"Document no. DS-{e['equipment_id'][2:]}  |  Revision {R.choice('ABC')}  |  Vessel {e['vessel_id']}", ST['Normal']), Spacer(1,12),
      tbl([['Field','Value'],['Equipment tag',e['tag']],['Description',e['description']],['Manufacturer',v['vendor_name']],['Model',e['model']],
           ['Rated capacity',f"{e['rated_value']} {e['rated_unit']}"],['Design pressure',f"{dp} barg"],['Design temperature',f"{tmp} degC"],
           ['Dry weight',f"{wt} kg"],['Criticality (SECE ranking)',e['criticality']],['Installation date',e['install_date']]],[170,300]),
      Spacer(1,12), Paragraph("Notes: Values are as-built design data for training purposes (fictional). Supersedes all earlier revisions.", ST['Italic'])]
    build(f"datasheets/datasheet_{e['tag']}.pdf", story)
    truth.append(dict(file=f"datasheets/datasheet_{e['tag']}.pdf", doc_type='datasheet', tag=e['tag'], manufacturer=v['vendor_name'], model=e['model'],
        rated_value=e['rated_value'], rated_unit=e['rated_unit'], design_pressure_barg=dp, design_temp_degc=tmp, dry_weight_kg=wt, criticality=e['criticality'], key_date=e['install_date']))

for c in R.sample(CLASSES, 10):                   # procedures (multi-page)
    steps=[[str(i+1), s, R.choice(['Mechanical','Electrical','Operations']), f"{R.choice([.5,1,2,4])} h"] for i,s in enumerate(
        ['Isolate and lock out per permit-to-work','Depressurise and drain','Remove coupling guard','Inspect seals and bearings','Measure alignment and record','Replace worn components',
         'Re-torque fasteners to spec','Reassemble and leak test','Remove isolations','Run-in and record vibration','Close permit and update CMMS'])]
    story=[Paragraph(f"MAINTENANCE PROCEDURE: {c[2]} major service", ST['Title']), Paragraph(f"Procedure no. MP-{c[0]}{c[1]}-{R.randint(100,999)}  |  Interval: {R.choice([180,365,730,1460])} days", ST['Normal']), Spacer(1,10),
      Paragraph("1. Scope", ST['Heading2']), Paragraph(f"This procedure covers the planned major service of {c[2].lower()} units installed on the vessel fleet. It applies to maintenance technicians and the area authority.", ST['BodyText']),
      Paragraph("2. Safety requirements", ST['Heading2']), Paragraph("Work requires a valid permit-to-work, gas test where applicable, and isolation certificate. PPE: coverall, gloves, safety glasses, hearing protection.", ST['BodyText']), PageBreak(),
      Paragraph("3. Procedure steps", ST['Heading2']), tbl([['#','Step','Discipline','Est. time']]+steps,[25,300,80,60]), Spacer(1,10),
      Paragraph("4. Acceptance criteria", ST['Heading2']), Paragraph("Vibration at rated load below 4.5 mm/s RMS; no leaks after 30 minutes; all records updated in the maintenance system.", ST['BodyText'])]
    build(f"procedures/procedure_{c[0]}_{c[1]}.pdf", story)
    truth.append(dict(file=f"procedures/procedure_{c[0]}_{c[1]}.pdf", doc_type='procedure', tag='', manufacturer='', model='', rated_value='', rated_unit='', design_pressure_barg='', design_temp_degc='', dry_weight_kg='', criticality='', key_date=''))

SEV=['Low','Medium','High']
for i,e in enumerate(R.sample([e for e in equipment if e['criticality'] in 'AB'], 25)):   # inspection reports
    dte=D0-dt.timedelta(days=R.randint(5,200)); cond=R.randint(1,5)
    finds=[[str(k+1), R.choice(FAIL)+' observed', R.choice(SEV), R.choice(['Monitor','Repair at next shutdown','Replace within 30 days','Immediate action']), d(dte+dt.timedelta(days=R.choice([14,30,90,180]))) ] for k in range(R.randint(1,4))]
    story=[Paragraph("INSPECTION REPORT", ST['Title']), tbl([['Field','Value'],['Report no.',f"IR-{dte.year}-{i+1:03d}"],['Equipment tag',e['tag']],['Vessel',e['vessel_id']],['Inspection date',d(dte)],
           ['Inspector',R.choice(['A. Tan','B. Nguyen','C. Santos','D. Okafor','E. Lim'])],['Overall condition (1=poor, 5=good)',str(cond)]],[170,300]), Spacer(1,12),
           Paragraph("Findings", ST['Heading2']), tbl([['#','Finding','Severity','Recommended action','Due date']]+finds,[20,140,55,160,70])]
    build(f"inspections/inspection_{e['tag']}.pdf", story)
    truth.append(dict(file=f"inspections/inspection_{e['tag']}.pdf", doc_type='inspection', tag=e['tag'], manufacturer='', model='', rated_value='', rated_unit='', design_pressure_barg='', design_temp_degc='', dry_weight_kg='', criticality=str(cond), key_date=d(dte)))

for i,v in enumerate(R.sample(vendors, 10)):       # vendor certificates
    iss=dt.date(R.randint(2023,2026),R.randint(1,12),R.randint(1,28)); exp=iss.replace(year=iss.year+R.choice([1,2,3]))
    story=[Paragraph("CERTIFICATE OF CONFORMITY", ST['Title']), tbl([['Field','Value'],['Certificate no.',f"CC-{R.randint(10000,99999)}"],['Issued to',v['vendor_name']],['Standard',R.choice(['ISO 9001:2015','API 617','API 610','IEC 60079','ISO 14001'])],
           ['Scope','Design, manufacture and supply of marine and offshore equipment'],['Issue date',d(iss)],['Expiry date',d(exp)],['Issuing body',R.choice(['Nordic Cert','PacificCert','Meridian Assurance'])]],[170,300])]
    build(f"certificates/certificate_{v['vendor_id']}.pdf", story)
    truth.append(dict(file=f"certificates/certificate_{v['vendor_id']}.pdf", doc_type='certificate', tag='', manufacturer=v['vendor_name'], model='', rated_value='', rated_unit='', design_pressure_barg='', design_temp_degc='', dry_weight_kg='', criticality='', key_date=d(exp)))
w('docs/ground_truth/ground_truth.csv', truth, list(truth[0]))
print(f"equipment={len(equipment)} (+drops 2:{len(d2)} 3:{len(d3)} 4:{len(d4)}) vendors={len(vendors)} parts={len(parts)} tasks={len(tasks)} work_orders~{wid} docs={len(truth)}")
