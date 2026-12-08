-- Databricks notebook source
-- MAGIC %md
-- MAGIC # 99. Clean up (drops only YOUR schemas)
-- MAGIC Drops every schema that starts with your `schema_prefix` (raw, bronze, silver, gold, docs, security, gateway, lab) **and everything in them**, including the Volumes. It is a SQL scripting block that **raises an error before any DROP** when the prefix is empty, so a shared catalog's schemas are never touched.
-- MAGIC Also delete your pipeline, job, Genie agents and (if you created one) your AI Search index in the UI.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

BEGIN
  -- Guard: with an empty prefix these names would be the SHARED schemas (raw, bronze, ...), so stop before any DROP.
  IF :schema_prefix IS NULL OR trim(:schema_prefix) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Refusing to drop unprefixed (shared) schemas. Set the schema_prefix widget to YOUR prefix, for example alice_';
  END IF;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'security') CASCADE;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'docs') CASCADE;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold') CASCADE;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver') CASCADE;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'bronze') CASCADE;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'raw') CASCADE;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'gateway') CASCADE;
  DROP SCHEMA IF EXISTS IDENTIFIER(:catalog || '.' || :schema_prefix || 'lab') CASCADE;
END;
