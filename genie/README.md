# Genie agents for the workshop

Four focused agents over the same governed catalog (one business domain, four scopes):

| Agent | Scope | Data it uses |
|---|---|---|
| **Fleet Maintenance** | work orders, downtime, cost, corrective share | metric views `mv_maintenance`, `mv_assets` + dims |
| **Fleet Asset Register** | what is installed, where, how old, how critical, PM task library | `mv_assets`, `dim_equipment`, `dim_vessel`, `dim_vendor`, `dim_task` |
| **Spares & Vendors** | parts, stock, lead time, vendor approval | `dim_part`, `dim_vendor`, `dim_equipment` |
| **Engineering Documents** | facts extracted from PDFs (datasheets, inspections, certificates) | `docs.extracted_*`, `dim_equipment` |

Each config in `agents/*.json` holds instructions, example SQL, joins, sample questions and **benchmarks** (question + expected SQL). The build script writes the benchmarks into each agent's native **Benchmarks** section, so you can run them in the Genie UI (Benchmarks tab) as well as through the API.

## Build in the UI (attendee path: no CLI, no bundle)
Paste-ready files per agent are in `agents/<agent>/`: `instructions.md`, `tables.txt`, `example_sql.sql`, `sample_questions.txt`, `benchmarks.csv`. Regenerate them with `python3 genie/export_ui_assets.py [--catalog X --schema-prefix Y]` (placeholders `<catalog>` / `<schema_prefix>` are left in by default).
1. **Genie → New**; choose the serverless SQL warehouse; name it with your prefix, e.g. `Spares & Vendors (jdoe)`.
2. **Configure → Data → Add tables**: add every line of `tables.txt` (tables and metric views); hide any listed columns; add the listed joins.
3. **Configure → Instructions**: paste `instructions.md` as the general instructions.
4. **SQL queries**: add each block of `example_sql.sql`.
5. Paste `sample_questions.txt` as sample questions.
6. **Benchmarks → Add**: one per row of `benchmarks.csv` (question + expected SQL). Empty-SQL rows are decline checks: ask them in chat.
7. **Benchmarks → Run all**, read the failures, adjust instructions or example SQL, re-run.
8. **Share** with **Can run**.
Full walkthrough, domain steps and caveats: `docs/labs/lab6a_multi_agent_domain.md`. (Click labels follow the documented UI and were not click-tested in a browser.)

## Facilitator shortcut: build all agents by script (there is no SQL path for creating Genie agents: this uses the REST API through the CLI)

```bash
# shared schemas (instructor reference build)
python3 genie/build_all_agents.py --profile <profile> --warehouse <warehouse_id> --catalog <catalog>

# personal schemas: attendee with prefix 'jdoe_' -> <catalog>.jdoe_gold / jdoe_docs ; titles get ' (jdoe)'
python3 genie/build_all_agents.py --profile <profile> --warehouse <warehouse_id> --catalog <catalog> --schema-prefix jdoe_

# preview without any API call (writes genie/agents/_resolved/*.json)
python3 genie/build_all_agents.py --dry-run --catalog <catalog> --schema-prefix jdoe_
```
Options: `--only fleet_maintenance`, `--recreate` (delete and re-create: new space id), `--no-benchmarks`, `--parent <workspace folder>` (default `/Workspace/Users/<you>/Fleet Genie Agents[/<prefix>]`). It is idempotent: agents are looked up by title and updated in place. The ids are written to `agents_built[_prefix].json`.

Prerequisites: the metric views (notebook 05), the gold tables (pipeline) and, for Engineering Documents, the extracted tables (notebook 04) exist under the same catalog and prefix.

## Measure accuracy
```bash
python3 genie/run_benchmark.py <space_id> --bench genie/bench_<agent>.json --out results.json
```
`bench_*.json` are the questions with ground-truth SQL resolved for the reference catalog (regenerate by resolving `{C}`/`{P}` in `agents/*.json`). The scorer compares result rows to the ground-truth SQL result; questions marked `decline` pass only if Genie returns no query. Ground truth is computed from the raw gold tables, not from Genie.

## Group under one domain
See `docs/labs/lab6a_multi_agent_domain.md` and `sql/06a_domain_tag_assets.sql`. Short version: tag the underlying tables and metric views into the domain with SQL; add the four agents to the domain in the UI (agents cannot be tagged through SQL or API).

## Honest limits
Genie answers vary run to run, latency is typically 17-25 s, and accuracy numbers are small-sample evidence only (the instructions were tuned on these questions).
