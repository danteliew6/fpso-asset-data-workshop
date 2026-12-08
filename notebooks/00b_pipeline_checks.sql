-- Databricks notebook source
-- MAGIC %md
-- MAGIC # 00b. Pipeline checks
-- MAGIC Third task of the setup job (and a quick sanity check you can run by hand). Fails if the gold layer looks wrong.
-- MAGIC Table names such as `gold.x` mean `<catalog>.<schema_prefix>gold.x`.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

-- Post-refresh checks (job task, parameter :catalog). Fails the job if any assertion is false.
SELECT assert_true((SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment')) > 1000, 'dim_equipment too small') AS c1,
       assert_true((SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order')) > 20000, 'fact_work_order too small') AS c2,
       assert_true((SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_vessel')) = 6, 'dim_vessel should have 6 rows') AS c3,
       assert_true((SELECT count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order') WHERE equipment_id IS NULL) = 0, 'orphan work orders') AS c4;

-- COMMAND ----------

SELECT 'bronze.work_orders' AS t, count(*) AS n FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze.work_orders')
UNION ALL SELECT 'silver.work_orders_quarantine', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders_quarantine')
UNION ALL SELECT 'gold.fact_work_order', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order')
UNION ALL SELECT 'gold.dim_equipment', count(*) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment');
