# Lab 6a (showcase): four focused Genie agents under one domain

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Slot:** 15–20 min demo, or 35 min hands-on if attendees build one agent themselves. **Level:** L250.
**Idea:** one big "ask anything" agent gets worse as scope grows. Several small agents, each on a few curated tables, are easier to tune and govern. A **domain** is the business-area wrapper that groups the data and agents so people find them in one place.

> **SQL-first note:** there is no SQL for creating Genie agents. Attendees use the **UI** (below); the facilitator can use the script shortcut. Everything else (tagging data into a domain, checking benchmark SQL) is SQL.
> **UI caveat:** the click paths below follow the current Genie UI wording as documented; I generated the configs through the API and have **not** clicked through every screen in the browser, so button labels may differ slightly. Run through it once before the session.

## 1. The four agents (reference build)

| Agent | Scope | Data | Native benchmarks | Measured score (API run) | Median latency |
|---|---|---|---|---|---|
| **Fleet Maintenance** | work orders, downtime, cost, corrective share | `mv_maintenance`, `mv_assets`, dims | 15 | **16/16** after one instruction fix (15/16 first run); held-out 6/6 | 21 s (first run 18 s) |
| **Fleet Asset Register** | installed base, age, criticality, PM task library | `mv_assets`, `dim_equipment`, `dim_vessel`, `dim_vendor`, `dim_task` | 10 | **11/11** (10 SQL + 1 decline) | 21 s |
| **Spares & Vendors** | parts, stock, lead time, vendor approval | `dim_part`, `dim_vendor`, `dim_equipment` | 10 | **11/11** (10 SQL + 1 decline) | 18 s |
| **Engineering Documents** | facts AI-extracted from PDFs | `docs.extracted_*`, `dim_equipment` | 10 | **11/11** (10 SQL + 1 decline) | 18 s |

How to read these numbers honestly:
- Scored by running each question through the Genie conversation API and comparing result rows to ground-truth SQL on the raw gold tables. A "decline" question passes if Genie returns no SQL.
- **One run each, small samples.** The instructions were tuned on these questions (Fleet Maintenance first scored 15/16: it returned `61.6` for a share where the check expects `0.616`; correct in substance, fixed with one instruction). The three newer agents' questions are fairly simple, so 11/11 is evidence the setup works, not a claim of production accuracy. Results vary run to run.
- Each benchmark SQL was run first and checked for ties (two tie-prone questions were rewritten before use).
- Latency is 17–28 s per question: do not promise fast answers.
- **Out-of-scope behaviour (tested):** asked "What was the total maintenance cost in 2025?", the Asset Register, Spares and Documents agents all declined and ran no SQL. Only the Documents agent said the data lives elsewhere; none reliably named the Fleet Maintenance agent. Present this as "stays in its lane", not "routes to the right agent".

## 2. Demo flow (10 min)
Ask one question per agent, same vessel story:
1. **Asset Register:** "Which vessel has the most active criticality A assets?" (FPSO Harbour Star, 122)
2. **Fleet Maintenance:** "Which vessel had the most downtime hours?" (FPSO Harbour Star): same vessel, different agent.
3. **Spares & Vendors:** "How many parts have a lead time of 60 days or more and fewer than 5 units in stock?" (11)
4. **Engineering Documents:** "Which equipment class has the most inspection findings?" (Air Compressor, 7)
5. Ask Spares: "What was the total maintenance cost in 2025?" and show it **declining** (scope control).
6. Open the **Benchmarks** tab of one agent and run it live (takes minutes: start it before the demo).

Talking points: curated scope beats giant scope; each agent has its own instructions and benchmarks; permissions come from Unity Catalog and apply to every agent (row filters and masks from lab 6a security work the same way); the domain gives the business-area view across all four.

## 3. Attendee path (UI): build one agent by hand
Paste-ready files are in `genie/agents/<agent>/` (`instructions.md`, `tables.txt`, `example_sql.sql`, `sample_questions.txt`, `benchmarks.csv`). Replace `<catalog>` and `<schema_prefix>` (your prefix, e.g. `jdoe_`; empty if the schemas are shared).

