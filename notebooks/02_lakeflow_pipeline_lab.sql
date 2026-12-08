-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Lab 2: Lakeflow Spark Declarative Pipelines (SQL only)
-- MAGIC **Time:** ~55 min (CORE ~40, STRETCH ~15) | **Pipeline code:** `pipelines/asset_master/01_bronze.sql`, `02_silver.sql`, `03_gold.sql`
-- MAGIC
-- MAGIC You created the pipeline and the setup job in the UI (see `docs/labs/lab2_lakeflow_pipeline.md`). In this lab you read it, run it, query what it produced, break it on purpose, and ingest a new weekly drop.
-- MAGIC Everything is SQL: `read_files` (Auto Loader), `CREATE STREAMING TABLE`, `AUTO CDC`, `EXPECT`, materialized views. Python is not used.
-- MAGIC
-- MAGIC Notebook parameters: `catalog`, `pipeline_id` (copy it from the pipeline's URL or settings page).

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT pipeline_id DEFAULT '';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 1. Read the pipeline, then run it
-- MAGIC 1. Open the pipeline in **Jobs & Pipelines**. Open `01_bronze.sql`, `02_silver.sql`, `03_gold.sql` in the editor. Find: `STREAM read_files(...)`, `CONSTRAINT ... EXPECT`, `AUTO CDC INTO`, `STORED AS SCD TYPE 2`, `PRIMARY KEY`.
-- MAGIC 2. Click **Start** (or run the Job). Watch the **graph**: bronze (6) > silver > gold. Click a table to see rows written and **expectation** pass/fail counts.
-- MAGIC
-- MAGIC Then come back here and query the results.

-- COMMAND ----------

-- CORE: row counts by layer
SELECT 'bronze.equipment' t, count(*) n FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze.equipment')
UNION ALL SELECT 'silver.equipment_clean', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_clean')
UNION ALL SELECT 'silver.equipment_history (SCD2 versions)', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_history')
UNION ALL SELECT 'gold.dim_equipment (latest per item)', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment')
UNION ALL SELECT 'bronze.work_orders', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze.work_orders')
UNION ALL SELECT 'silver.work_orders_quarantine', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders_quarantine')
UNION ALL SELECT 'silver.work_orders', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders')
UNION ALL SELECT 'gold.fact_work_order', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 2. Auto Loader: what did it ingest?
-- MAGIC Each file is ingested exactly once; bronze keeps the file name for lineage.

-- COMMAND ----------

-- CORE
SELECT _source_file, count(*) AS rows
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze.equipment') GROUP BY 1 ORDER BY 1;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 3. SCD Type 2: history of a changed item
-- MAGIC Items that changed in drops 2 and 3 have several versions. `__START_AT` / `__END_AT` bound each version (`__END_AT` is null for the open one).

-- COMMAND ----------

-- CORE: items with more than one version
SELECT equipment_id, count(*) AS versions
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_history')
GROUP BY 1 HAVING count(*) > 1 ORDER BY versions DESC, equipment_id LIMIT 10;

-- COMMAND ----------

-- CORE: look at the versions of one of them (replace the id with one from the result above)
SELECT equipment_id, tag, status, criticality, description, __START_AT, __END_AT
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_history')
WHERE equipment_id = (SELECT equipment_id FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_history') GROUP BY 1 HAVING count(*) > 1 ORDER BY equipment_id LIMIT 1)
ORDER BY __START_AT;

-- COMMAND ----------

-- CORE: time travel in the business sense: "what did the register say on 10 Sep 2026?"
SELECT count(*) AS items_in_register_on_10sep,
       sum(CASE WHEN status = 'In Service' THEN 1 ELSE 0 END) AS in_service
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_history')
WHERE __START_AT <= DATE'2026-09-10' AND (__END_AT IS NULL OR __END_AT > DATE'2026-09-10');

-- COMMAND ----------

-- CORE: deletes: items decommissioned in the feed (open version closed)
SELECT equipment_id, tag, status, is_decommissioned
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment') WHERE is_decommissioned LIMIT 10;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 4. Data quality: expectations
-- MAGIC `02_silver.sql` shows the three actions: **warn** (keep row, count it), **drop** (remove row), **fail** (stop the update). Bad rows are also captured in `silver.work_orders_quarantine`.

-- COMMAND ----------

-- CORE: the quarantined rows and why
SELECT quarantine_reason, count(*) AS rows
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders_quarantine') GROUP BY 1;

-- COMMAND ----------

-- CORE: expectation metrics from the pipeline event log (needs the pipeline_id widget)
SELECT exp.dataset, exp.name, SUM(exp.passed_records) AS passed, SUM(exp.failed_records) AS failed
FROM (
  SELECT explode(from_json(details:flow_progress.data_quality.expectations,
         'array<struct<name:string,dataset:string,passed_records:bigint,failed_records:bigint>>')) AS exp
  FROM event_log(:pipeline_id)
  WHERE event_type = 'flow_progress' AND details:flow_progress.data_quality.expectations IS NOT NULL
)
GROUP BY exp.dataset, exp.name ORDER BY exp.dataset, exp.name;

-- COMMAND ----------

-- CORE: the warn-only rule keeps rows: how many work orders closed before they opened?
SELECT count(*) AS date_anomalies FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order') WHERE date_anomaly;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 5. Ingest a new weekly drop (incremental)
-- MAGIC `holdback/equipment/equipment_drop_004.csv` is the next weekly file. Put it in the landing folder, then **Start** the pipeline again: only the new file is read.
-- MAGIC
-- MAGIC **Step A: copy the file into landing.** SQL has no file-copy command; use whichever is easiest:
-- MAGIC - **UI (no code):** Catalog Explorer > `raw` > `holdback` > `equipment` > drop_004 > download, then `landing` > `equipment` > **Upload to this volume**; or
-- MAGIC - **SQL (works because it writes into a *new sub-folder*, so existing files are untouched):** run the next cell.
-- MAGIC > Do not run `INSERT OVERWRITE DIRECTORY` against the `equipment` folder itself; it would replace the existing drops.

-- COMMAND ----------

-- CORE: capture the "before" numbers first
SELECT (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_history')) AS history_versions_before,
       (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment')) AS dim_rows_before;

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('-- CORE: copy drop_004 into a new sub-folder of landing/equipment (Auto Loader reads sub-folders too).
-- EXCEPT (_rescued_data): read_files adds that helper column; it must not be written into the new CSV.
INSERT OVERWRITE DIRECTORY \'/Volumes/__CAT__/__P__raw/landing/equipment/drop_004\'
USING CSV OPTIONS (header \'true\')
SELECT * EXCEPT (_rescued_data) FROM read_files(\'/Volumes/__CAT__/__P__raw/holdback/equipment\', format => \'csv\', header => true)', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

-- MAGIC %md
-- MAGIC **Step B:** start the pipeline (UI **Start**, or run the Job). It should ingest one new file. Check the **update details**: bronze.equipment reads ~51 rows, not the whole history.

-- COMMAND ----------

-- CORE: "after" numbers; expect more versions, a few more dim rows, some more decommissioned items
SELECT (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_history')) AS history_versions_after,
       (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment')) AS dim_rows_after,
       (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment') WHERE is_decommissioned) AS decommissioned_after;

-- COMMAND ----------

-- CORE: files seen so far
SELECT _source_file, count(*) AS rows FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze.equipment') GROUP BY 1 ORDER BY 1;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH 6. Break it on purpose
-- MAGIC 1. In `02_silver.sql`, change `ON VIOLATION DROP ROW` on `labour_non_negative` to `ON VIOLATION FAIL UPDATE`; **Start** and read the error; revert.
-- MAGIC 2. Add an expectation of your own, e.g. `CONSTRAINT rated_positive EXPECT (rated_value IS NULL OR rated_value > 0)` on `silver.equipment_clean`.
-- MAGIC
-- MAGIC ## STRETCH 7. Schedule it
-- MAGIC Open the **Job** `asset_master_refresh` (pipeline task then a SQL check task). Add a schedule or a **file arrival** trigger on the landing volume.
-- MAGIC
-- MAGIC ## STRETCH 8. Where is the schema contract?
-- MAGIC Look at `_rescued_data` in a bronze table: Auto Loader keeps unexpected columns there instead of failing.

-- COMMAND ----------

-- STRETCH
SELECT _rescued_data IS NOT NULL AS has_rescued, count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze.equipment') GROUP BY 1;
