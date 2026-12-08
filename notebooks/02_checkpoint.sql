-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Checkpoint for Lab 2
-- MAGIC Restores the pipeline outputs. If tables are missing or stale: open the pipeline and choose **Start** (use **Full refresh** if you changed the code and want a clean rebuild).
-- MAGIC Then run the verification cell below. It checks the same things as the job's SQL check task.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

SELECT assert_true((SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment')) > 1000, 'dim_equipment too small: run the pipeline') AS dim_equipment_ok,
       assert_true((SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order')) > 20000, 'fact_work_order too small: run the pipeline') AS fact_ok,
       (SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders_quarantine')) AS quarantined_rows;