1. **Create:** left nav **Genie** → **New** (Genie agent). Pick the SQL warehouse (serverless). Name it `Spares & Vendors (jdoe)`: add your prefix so personal agents do not collide.
2. **Add data:** **Configure → Data → Add tables**. Add each line from `tables.txt` (metric views are added the same way). For `Engineering Documents`, hide the columns listed in `tables.txt` (`raw_result`, `findings`, …).
3. **Joins:** under each table's relationships, add the joins listed at the bottom of `tables.txt` (many-to-one).
4. **General instructions:** **Configure → Instructions** → paste `instructions.md`.
5. **Example SQL:** same page, **SQL queries** → add each block from `example_sql.sql` (title = comment line, query = SQL).
6. **Sample questions:** paste the lines from `sample_questions.txt`.
7. **Benchmarks:** **Benchmarks** tab → **Add benchmark**: for each row of `benchmarks.csv` paste the question and the expected SQL. Rows with an empty `expected_sql` are "decline" checks: ask them in chat instead and confirm Genie refuses.
8. **Run benchmarks:** **Benchmarks → Run all**. Open each failure, read Genie's SQL, and decide whether to improve the instruction, add an example SQL, or accept the answer.
9. **Share:** **Share** → give colleagues **Can run**. Permissions on the data still apply to each user.

Troubleshooting: table not found → wrong prefix/catalog; no `docs` tables → run notebook 04; metric view missing → notebook 05; empty answers → check you have `SELECT` and `USE SCHEMA`.

## 4. Facilitator shortcut (CLI/API: not SQL)
```bash
python3 genie/build_all_agents.py --profile <profile> --warehouse <warehouse_id> --catalog <catalog> [--schema-prefix jdoe_]
```
Idempotent, looks agents up by title, writes the native benchmarks. Add `--dry-run` to preview. See `genie/README.md`.

## 5. Group everything under one domain

**What a domain is:** a named business area, backed by a **governed tag**, that groups data assets (tables, metric views, dashboards, Genie agents) and hosts **Pages** (business definitions). Genie Ontology uses these as curated context.

**What worked in the reference workspace (SQL):** tagging the data assets behind the four agents into the account's built-in **General** domain:
```sql
-- sql/06a_domain_tag_assets.sql  (parameters: catalog, prefix)
ALTER VIEW <catalog>.<prefix>gold.mv_maintenance SET TAGS ('system.general_domain' = '');
-- ... same for mv_assets, the gold dimensions/fact and the docs.extracted_* tables (12 assets)
```
Verified through `information_schema.table_tags`: all 12 assets carry the tag. Materialized views accepted the tag; not re-tested after a pipeline refresh (a refresh might reset it: re-run the script if needed).

**What did not work:**
- **Genie agents cannot be tagged by SQL or API.** The tag-assignment API accepts only Unity Catalog entity types (catalogs, schemas, tables, volumes, functions, models, …); `genie_spaces` is rejected. Adding an agent to a domain is a **UI** step.
- **Creating a custom domain (for example "Fleet Operations") was not possible in the shared reference account.** A domain needs a governed tag key, and creating tags there is blocked by the account's tag-policy limit. I did not try to force it and did not create any governed tag or domain. The `databricks domains` CLI reads fine (it listed other teams' domains, which I left untouched).
- I could not verify in the UI that the General domain page lists the tagged assets or accepts the agents. Treat step 4 below as unverified.

**UI steps for you or your admin in a workspace with tag-policy quota (unverified click path):**
1. An account admin or tag-policy owner creates a **governed tag** (for example key `fleet_operations`) in the account console / tag policies.
2. **Catalog → Discover → Domains → Create domain**: name "Fleet Operations", link the tag key, add a short description and an owner.
3. Re-run `sql/06a_domain_tag_assets.sql` with the tag key replaced (`SET TAGS ('fleet_operations' = '')`).
4. Open the domain → **Add assets** → add the four Genie agents (and the dashboard, if any). Optionally create a **Page** per KPI (e.g. "Corrective share") that links to the Fleet Maintenance agent.
5. Check as a non-owner user that the domain shows only assets they may see.

**Fallback if no custom domain is possible (what we did):** General-domain tags for the data + one workspace folder holding all four agents (`/Workspace/Users/<you>/Fleet Genie Agents`) + one naming convention (plain business names; personal copies get ` (prefix)`).

**Per-attendee prefixes:** each attendee tags their own schemas (`--vars prefix=jdoe_`) and builds agents titled `... (jdoe)` in their own folder (`--parent` defaults to `Fleet Genie Agents/jdoe`). Only one shared domain is needed; each person's assets just carry the same domain tag.

## 6. Caveats to say out loud
- The agents are tuned on the benchmark questions: scores are small-sample.
- Results vary between runs; answers take ~20 s.
- Genie declines out-of-scope questions but does not reliably tell you which agent to ask.
- Custom-domain creation, Pages and Genie One depend on previews/quotas in your account (see the pre-flight checklist).
- Synthetic, fictional data.
