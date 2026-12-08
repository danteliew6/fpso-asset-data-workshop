-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Lab 6a (part 1): Security that follows the user: row filters and column masks (SQL only)
-- MAGIC **Time:** ~15 min of the 35-min slot (the rest is the Genie lab).  |  **Prereq:** Lab 5 complete.
-- MAGIC
-- MAGIC The same Unity Catalog policy is enforced for SQL, metric views, dashboards and Genie, using the **querying user's identity**. You will: (1) build an access mapping table, (2) attach a **row filter** (vessel access) and **column masks** (cost columns) to the gold tables, (3) switch your own persona and watch results change.
-- MAGIC
-- MAGIC > **Names:** the CREATE cells are wrapped in `EXECUTE IMMEDIATE` and `__CAT__.__P__` is replaced by your `catalog` and `schema_prefix` widgets. In the text, `gold.x` means `<catalog>.<schema_prefix>gold.x`.
-- MAGIC > **IMPORTANT gotcha:** once a row filter is attached, a user with **no row in the mapping table sees zero rows**. Add your own mapping row first (CORE 3).
-- MAGIC > **Shared catalog?** Only one person (the facilitator) runs CORE 1-2. Everyone else only adds their own mapping row in CORE 3.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 1. Mapping table and policy functions (facilitator, 3 min)
-- MAGIC Pattern: policy logic lives in a **SQL function**; a mapping table decides who sees what. In production, key the mapping on **account groups** and call `is_account_group_member()`; workspace-local groups do not work in these functions. Here we key on `current_user()` so the lab works without group admin rights.

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('-- Mapping table: who may see which vessel, and who may see cost columns.
-- principal = user email (current_user()); vessel_id \'*\' = all vessels. In production use ACCOUNT GROUPS + is_account_group_member().
CREATE OR REPLACE TABLE __CAT__.__P__security.vessel_access (
  principal STRING NOT NULL COMMENT \'User email as returned by current_user()\',
  vessel_id STRING NOT NULL COMMENT \'Vessel the principal may see, or * for all\',
  cost_viewer BOOLEAN NOT NULL COMMENT \'True if the principal may see cost columns\'
) COMMENT \'Row/column security mapping used by the workshop row filter and cost mask\'', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('-- Row filter: true when the caller has \'*\' or the row\'s vessel
CREATE OR REPLACE FUNCTION __CAT__.__P__security.fn_vessel_filter(vessel_id STRING)
RETURNS BOOLEAN
COMMENT \'Row filter: caller sees a row if mapped to * or to that vessel\'
RETURN EXISTS (SELECT 1 FROM __CAT__.__P__security.vessel_access a
               WHERE a.principal = current_user() AND (a.vessel_id = \'*\' OR a.vessel_id = fn_vessel_filter.vessel_id))', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('-- Column masks (one per data type, a mask must return the column type)
CREATE OR REPLACE FUNCTION __CAT__.__P__security.mask_cost_double(v DOUBLE)
RETURNS DOUBLE
COMMENT \'Column mask: NULL unless caller is a cost_viewer\'
RETURN CASE WHEN EXISTS (SELECT 1 FROM __CAT__.__P__security.vessel_access a WHERE a.principal = current_user() AND a.cost_viewer) THEN v ELSE NULL END', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('CREATE OR REPLACE FUNCTION __CAT__.__P__security.mask_cost_decimal(v DECIMAL(12,2))
RETURNS DECIMAL(12,2)
COMMENT \'Column mask: NULL unless caller is a cost_viewer\'
RETURN CASE WHEN EXISTS (SELECT 1 FROM __CAT__.__P__security.vessel_access a WHERE a.principal = current_user() AND a.cost_viewer) THEN v ELSE NULL END', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 2. Attach the policies (facilitator, 3 min)
-- MAGIC Gold objects are **materialized views** created by the pipeline, so use `ALTER MATERIALIZED VIEW` (`ALTER TABLE ... SET ROW FILTER` is rejected for MVs). Masks must return the same type as the column (hence two mask functions). Reference build: the pipeline was refreshed afterwards and all policies persisted (see lab guide for the full-refresh caveat).

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('ALTER MATERIALIZED VIEW __CAT__.__P__gold.fact_work_order SET ROW FILTER __CAT__.__P__security.fn_vessel_filter ON (vessel_id)', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('ALTER MATERIALIZED VIEW __CAT__.__P__gold.dim_equipment SET ROW FILTER __CAT__.__P__security.fn_vessel_filter ON (vessel_id)', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('ALTER MATERIALIZED VIEW __CAT__.__P__gold.fact_work_order ALTER COLUMN labour_cost_usd SET MASK __CAT__.__P__security.mask_cost_double', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('ALTER MATERIALIZED VIEW __CAT__.__P__gold.fact_work_order ALTER COLUMN total_cost_usd SET MASK __CAT__.__P__security.mask_cost_double', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('ALTER MATERIALIZED VIEW __CAT__.__P__gold.fact_work_order ALTER COLUMN parts_cost_usd SET MASK __CAT__.__P__security.mask_cost_decimal', '__CAT__', :catalog), '__P__', :schema_prefix);

EXECUTE IMMEDIATE replace(replace('ALTER MATERIALIZED VIEW __CAT__.__P__gold.dim_part ALTER COLUMN unit_cost_usd SET MASK __CAT__.__P__security.mask_cost_decimal', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

-- Verify what is attached
SELECT 'row filter' AS kind, table_name, filter_name AS policy FROM IDENTIFIER(:catalog || '.information_schema.row_filters')
UNION ALL SELECT 'column mask', table_name || '.' || column_name, mask_name FROM IDENTIFIER(:catalog || '.information_schema.column_masks') ORDER BY 1, 2;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 3. Be two personas (7 min)
-- MAGIC **Persona A** = all vessels + can see cost. **Persona B** = only vessels V01 and V02, cannot see cost. You switch by editing *your own* mapping row. First give yourself persona A and record the baseline.

-- COMMAND ----------

DELETE FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'security.vessel_access') WHERE principal = current_user();
INSERT INTO IDENTIFIER(:catalog || '.' || :schema_prefix || 'security.vessel_access') SELECT current_user(), '*', TRUE;

-- COMMAND ----------

-- PERSONA A baseline. Reference build: 33,246 work orders, 6 vessels, total cost 50,695,300 (approx).
SELECT 'A' AS persona, COUNT(*) AS work_orders, COUNT(DISTINCT vessel_id) AS vessels, ROUND(SUM(total_cost_usd)) AS total_cost
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order');

-- COMMAND ----------

-- Switch to PERSONA B
DELETE FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'security.vessel_access') WHERE principal = current_user();
INSERT INTO IDENTIFIER(:catalog || '.' || :schema_prefix || 'security.vessel_access') SELECT current_user(), 'V01', FALSE UNION ALL SELECT current_user(), 'V02', FALSE;

-- COMMAND ----------

-- PERSONA B. Reference build: 12,381 work orders (5,845 + 6,536), 2 vessels, total cost NULL
SELECT 'B' AS persona, COUNT(*) AS work_orders, COUNT(DISTINCT vessel_id) AS vessels, ROUND(SUM(total_cost_usd)) AS total_cost
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 4. The metric views obey the same policies (3 min)
-- MAGIC Still persona B. You did not touch the metric views: the policy follows the data, whoever queries it, however they query it.

-- COMMAND ----------

SELECT Vessel, MEASURE(`Work Orders`) AS work_orders, ROUND(MEASURE(`Maintenance Cost USD`)) AS cost_usd
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance') GROUP BY ALL ORDER BY ALL;

-- COMMAND ----------

SELECT MEASURE(`Assets`) AS assets_visible FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_assets');  -- reference build: 611 with the initial drops (614 once drop_004 is ingested); not all 1,649 items

-- COMMAND ----------

SELECT COUNT(*) AS parts, MIN(unit_cost_usd) AS min_unit_cost FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_part');  -- unit cost is NULL for persona B

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 5. Reset to persona A

-- COMMAND ----------

DELETE FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'security.vessel_access') WHERE principal = current_user();
INSERT INTO IDENTIFIER(:catalog || '.' || :schema_prefix || 'security.vessel_access') SELECT current_user(), '*', TRUE;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH A. ABAC: policies driven by governed tags (5 min, not verified end to end)
-- MAGIC ABAC attaches one policy to every column carrying a **governed tag**, instead of altering tables one by one:
-- MAGIC ```sql
-- MAGIC -- 1. An account admin creates a governed tag, e.g. key `vessel_key`  (tag policy)
-- MAGIC -- 2. Tag the column
-- MAGIC ALTER TABLE <catalog>.<prefix>gold.some_table ALTER COLUMN vessel_id SET TAGS ('vessel_key');
-- MAGIC -- 3. One policy for the whole schema
-- MAGIC CREATE POLICY vessel_policy ON SCHEMA <catalog>.<prefix>gold
-- MAGIC   ROW FILTER <catalog>.<prefix>security.fn_vessel_filter TO `account users`
-- MAGIC   FOR TABLES MATCH COLUMNS hasTag('vessel_key') AS vid USING COLUMNS (vid);
-- MAGIC ```
-- MAGIC **Reference-build result:** with an *ordinary* (non-governed) tag key the CREATE POLICY failed with `Unknown tag policy key`. So ABAC needs the governed tag created first (account-level permission). We did not create one in the shared reference account, so steps 1-3 were not run end to end.
-- MAGIC
-- MAGIC ## STRETCH B. Does a pipeline refresh keep the policies? (instructor demo)
-- MAGIC Reference build: a normal pipeline update completed and all 2 row filters and 4 masks were still attached. A **full refresh** or a change to the pipeline definition that recreates a view was **not tested**; the safe long-term pattern is to put `WITH ROW FILTER` / `MASK` in the pipeline's own table definitions (or use ABAC).
-- MAGIC
-- MAGIC ## Reset everything
-- MAGIC ```sql
-- MAGIC ALTER MATERIALIZED VIEW <catalog>.<prefix>gold.fact_work_order DROP ROW FILTER;
-- MAGIC ALTER MATERIALIZED VIEW <catalog>.<prefix>gold.dim_equipment DROP ROW FILTER;
-- MAGIC ALTER MATERIALIZED VIEW <catalog>.<prefix>gold.fact_work_order ALTER COLUMN labour_cost_usd DROP MASK;
-- MAGIC ALTER MATERIALIZED VIEW <catalog>.<prefix>gold.fact_work_order ALTER COLUMN total_cost_usd DROP MASK;
-- MAGIC ALTER MATERIALIZED VIEW <catalog>.<prefix>gold.fact_work_order ALTER COLUMN parts_cost_usd DROP MASK;
-- MAGIC ALTER MATERIALIZED VIEW <catalog>.<prefix>gold.dim_part ALTER COLUMN unit_cost_usd DROP MASK;
-- MAGIC ```
-- MAGIC (also saved as `sql/06a_security_reset.sql`)
