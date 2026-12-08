-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Checkpoint for Lab 1
-- MAGIC Restores the state expected at the end of Lab 1: your personal schema, a scratch volume, and the `critical_equipment` table. Safe to re-run.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

CREATE SCHEMA IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab') COMMENT 'Personal workshop schema';

-- COMMAND ----------

CREATE VOLUME IF NOT EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.scratch');

-- COMMAND ----------

CREATE OR REPLACE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment') AS
SELECT equipment_id, tag, equipment_class, vessel_id, criticality, status
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_equipment') WHERE criticality = 'A';

-- COMMAND ----------

SELECT 'checkpoint ok' AS status, count(*) AS rows FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab' || '.critical_equipment');
