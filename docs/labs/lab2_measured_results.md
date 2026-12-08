# Lab 2: measured results (reference workspace)

All numbers come from queries run against the deployed pipeline `asset_master` (serverless, bundle target `dev`). The data is deterministic (seed 42), so a clean run in another workspace should give the same counts.

## Row counts after the first full run (drops 1-3 only)
| Table | Rows | Note |
|---|---|---|
| bronze.equipment | 1,724 | 1,624 + 55 + 45 across 3 files |
| silver.equipment_history (SCD2 versions) | 1,719 | 1,724 rows minus 5 deletes (a delete closes a version, it adds none) |
| gold.dim_equipment | 1,649 | latest version per item; 5 are `is_decommissioned` |
| bronze.vendors / vessels / tasks / parts | 20 / 6 / 124 / 241 | parts = 181 + 60 price updates |
| silver.parts (SCD1) | 181 | price updates overwrite |
| bronze.work_orders | 33,386 | |
| silver.work_orders_validated | 33,294 | 92 rows dropped by expectations |
| silver.work_orders_quarantine | 92 | 37 missing equipment_id + 55 negative labour_hours |
| silver.work_orders (de-duplicated) | 33,246 | 48 duplicates removed by AUTO CDC on wo_id |
| gold.fact_work_order | 33,246 | 43 rows flagged `date_anomaly` (closed before opened; warn-only rule keeps them) |
| gold.dim_vessel / dim_vendor / dim_part / dim_task / dim_date | 6 / 20 / 181 / 124 / 1,461 | |

Orphan check: 0 work orders without a matching `dim_equipment` row. Constraints: 10 PK/FK defined on gold (informational).

## Expectation metrics (from `event_log`)
Only work orders had failures: `closed_after_opened` 43 failed (kept, warn); `equipment_present` 37 failed (dropped); `labour_non_negative` 55 failed (dropped); `wo_id_present` 0 (FAIL UPDATE rule never triggered). All equipment, parts, vendors, vessels and tasks expectations: 0 failures.

## New weekly drop (incremental) - before vs after
Procedure: full refresh (clean state) -> record counts -> copy `holdback/equipment/equipment_drop_004.csv` into `landing/equipment/drop_004/` with SQL -> normal (non-full) update -> record counts.

| Metric | Before | After | Change |
|---|---|---|---|
| bronze.equipment rows | 1,724 | 1,775 | +51 = exactly the new file |
| silver.equipment_history versions | 1,719 | 1,766 | +47 (51 rows - 4 deletes) |
| gold.dim_equipment rows | 1,649 | 1,661 | +12 new items |
| decommissioned items | 5 | 9 | +4 |
| gold.fact_work_order | 33,246 | 33,246 | unchanged |

Per-file ingestion after the update: drop 001 = 1,624 rows, drop 002 = 55, drop 003 = 45, drop_004 = 51. Each file was read once. (Per-flow `num_output_rows` was not available from the event log in this workspace, so incrementality is shown by the bronze row delta, not by a flow metric.)

## Things that went wrong while building (so you do not repeat them)
1. **Gold column type mismatch**: a declared `DOUBLE` for `age_years` conflicted with the inferred `DECIMAL(14,1)`; the update failed and retried several times. Cast explicitly.
2. **`read_files` adds `_rescued_data`**: copying a CSV with `SELECT *` wrote that column into the new file and Auto Loader failed with "unknown fields". The notebook now uses `SELECT * EXCEPT (_rescued_data)`.
3. **Deleting a file Auto Loader had already discovered** (but not yet processed) made the stream fail with "file not found". Recovery: full refresh of the affected tables.
4. **Generator bug found by the test**: the original `equipment_drop_004.csv` re-used existing IDs for its "new" items, so `dim_equipment` did not grow. Fixed in `scripts/generate_data.py` (drops 1-3 are byte-identical to before) and the corrected file was re-uploaded to `raw.holdback`.

## Resetting the reference workspace to the pre-lab state
The reference workspace currently has drop_004 ingested. Facilitator note: to re-run the lab live (CLI): `databricks fs rm -r dbfs:/Volumes/fleet_workshop/raw/landing/equipment/drop_004` then start the pipeline with **full refresh**.
