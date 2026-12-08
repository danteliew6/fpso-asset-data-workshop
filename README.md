# FPSO asset data lakehouse workshop

Hands-on, **SQL-first** labs for a two-session Databricks workshop (about 3 hours each). One synthetic, fictional dataset (a fleet of floating production vessels: equipment register, maintenance task library, spare parts, vendors, work-order history and engineering PDFs) carries you through governance, pipelines, SQL tuning, document AI, metric views, Genie agents, security and AI Search.

You work in **your own Databricks workspace**, from a **Git folder**, with a **personal set of schemas inside a shared catalog**. No CLI is needed.

> All data is synthetic and every vessel, vendor and person is fictional.

## Quick start (attendees, about 20 minutes)

You need: a Unity Catalog workspace with serverless compute and a serverless SQL warehouse, `USE CATALOG` + `CREATE SCHEMA` on the workshop catalog (your facilitator tells you its name, default `fleet_workshop`), and a **prefix** of your own (lowercase letters/digits/underscores, ending in `_`, for example `alice_`).

1. **Clone the repo into a Git folder.** Sidebar **Workspace** > **Create** > **Git folder** > paste this repository's URL > **Create**.
2. **Run `notebooks/00_setup`.** Open it, fill the widgets (`catalog`, `schema_prefix` = your prefix, `create_catalog` = `no`), **Run all**. It creates your schemas and Volumes (`<prefix>raw`, `<prefix>bronze`, `<prefix>silver`, `<prefix>gold`, `<prefix>docs`, `<prefix>security`) and copies the sample data into them. It has one clearly marked Python cell (SQL cannot copy PDFs out of a Git folder) and a UI-upload fallback.
3. **Create your pipeline and setup job in the UI.** Click-by-click steps, including the exact Parameters (`catalog`, `schema_prefix`), are in [`docs/labs/lab2_lakeflow_pipeline.md`](docs/labs/lab2_lakeflow_pipeline.md#before-you-start-create-your-pipeline-and-setup-job-in-the-ui-about-10-minutes). The job runs `00_setup` > pipeline > `00b_pipeline_checks`; define the job parameters `catalog` and `schema_prefix` once and they are pushed down to every task.
4. **Work through the labs** below. In every notebook, fill the same two widgets (`catalog`, `schema_prefix`). Table names such as `gold.fact_work_order` in the text mean `<catalog>.<schema_prefix>gold.fact_work_order`.

Why a prefix? Many attendees can share **one** catalog without colliding: every schema you create is named `<your prefix><layer>`.

## Labs, in order

| # | Module | Notebook | Guide | Time |
|---|---|---|---|---|
| 00 | Setup and data load | `00_setup`, `00b_pipeline_checks` | this README | 20 min |
| 1 | Unity Catalog and governance | `01_unity_catalog_governance` | `docs/labs/lab1_*.md` | 40 min |
| 2 | Lakeflow pipelines (Auto Loader, AUTO CDC, expectations) | `02_lakeflow_pipeline_lab` | `docs/labs/lab2_*.md` | 55 min |
| 3 | SQL warehouses and tuning | `03_sql_warehouse_tuning` | `docs/labs/lab3_*.md` | 25 min |
| 4 | Document parsing, extraction, management | `04_document_intelligence` | `docs/labs/lab4_documents.md` | 30 min |
| 5 | Data modelling and metric views | `05_metric_views` | `docs/labs/lab5_metric_views.md` | 55 min |
| 6a | Genie agents and security | `06a_security` + agents in the UI | `docs/labs/lab6a_*.md`, `genie/README.md` | 35 min |
| 6b | Unity Gateway | `06b_unity_gateway` | `docs/labs/lab6b_unity_gateway.md` | 15 min |
| 6c | Genie Ontology | `06c_genie_ontology` | `docs/labs/lab6c_genie_ontology.md` | 15 min |
| 7 | AI Search over documents | `07_ai_search` | `docs/labs/lab7_ai_search.md` | 30 min |
| 99 | Clean up | `99_cleanup` | this README | 2 min |

Each lab has **CORE** steps (do in the session) and **STRETCH** steps (afterwards). Labs 1, 2, 3 have checkpoint notebooks that rebuild the expected state if you fall behind.

## Genie agents and AI Search (UI)

* **Genie agents:** paste-ready instructions, tables, example SQL, sample questions and benchmarks for four agents (Fleet Maintenance, Fleet Asset Register, Spares & Vendors, Engineering Documents) are in `genie/agents/<agent>/`. Follow [`genie/README.md`](genie/README.md) and `docs/labs/lab6a_multi_agent_domain.md`. The files use `<catalog>.<schema_prefix>` placeholders: find-and-replace them with your values when you paste.
* **AI Search:** create the endpoint and index in the UI (lab 7 guide). A new endpoint plus index can take ~20 minutes, so your facilitator may pre-create the **endpoint**; the index name includes your prefix.

## Bring your own data (NEMO)

The pipeline is parameterised: change the `concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/<entity>')` paths in `pipelines/asset_master/01_bronze.sql` to your own landing Volume, then adjust column lists in `01_bronze.sql` and `02_silver.sql` and the star schema in `03_gold.sql`. Details: [`pipelines/asset_master/README.md`](pipelines/asset_master/README.md).

## Clean up

Run `notebooks/99_cleanup` with your prefix. It drops **only** schemas that start with your prefix (and refuses an empty prefix, so shared schemas are never touched). Also delete your pipeline, job, Genie agents and AI Search index in the UI.

## Repo map

```
notebooks/            labs 00-07, checkpoints, 99_cleanup  (SQL notebooks; widgets: catalog, schema_prefix)
pipelines/asset_master/   Lakeflow pipeline source (SQL, uses pipeline Parameters :catalog and :schema_prefix)
data/                 synthetic CSV drops, PDFs, scans, ground truth (copied into your Volumes by 00_setup)
genie/                Genie agent definitions, paste-ready assets, benchmarks, facilitator scripts
docs/labs/            one guide per lab + measured-results notes from the reference build
sql/                  a few standalone scripts (domain tagging, index/service specs)
scripts/              facilitator helpers (data generator, run_sql.py)
facilitator/          reset scripts
databricks.yml        OPTIONAL facilitator/CLI path (see appendix)
```

## Known limits (read before the session)

* Everything was built and tested by one person in one reference workspace. A real Git-folder clone by a second user has not been tested yet.
* Some features need admin enablement or a supported region: document AI functions (`ai_parse_document`, `ai_extract`) are region-limited; `ai_prep_search` and `ai_search()` are previews; Unity Gateway service policies, Pages and the Genie One API may be off. Each lab has a fallback or a facilitator demo path.
* Lakeflow SQL limits we hit (and worked around, see comments in `pipelines/asset_master/*.sql`): `STREAM(...)` accepts only an unqualified table name, and `AUTO CDC INTO` cannot take `IDENTIFIER(<concatenation>)`, so those parts rely on `USE SCHEMA`.
* Genie answers vary run to run (typical latency 17-25 s); benchmark scores in the guides are small-sample evidence.
* Tag-based access control (ABAC) needs governed tags (account-level quota) and a recent runtime; it is theory-only in the guides unless your account allows it.
* Lineage, audit and query-history cells read `system.*` tables and need the right grants.

---

## Appendix: facilitator / CLI path (optional, secondary)

Attendees do **not** need any of this. A facilitator can pre-build or test an environment without the UI:

```bash
# one-time: catalog may be created by the setup notebook with create_catalog=true
export DATABRICKS_CONFIG_PROFILE=<profile>
databricks bundle deploy -t dev --var schema_prefix=alice_ [--var catalog=<catalog>] [--var create_catalog=true]
databricks bundle run workshop_setup -t dev --var schema_prefix=alice_      # 00_setup > pipeline > checks
databricks bundle run docs_build -t dev --var schema_prefix=alice_          # optional, ~10 min: lab 4 parsing
databricks bundle run workshop_cleanup -t dev --var schema_prefix=alice_    # drops only alice_* schemas
```

* The deployment folder includes the prefix, so several prefixes can be deployed by one person.
* Genie agents by script (no SQL path exists): `python3 genie/build_all_agents.py --catalog <c> --schema-prefix alice_ --warehouse <id>` (see `genie/README.md`).
* AI Search index by script: edit `sql/07_create_index.json`, then `databricks vector-search-indexes create-index --json @sql/07_create_index.json`. Delete the endpoint after the workshop.
* SQL helper with real named parameters: `WAREHOUSE_ID=<id> python3 scripts/run_sql.py sql/06a_domain_tag_assets.sql --vars catalog=<c> schema_prefix=alice_`.
* Regenerate the dataset: `uv run --with reportlab python scripts/generate_data.py` (the scan JPEGs under `data/docs/scans` were produced separately and are shipped as-is).

## License
MIT (see `LICENSE`).
