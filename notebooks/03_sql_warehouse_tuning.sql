-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Lab 3: SQL warehouses: size, read the profile, cluster the data (SQL only)
-- MAGIC **Time:** ~25 min (CORE ~20, STRETCH ~5)
-- MAGIC
-- MAGIC The real `fact_work_order` is small (tens of thousands of rows), so differences would be invisible. Step 1 builds a **scaled-up benchmark copy** in your own schema.
-- MAGIC Run the benchmark queries from the **SQL Editor** (not this notebook) so you can pick the warehouse: first a small warehouse, then a larger one. Cache is turned off so timings are honest.
-- MAGIC
-- MAGIC > Why SQL editor? A notebook on serverless compute does not let you choose a SQL warehouse size. In the editor, use the compute picker (top right).

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT scale DEFAULT '1000';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 1. Build the benchmark tables (about 33M rows, ~50 MB each). Run once.
-- MAGIC `bench_unclustered` is a plain copy. `bench_clustered` is the same data with **liquid clustering** on the columns our queries filter on.

-- COMMAND ----------

-- CORE (the schema normally exists from Lab 1; this makes the notebook self-contained)
CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab');

-- COMMAND ----------

-- CORE
-- REPARTITION(30) writes ~30 files in arbitrary row order: realistic for unsorted arriving data, and it gives data skipping something to skip.
CREATE OR REPLACE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_unclustered') AS
SELECT /*+ REPARTITION(30) */ f.wo_id || '-' || CAST(r.id AS STRING) AS wo_id, f.equipment_id, f.vessel_id,
       date_add(f.opened_date, CAST(r.id % 30 AS INT)) AS opened_date, f.wo_type, f.priority, f.labour_hours,
       f.total_cost_usd, f.downtime_hours, f.failure_mode, f.is_corrective
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order') f
CROSS JOIN (SELECT explode(sequence(1, CAST(:scale AS INT))) AS id) r;

-- COMMAND ----------

-- CORE
SELECT count(*) AS rows FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_unclustered');
-- Expect about 33 million rows at scale 1000 (33,246 x scale).

-- COMMAND ----------

-- CORE: same data, liquid clustered on the filter columns (CLUSTER BY replaces partitioning + ZORDER)
-- delta.targetFileSize = 2 MB: our tables are tiny, so ask for small files; otherwise everything lands in ONE file and there is nothing to prune.
CREATE OR REPLACE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered') CLUSTER BY (vessel_id, opened_date)
TBLPROPERTIES ('delta.targetFileSize' = '2097152')
AS SELECT * FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_unclustered');

-- COMMAND ----------

-- CORE: make sure clustering is applied to all files, then compare table size/file counts
OPTIMIZE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered');

-- COMMAND ----------

-- CORE
EXECUTE IMMEDIATE 'DESCRIBE DETAIL ' || :catalog || '.' || :schema_prefix || 'lab' || '.bench_unclustered';

-- COMMAND ----------

-- CORE
EXECUTE IMMEDIATE 'DESCRIBE DETAIL ' || :catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 2. The benchmark queries (copy into the SQL Editor)
-- MAGIC Replace `<catalog>.<schema>` by your own. Run each three times; note the **second and third** run times as well as the first.
-- MAGIC ```sql
-- MAGIC SET use_cached_result = false;
-- MAGIC -- Q1: selective filter (benefits from data skipping / clustering)
-- MAGIC SELECT count(*), sum(total_cost_usd) FROM <catalog>.<schema>.bench_unclustered
-- MAGIC WHERE vessel_id = 'V03' AND opened_date BETWEEN '2025-03-01' AND '2025-03-31';
-- MAGIC -- Q2: scan + aggregate (benefits from more compute)
-- MAGIC SELECT vessel_id, wo_type, count(*) n, round(sum(total_cost_usd)) cost, round(avg(downtime_hours),1) dt
-- MAGIC FROM <catalog>.<schema>.bench_unclustered GROUP BY ALL ORDER BY cost DESC;
-- MAGIC -- Q3: join to a dimension, aggregate by month
-- MAGIC SELECT date_trunc('month', b.opened_date) m, e.equipment_class, count(*) n
-- MAGIC FROM <catalog>.<schema>.bench_unclustered b JOIN <catalog>.gold.dim_equipment e USING (equipment_id)
-- MAGIC WHERE b.is_corrective GROUP BY ALL ORDER BY m, n DESC;
-- MAGIC ```
-- MAGIC Repeat the same three queries on `bench_clustered` (Q1 is where it should help most).
-- MAGIC
-- MAGIC > Add `SET use_cached_result = false;` at the top of the editor session, or the second and third runs will come from the result cache. In the profile, `from cache` must be false.
-- MAGIC > Do not expect a larger warehouse to be faster on ~50 MB tables: in our measurements it was not. See `docs/labs/lab3_measured_results.md`.
-- MAGIC
-- MAGIC ### How to read the Query Profile
-- MAGIC 1. Open **Query History**, click the statement, then **See query profile**.
-- MAGIC 2. In the top summary: total time, **rows read**, **bytes read**, **files read vs files pruned** (data skipping), **spilled** bytes, **cache hit**.
-- MAGIC 3. In the graph, find the slowest node (darkest). A **Scan** node with big *files read* and few rows output = poor pruning. An **Exchange** (shuffle) with large *spill* = memory pressure.
-- MAGIC 4. Compare Q1 on the two tables: *files pruned* should jump on the clustered table.
-- MAGIC 5. Compare Q2 on small vs larger warehouse: scan time should drop roughly with cluster size until the query becomes shuffle-bound or too short to matter.

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 3. Look at the plan from SQL
-- MAGIC `EXPLAIN` shows the scan and the filters pushed to it.

-- COMMAND ----------

-- CORE
EXPLAIN FORMATTED
SELECT count(*), sum(total_cost_usd) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered')
WHERE vessel_id = 'V03' AND opened_date BETWEEN '2025-03-01' AND '2025-03-31';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH 4. What did our queries cost? (system tables)
-- MAGIC `system.query.history` needs access granted by an admin. Statement metrics for the last day:

-- COMMAND ----------

-- STRETCH (untested in the build workspace: no grant on system.query)
SELECT statement_text, compute.warehouse_id, total_duration_ms, read_rows, read_bytes, read_files, pruned_files, from_result_cache
FROM system.query.history
WHERE executed_by = current_user() AND start_time >= current_timestamp() - INTERVAL 1 DAY
  AND statement_text LIKE '%bench_%'
ORDER BY start_time DESC LIMIT 20;

-- COMMAND ----------

-- STRETCH: changing clustering keys later is a metadata change (no rewrite of existing files until OPTIMIZE)
ALTER TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered') CLUSTER BY (vessel_id, wo_type, opened_date);

-- COMMAND ----------

-- STRETCH: predictive optimization status for the catalog (if enabled, OPTIMIZE/VACUUM run automatically on managed tables)
DESCRIBE CATALOG EXTENDED IDENTIFIER(:catalog);

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Cleanup
-- MAGIC Benchmark tables are large; drop them when done.

-- COMMAND ----------

-- DROP TABLE IF EXISTS IDENTIFIER(:catalog || '.' || :my_schema || '.bench_unclustered');
-- DROP TABLE IF EXISTS IDENTIFIER(:catalog || '.' || :my_schema || '.bench_clustered');
