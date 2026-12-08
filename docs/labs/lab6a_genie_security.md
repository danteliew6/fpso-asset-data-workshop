# Lab 6a: Security that follows the user, and a governed Genie agent (Day 2, 35 min)

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Notebook:** `notebooks/06a_security.sql` (SQL only) | **Genie agent:** `Fleet Maintenance` (created by `genie/build_agent.py`, or in the UI) | **Prereq:** Lab 5 complete (metric views exist).
**Time plan:** CORE 30 min = security notebook 15 + Genie 15; STRETCH 5 min.

## Objective
(1) Attach a row filter and column masks to the gold tables and prove two personas see different data. (2) Build or use a Genie agent grounded on the **metric views**, run a benchmark, and confirm the same security applies when you ask in natural language.

## Part 1: Security (15 min, SQL)
Run `notebooks/06a_security.sql` CORE 1-5. Pattern: a **mapping table** (`security.vessel_access`: principal, vessel_id or `*`, cost_viewer) + one **row-filter function** + two **mask functions** (a mask must return the column's type, so one for DOUBLE and one for DECIMAL).

| Step | Do | Expect (reference build) |
|---|---|---|
| 1 | Facilitator creates mapping table + functions, attaches policies with `ALTER MATERIALIZED VIEW ... SET ROW FILTER / SET MASK` | 2 row filters + 4 column masks listed in `information_schema` |
| 2 | Add your own mapping row as **persona A** (`*`, cost viewer) | 33,246 work orders, 6 vessels, total cost 50,695,300 |
| 3 | Switch to **persona B** (V01 + V02, not a cost viewer) | 12,381 work orders (5,845 + 6,536), 2 vessels, total cost **NULL** |
| 4 | Query the **metric views** as B | `mv_maintenance` shows only FPSO Meridian and Harbour Star, cost NULL; `mv_assets` = 611 assets with the initial drops (614 once `drop_004` is ingested) |
| 5 | Reset to persona A | Back to 33,246 |

**Gotchas**
- Gold objects are **materialized views**: `ALTER TABLE ... SET ROW FILTER` is rejected; use `ALTER MATERIALIZED VIEW`.
- With a row filter attached, a user with **no mapping row sees zero rows**. Add your own row first.
- Row filters apply to the **object owner too** (we saw our own queries filtered).
- Shared catalog? Only the facilitator attaches policies; attendees only edit their own mapping row.
- Production: key the mapping on **account groups** with `is_account_group_member()`. Workspace-local groups do not work in these functions.

## Part 2: Genie agent (15 min)
**CORE (instructor pre-creates the agent; attendees explore it):**
1. Open `Fleet Maintenance`. Look at **Data**: two metric views (`mv_maintenance`, `mv_assets`) and three dimension tables, with two join definitions.
2. Look at **Instructions**: the text and six example SQL queries below.
3. Ask 5 questions from the benchmark list (below). For each, open **Show SQL** and confirm it uses `MEASURE()` on the metric view.
4. Ask the forecast question ("What will the downtime be next year for FPSO Meridian?") and see how the agent responds.
5. Switch yourself to **persona B** (Part 1 step 3), ask "How many work orders are there in total?" and "What was the total maintenance cost in 2025?", then switch back.

**STRETCH:** build the agent yourself in the UI from scratch (New > Genie agent, add the two metric views and three tables, paste instructions), or run the benchmark in the UI (Benchmarks tab, Run).

### Instructions text (v2, final)
```
You answer questions about maintenance work orders and the equipment register for a fleet of floating production vessels (fictional workshop data).
Use the metric views mv_maintenance (work orders, downtime, cost) and mv_assets (equipment register) for KPIs. Always query metric view measures with MEASURE() and GROUP BY ALL.
Data covers work orders opened from 2024-01 to 2026-11. 'This year' means 2026. Costs are in USD. Downtime is in hours. Criticality A is the most critical equipment, C the least.
Definitions: 'corrective' = wo_type CM (unplanned). 'Planned' = PM. 'Open' work order = no closed date. 'Active asset' = not decommissioned.
When a question asks 'which' or 'top N', return the names/tags with the measure, ordered descending, limited to exactly N rows (use ROW_NUMBER or LIMIT; if there is a tie at the cutoff, break it alphabetically and mention the tie in the text). For 'how many assets' use Active Assets unless the user says 'including decommissioned'.
Do not forecast or predict. If asked for a forecast, a future value, or anything the data cannot answer (weather, people, PM compliance which needs due dates), do not run a query: reply that it cannot be answered from this data and offer the closest historical metric.
Average age and criticality questions about equipment come from mv_assets. Failure modes only exist on corrective work orders.
```
### Example SQL (six, none identical to a benchmark question)
```sql
-- Work orders and downtime hours by region
SELECT Region, MEASURE(`Work Orders`) AS work_orders, MEASURE(`Downtime Hours`) AS downtime_hours FROM fleet_workshop.gold.mv_maintenance GROUP BY ALL ORDER BY work_orders DESC

-- Corrective share by process system
SELECT System, MEASURE(`Corrective Share`) AS corrective_share FROM fleet_workshop.gold.mv_maintenance GROUP BY ALL ORDER BY corrective_share DESC

-- Maintenance cost by failure mode
SELECT `Failure Mode`, MEASURE(`Maintenance Cost USD`) AS cost_usd FROM fleet_workshop.gold.mv_maintenance WHERE `Failure Mode` <> 'None recorded' GROUP BY ALL ORDER BY cost_usd DESC

-- Assets by criticality and status
SELECT Criticality, Status, MEASURE(`Active Assets`) AS active_assets FROM fleet_workshop.gold.mv_assets GROUP BY ALL ORDER BY ALL

-- Work orders by quarter and type
SELECT `Opened Quarter`, `Work Order Type`, MEASURE(`Work Orders`) AS work_orders FROM fleet_workshop.gold.mv_maintenance GROUP BY ALL ORDER BY ALL

-- Critical equipment work orders by vessel in 2026
SELECT Vessel, MEASURE(`Critical Equipment Work Orders`) AS critical_wos FROM fleet_workshop.gold.mv_maintenance WHERE `Opened Year` = 2026 GROUP BY ALL ORDER BY critical_wos DESC
```

## Measured results (reference workspace, serverless warehouse)
Benchmark = 16 questions (15 data questions with ground-truth SQL on the raw gold tables, 1 should-decline). Strict scoring: same row count and every ground-truth value present (numbers within 0.5%). Files: `genie/benchmarks.json`, `genie/results_v1.json`, `genie/results_v2.json`.

| Run | Score | Median latency | Max latency |
|---|---|---|---|
| v1 instructions (3 lines of context) | **14/16** | 20.4 s | 46.5 s |
| v2 instructions (definitions, top-N rule, no-forecast rule) | **15/16** | 20.2 s | 23.5 s |
| Held-out set, 6 new questions never used for tuning (v2) | **6/6** | 17.0 s | 20.0 s |

**What failed, honestly**
- **v1, "top 5 equipment tags":** Genie used `RANK()` and returned 6 rows because of a tie at 16 corrective work orders (and said so). Defensible, but not "exactly 5"; fixed with a top-N/tie rule in v2.
- **v1, forecast question:** Genie did not decline: it returned yearly history and said there was no 2027 value. Fixed with a no-forecast rule in v2.
- **v2, "share of work that is planned":** Genie answered **61.61 %** (correct) but the ground truth was the fraction 0.6161, so strict scoring marked it a miss. This question **passed in v1**: results vary run to run. Treat 15/16 as 16/16 on substance, but expect this kind of unit/format variation.
- **Held-out:** the first run showed 5/6 because *our ground-truth query* was broken (`ORDER BY` on an expression), not Genie. After fixing it: 6/6.
- **Flat data caveat:** the winner for "highest average cost per work order" is Offloading at 1,545.79 vs Utilities at 1,544.03 (0.1% apart), because the synthetic data is uniform. A discriminating question needs real data. The instructions were tuned on 16 questions; the 6/6 held-out set is small, so do not read it as a general accuracy figure.
- **Latency:** typically 17-24 s per question (one 46.5 s outlier in v1). Do not promise sub-10-second answers.

## Persona check through Genie (same agent, my mapping row toggled, questions run as the calling user)
| Question | Persona B (V01+V02, no cost) | Persona A |
|---|---|---|
| Total work orders | **12,381** | 33,246 |
| Total maintenance cost in 2025 | **0.0** (see warning) | 17,958,575 |
| Average unit cost of spare parts | **NULL** | 191.00 |
| Active assets per vessel | 2 vessels (317, 294) | 6 vessels |

> **Warning:** for persona B the masked cost came back as `0.0` through Genie, not as an empty value. A mask that returns NULL can look like zero after aggregation or formatting. Teach attendees to check this, or choose a mask that is explicit (for example a text placeholder in a text column).

**Limit of this test:** it used one user toggling their own mapping row, not two different identities. It shows the filter and mask are evaluated per query for the caller. We did not test a different user or service principal, nor a non-owner user needing access to the mapping table.

## ABAC (stretch, not verified end to end)
ABAC applies one policy to every column carrying a **governed tag** (`CREATE POLICY ... MATCH COLUMNS hasTag('key') ...`). In the reference build, `CREATE POLICY` with an ordinary tag key failed: `Unknown tag policy key`. The tag must first exist as a governed tag (an account-level object). We did not create one in the shared reference account, so we have only the failure, not a working ABAC demo. Show the syntax from the notebook as theory unless your admin can create a governed tag.

## Do policies survive a pipeline refresh?
With 2 row filters and 4 masks attached, a normal pipeline update completed and all policies were still attached. **Not tested:** a full refresh, or a definition change that recreates a view. Safer pattern: declare `WITH ROW FILTER` / masks in the pipeline's table definitions.

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| Everything returns 0 rows after Part 1 | You have no mapping row; insert one (step 2) |
| `ALTER TABLE ... SET ROW FILTER` fails ("is a view") | Gold objects are materialized views; use `ALTER MATERIALIZED VIEW` |
| Mask creation/attach fails with a type error | The mask return type must equal the column type (DOUBLE vs DECIMAL(12,2)) |
| `CREATE POLICY` fails `Unknown tag policy key` | ABAC needs a governed tag, not an ordinary tag |
| Genie ignores `MEASURE()` or picks raw tables | Check the metric views are in the agent's **Data** section and the instructions mention them |
| Create-agent API: "Invalid id" | IDs must be 32 lowercase hex characters, and collections must be sorted by id |
| Answers vary run to run | Expected; use benchmarks to track, and keep a human eye on generated SQL |

## Non-SQL steps (flagged)
Creating the Genie agent has no SQL path: attendees use the UI (paste-ready assets in `genie/agents/<agent>/`, steps in `lab6a_multi_agent_domain.md`). Facilitator / CLI option: `python3 genie/build_agent.py --catalog <c> --warehouse <w>` (calls the Genie REST API) and `genie/run_benchmark.py <space_id>`. Everything else in this lab is SQL.

## Reset
`sql/06a_security_reset.sql` drops the 2 row filters and 4 masks. The reference workspace is left in this reset state before the workshop.
