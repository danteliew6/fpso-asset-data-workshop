# Lab 2: Lakeflow Spark Declarative Pipelines

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Time:** ~55 min (CORE ~40, STRETCH ~15) | **Notebook:** `notebooks/02_lakeflow_pipeline_lab.sql` | **Pipeline code:** `pipelines/asset_master/*.sql` | **Checkpoint:** `notebooks/02_checkpoint.sql`
**Language:** SQL only. Ingestion uses `read_files` (Auto Loader), change handling uses `AUTO CDC`, quality uses `CONSTRAINT ... EXPECT`. No Python or PySpark `cloudFiles` code is needed.
*One exception:* SQL cannot copy files between volumes; the "new weekly drop" step uses `INSERT OVERWRITE DIRECTORY` into a new sub-folder (SQL) or the Catalog Explorer upload.

## Objective
Build and operate a bronze > silver > gold pipeline: incremental file ingestion, history with SCD Type 2, data-quality rules with a quarantine table, a star schema with PK/FK, and scheduling through a Job.

## Before you start: create your pipeline and setup job in the UI (about 10 minutes)
You work from a **Git folder** that contains this repo (Workspace > Create > Git folder > paste the repo URL). Replace `alice_` below with **your own prefix** everywhere, and `fleet_workshop` with the catalog your facilitator gave you. Click labels follow the documented UI and may differ slightly by release.

**A. Create the pipeline**
1. Sidebar **Jobs & Pipelines** > **Create** > **ETL pipeline**.
2. Name: `asset_master_alice`. Default **Catalog**: `fleet_workshop`. Default **Schema**: `alice_bronze` (the pipeline needs a default schema; the code overrides it per layer).
3. Choose **Add existing assets** (or *Select source code*) and pick the folder `pipelines/asset_master` inside your Git folder (all three files, `01_bronze.sql`, `02_silver.sql`, `03_gold.sql`).
4. Open pipeline **Settings**: compute **Serverless**, **Pipeline mode: Triggered**.
5. In **Settings > Parameters > Edit** add exactly two keys (values are strings, no quotes): `catalog` = `fleet_workshop` and `schema_prefix` = `alice_`. Save.
   (These are *Parameters*, not *Configuration*. The code reads them as `:catalog` and `:schema_prefix`.)

**B. Create the setup job** (setup notebook, then the pipeline, then a check notebook)
1. **Jobs & Pipelines** > **Create** > **Job**. Name: `workshop_setup_alice`.
2. On the job's right-hand side, under **Job parameters**, add two parameters: `catalog` = `fleet_workshop` and `schema_prefix` = `alice_`. (A third, `create_catalog` = `no`, is optional.)
3. Task 1: type **Notebook**, name `setup`, path = `notebooks/00_setup` in your Git folder. Compute: **Serverless**.
4. Task 2: type **Pipeline**, name `run_pipeline`, pick `asset_master_alice`, **Depends on** `setup`.
5. Task 3: type **Notebook**, name `quality_checks`, path = `notebooks/00b_pipeline_checks`, **Depends on** `run_pipeline`.
6. You do **not** have to add parameters on each task: Lakeflow Jobs pushes the job parameters down to notebook and pipeline tasks (notebook widgets and pipeline parameters with the same name receive them). Precedence if you ever set the same key in several places: job run parameters > job parameters > pipeline task parameters > pipeline defaults.
7. **Run now**. Expect about 8-10 minutes; all three tasks green.

To use your own data (NEMO): edit the `concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/<entity>')` paths in `01_bronze.sql`, plus the column lists in `01_bronze.sql` and `02_silver.sql`.

## Steps (CORE)
1. **Read the code** (10 min): open the three SQL files. Find the streaming tables, the AUTO CDC flows, the expectation actions, the gold constraints.
2. **Run it** (5 min): Start the pipeline (or run the Job). Open the graph, click a table, read rows written and expectation counts.
3. **Check results** (10 min): row counts by layer, bronze files ingested, SCD2 versions of a changed item, decommissioned items.
4. **Data quality** (10 min): look at quarantined rows and the expectation metrics from the event log (the notebook asks for your pipeline id: **Pipeline settings > Pipeline ID**).
5. **New weekly drop** (10 min): record before counts, put `equipment_drop_004.csv` into landing, **Start** the pipeline again (**Run pipeline**, not a full refresh), record after counts. Only the new file should be read.

## Steps (STRETCH)
6. Break it on purpose: change a DROP expectation to FAIL UPDATE, read the error, revert. Add your own expectation.
7. Add a schedule or file-arrival trigger on the Job.
8. Inspect `_rescued_data` and talk through schema evolution.

## Expected results
See `docs/labs/lab2_measured_results.md` for the facilitator's measured counts (yours should match closely because the data is deterministic).

## Troubleshooting
| Symptom | Fix |
|---|---|
| Pipeline fails with "schema incompatible" on a gold view | The declared column types must match the query output. Cast explicitly (e.g. `CAST(... AS DOUBLE)`). |
| `event_log(...)` returns nothing | Use the pipeline id (UUID), not the name. Run the pipeline at least once. |
| After editing a table definition nothing changes | Use **Full refresh selection** for that table; use sparingly on streaming tables with history. |
| Auto Loader ignores the new file | It must be a *new* file name/path; re-uploading the same path does not re-ingest. |
| Update fails: a parameter such as `catalog` or `schema_prefix` has no value | **Settings > Parameters** must contain both keys (or the job must define both job parameters). |
| `PERMISSION_DENIED` writing to a volume | Needs `WRITE VOLUME` on `raw.landing`. |

## If you fall behind
Run `notebooks/02_checkpoint.sql`, or just Start the pipeline.
