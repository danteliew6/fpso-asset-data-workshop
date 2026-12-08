-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Lab 1: Unity Catalog and governance (SQL only)
-- MAGIC **Time:** ~40 min (CORE ~30, STRETCH ~10) | **Compute:** serverless SQL warehouse or serverless notebook
-- MAGIC
-- MAGIC You will: explore the 3-level namespace, create your own schema and volume, grant/revoke access, inspect lineage and audit via system tables.
-- MAGIC Everything is SQL. Set the widgets below; use **your own schema prefix** so labs do not collide.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
-- Principal to practise GRANT/REVOKE with (a colleague's email or an account group). Leave as-is to use yourself for read-only steps.
CREATE WIDGET TEXT practice_principal DEFAULT 'account users';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 1. Explore the namespace: metastore > catalog > schema > table/volume

-- COMMAND ----------

-- CORE
SELECT current_metastore() AS metastore, current_user() AS me, current_catalog() AS current_catalog;

-- COMMAND ----------

-- CORE
SHOW SCHEMAS IN IDENTIFIER(:catalog);

-- COMMAND ----------

-- CORE: managed table vs volume. Tables hold structured data; volumes hold files.
SHOW TABLES IN IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold');

-- COMMAND ----------

-- CORE
EXECUTE IMMEDIATE 'SHOW VOLUMES IN ' || :catalog || '.' || :schema_prefix || 'raw';

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('-- CORE: files in a volume are addressed by a governed path /Volumes/<catalog>/<schema>/<volume>/...
LIST \'/Volumes/__CAT__/__P__raw/landing/equipment\'', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 2. Create your own schema + volume, and look at ownership
-- MAGIC You become the **owner** of anything you create. Owners can grant/revoke and can transfer ownership.

-- COMMAND ----------

-- CORE
CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab') COMMENT 'Personal workshop schema';

-- COMMAND ----------

-- CORE
CREATE VOLUME IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.scratch') COMMENT 'Personal scratch files';

-- COMMAND ----------

-- CORE: create a small managed Delta table from gold, then describe it (look at Owner, Type, Location)
CREATE OR REPLACE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment') AS
SELECT equipment_id, tag, equipment_class, vessel_id, criticality, status
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment') WHERE criticality = 'A';

-- COMMAND ----------

-- CORE
DESCRIBE EXTENDED IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 3. Grants and revokes
-- MAGIC `GRANT`/`REVOKE`/`SHOW GRANTS` do not accept `IDENTIFIER()`, so these cells build the statement as text and run it with `EXECUTE IMMEDIATE` (still SQL). The principal is wrapped in backticks so emails and group names with spaces work.
-- MAGIC
-- MAGIC UC privileges inherit **downwards** (catalog > schema > table). Users also need `USE CATALOG` and `USE SCHEMA` on the parents.

-- COMMAND ----------

-- CORE: grant read on your table to the practice principal
EXECUTE IMMEDIATE 'GRANT USE SCHEMA ON SCHEMA ' || :catalog || '.' || :schema_prefix || 'lab' || ' TO `' || :practice_principal || '`';

-- COMMAND ----------

-- CORE
EXECUTE IMMEDIATE 'GRANT SELECT ON TABLE ' || :catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment TO `' || :practice_principal || '`';

-- COMMAND ----------

-- CORE: who can do what on this table?
EXECUTE IMMEDIATE 'SHOW GRANTS ON TABLE ' || :catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment';

-- COMMAND ----------

-- CORE: revoke it again
EXECUTE IMMEDIATE 'REVOKE SELECT ON TABLE ' || :catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment FROM `' || :practice_principal || '`';

-- COMMAND ----------

-- CORE: comments and tags are governance metadata too (searchable in Catalog Explorer). Tag keys: if your account defines governed tags, pick keys that are not governed or use allowed values.
COMMENT ON TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment') IS 'Criticality A equipment (SECE-ranked), workshop copy';

-- COMMAND ----------

ALTER TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment') SET TAGS ('workshop_use_case' = 'asset_master', 'workshop_site' = 'training');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 4. Lineage
-- MAGIC Open **Catalog Explorer > <catalog>.<prefix>gold.fact_work_order > Lineage** to see the graph (pipeline > silver > gold).
-- MAGIC The same information is queryable. System tables are in the `system` catalog; you need `USE`/`SELECT` on them (an account/metastore admin grants this).
-- MAGIC Lineage tables can lag by a few minutes after a pipeline run.
-- MAGIC
-- MAGIC > Facilitator note: the `system.access.*` queries below could not be executed in the build workspace (the build user had no `USE SCHEMA` on `system.access`). They use documented column names but are **untested**; check them in a workspace where you have the grant.

-- COMMAND ----------

-- CORE: upstream sources of a gold table
SELECT DISTINCT source_table_full_name, source_type, entity_type, event_time
FROM system.access.table_lineage
WHERE target_table_full_name = :catalog || '.' || :schema_prefix || 'gold.fact_work_order'
ORDER BY event_time DESC LIMIT 20;

-- COMMAND ----------

-- CORE: column-level lineage for one column
SELECT source_table_full_name, source_column_name, target_column_name
FROM system.access.column_lineage
WHERE target_table_full_name = :catalog || '.' || :schema_prefix || 'gold.fact_work_order' AND target_column_name = 'total_cost_usd'
LIMIT 20;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH 5. Audit: who did what?

-- COMMAND ----------

-- STRETCH: your own recent actions in UC
SELECT event_time, action_name, request_params['full_name_arg'] AS object
FROM system.access.audit
WHERE service_name = 'unityCatalog' AND user_identity.email = current_user() AND event_date >= current_date() - 1
ORDER BY event_time DESC LIMIT 25;

-- COMMAND ----------

-- STRETCH: grant/revoke activity on the workshop catalog (last 2 days)
SELECT event_time, user_identity.email AS actor, action_name, request_params
FROM system.access.audit
WHERE service_name = 'unityCatalog' AND action_name IN ('updatePermissions') AND event_date >= current_date() - 2
ORDER BY event_time DESC LIMIT 25;

-- COMMAND ----------

-- STRETCH: table access: which tables were read most this week?
SELECT source_table_full_name, count(*) AS reads
FROM system.access.table_lineage
WHERE event_date >= current_date() - 7 AND source_table_full_name LIKE :catalog || '.%'
GROUP BY 1 ORDER BY reads DESC LIMIT 10;

-- COMMAND ----------

-- STRETCH: information_schema, the SQL-standard view of metadata, always available per catalog
SELECT table_schema, table_name, table_type, comment
FROM IDENTIFIER(:catalog || '.information_schema.tables')
WHERE table_schema IN ('gold','silver','bronze') ORDER BY 1, 2;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## Cleanup (optional)
-- MAGIC `DROP SCHEMA ... CASCADE` removes your personal schema, its tables and volumes.

-- COMMAND ----------

-- DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :my_schema) CASCADE;
