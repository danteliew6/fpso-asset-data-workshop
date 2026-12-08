-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Checkpoint for Lab 3
-- MAGIC Recreates the two benchmark tables exactly as Lab 3 CORE 1 does (about 33M rows each at scale 1000). Safe to re-run; it replaces existing tables.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT scale DEFAULT '1000';

-- COMMAND ----------

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab');

-- COMMAND ----------

CREATE OR REPLACE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_unclustered') AS
SELECT /*+ REPARTITION(30) */ f.wo_id || '-' || CAST(r.id AS STRING) AS wo_id, f.equipment_id, f.vessel_id,
       date_add(f.opened_date, CAST(r.id % 30 AS INT)) AS opened_date, f.wo_type, f.priority, f.labour_hours,
       f.total_cost_usd, f.downtime_hours, f.failure_mode, f.is_corrective
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order') f
CROSS JOIN (SELECT explode(sequence(1, CAST(:scale AS INT))) AS id) r;

-- COMMAND ----------

CREATE OR REPLACE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered') CLUSTER BY (vessel_id, opened_date)
TBLPROPERTIES ('delta.targetFileSize' = '2097152')
AS SELECT * FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_unclustered');

-- COMMAND ----------

OPTIMIZE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered');

-- COMMAND ----------

SELECT (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_unclustered')) AS unclustered_rows,
       (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.bench_clustered')) AS clustered_rows;
