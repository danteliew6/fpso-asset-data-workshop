-- =====================================================================
-- SILVER: typed, validated, history-aware.
--   * *_clean tables: casting + data-quality EXPECTATIONS
--   * equipment_history: AUTO CDC, SCD Type 2 (+ deletes)
--   * parts: AUTO CDC, SCD Type 1 (price updates overwrite)
--   * work_orders: 3 expectation actions (warn / drop / fail) + quarantine table + dedupe
-- =====================================================================

-- Pipeline parameters :catalog and :schema_prefix. Two workarounds, both found by testing:
--  * STREAM(...) accepts only an unqualified name, so streaming sources are read from the DEFAULT schema (USE SCHEMA below);
--  * AUTO CDC INTO cannot take IDENTIFIER(<concatenation>), so CDC targets are unqualified in the default schema.
-- Plain CREATE targets can be qualified with IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.name').
USE CATALOG IDENTIFIER(:catalog);
USE SCHEMA IDENTIFIER(:schema_prefix || 'bronze');   -- streaming sources are read by unqualified name from the default schema (bronze)

CREATE OR REFRESH STREAMING TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.vessels') (
  CONSTRAINT vessel_id_present EXPECT (vessel_id IS NOT NULL) ON VIOLATION DROP ROW
) COMMENT 'Typed vessel register'
AS SELECT vessel_id, vessel_name, region, vessel_type, TRY_CAST(in_service_year AS INT) AS in_service_year, operator_status
FROM STREAM(vessels);

CREATE OR REFRESH STREAMING TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.vendors') (
  CONSTRAINT vendor_id_present EXPECT (vendor_id IS NOT NULL) ON VIOLATION DROP ROW
) COMMENT 'Typed vendor master'
AS SELECT vendor_id, vendor_name, country, category, (approved = 'Y') AS approved_flag, TO_DATE(last_modified) AS last_modified
FROM STREAM(vendors);

CREATE OR REFRESH STREAMING TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.tasks') (
  CONSTRAINT task_id_present EXPECT (task_id IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT positive_interval EXPECT (interval_days > 0)
) COMMENT 'Typed maintenance task library'
AS SELECT task_id, equipment_class, task_name, TRY_CAST(interval_days AS INT) AS interval_days, discipline,
          TRY_CAST(est_hours AS DOUBLE) AS est_hours
FROM STREAM(tasks);

-- ---------- Equipment: clean -> SCD2 history -> current view ----------
CREATE OR REFRESH STREAMING TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_clean') (
  CONSTRAINT equipment_id_present EXPECT (equipment_id IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT valid_criticality    EXPECT (criticality IN ('A','B','C')),
  CONSTRAINT install_date_ok      EXPECT (install_date IS NOT NULL AND install_date <= current_date())
) COMMENT 'Typed equipment register rows from every weekly drop (input to the CDC flow)'
AS SELECT equipment_id, tag, description, equipment_class, vessel_id, system_code, system_name,
          NULLIF(parent_equipment_id, '') AS parent_equipment_id, vendor_id, model, criticality,
          TO_DATE(install_date) AS install_date, status,
          TRY_CAST(rated_value AS DOUBLE) AS rated_value, rated_unit,
          TO_DATE(last_modified) AS last_modified, is_deleted, _source_file, _ingested_at
FROM STREAM(equipment);

USE SCHEMA IDENTIFIER(:schema_prefix || 'silver');   -- AUTO CDC targets and their sources live in the default schema (silver)
CREATE OR REFRESH STREAMING TABLE equipment_history
  COMMENT 'Equipment register with full change history (SCD Type 2). __START_AT/__END_AT bound each version; deletes close the open version.';

CREATE FLOW equipment_cdc AS AUTO CDC INTO equipment_history
FROM STREAM(equipment_clean)
KEYS (equipment_id)
APPLY AS DELETE WHEN is_deleted = 'Y'
SEQUENCE BY last_modified
COLUMNS * EXCEPT (is_deleted, _source_file, _ingested_at)
STORED AS SCD TYPE 2;

CREATE OR REFRESH MATERIALIZED VIEW equipment_current
  COMMENT 'Latest version of every equipment item; is_decommissioned = register delete received'
AS SELECT * EXCEPT (rn, __START_AT, __END_AT),
          __START_AT AS version_valid_from,
          (__END_AT IS NOT NULL) AS is_decommissioned
FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY equipment_id ORDER BY __START_AT DESC) AS rn
      FROM equipment_history)
WHERE rn = 1;

-- ---------- Parts: SCD1 ----------
USE SCHEMA IDENTIFIER(:schema_prefix || 'bronze');   -- streaming sources are read by unqualified name from the default schema (bronze)
CREATE OR REFRESH STREAMING TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.parts_clean') (
  CONSTRAINT part_no_present EXPECT (part_no IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT cost_positive   EXPECT (unit_cost_usd > 0)
) COMMENT 'Typed spare-parts rows from every drop (input to the CDC flow)'
AS SELECT part_no, description, equipment_class, vendor_id,
          TRY_CAST(unit_cost_usd AS DECIMAL(12,2)) AS unit_cost_usd, TRY_CAST(lead_time_days AS INT) AS lead_time_days,
          TRY_CAST(stock_qty AS INT) AS stock_qty, TO_DATE(last_modified) AS last_modified
FROM STREAM(parts);

USE SCHEMA IDENTIFIER(:schema_prefix || 'silver');   -- AUTO CDC targets and their sources live in the default schema (silver)
CREATE OR REFRESH STREAMING TABLE parts
  COMMENT 'Spare-parts catalogue, current state (SCD Type 1: later price updates overwrite)';

CREATE FLOW parts_cdc AS AUTO CDC INTO parts
FROM STREAM(parts_clean)
KEYS (part_no)
SEQUENCE BY last_modified
COLUMNS * EXCEPT (last_modified)
STORED AS SCD TYPE 1;

-- ---------- Work orders: expectations demo ----------
-- Three actions on purpose:
--   warn  : EXPECT (no ON VIOLATION)   -> row kept, metric recorded
--   drop  : ON VIOLATION DROP ROW      -> row removed, metric recorded (and captured in quarantine below)
--   fail  : ON VIOLATION FAIL UPDATE   -> pipeline update stops
USE SCHEMA IDENTIFIER(:schema_prefix || 'bronze');   -- streaming sources are read by unqualified name from the default schema (bronze)
CREATE OR REFRESH STREAMING TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders_validated') (
  CONSTRAINT wo_id_present      EXPECT (wo_id IS NOT NULL) ON VIOLATION FAIL UPDATE,
  CONSTRAINT equipment_present  EXPECT (equipment_id IS NOT NULL) ON VIOLATION DROP ROW,
  CONSTRAINT labour_non_negative EXPECT (labour_hours >= 0) ON VIOLATION DROP ROW,
  CONSTRAINT closed_after_opened EXPECT (closed_date IS NULL OR closed_date >= opened_date)
) COMMENT 'Typed work orders after validation (may still contain duplicates; de-duplicated in silver.work_orders)'
AS SELECT wo_id, NULLIF(equipment_id, '') AS equipment_id, wo_type, priority,
          TO_DATE(opened_date) AS opened_date, TO_DATE(NULLIF(closed_date, '')) AS closed_date,
          TRY_CAST(labour_hours AS DOUBLE) AS labour_hours, TRY_CAST(parts_cost_usd AS DECIMAL(12,2)) AS parts_cost_usd,
          TRY_CAST(downtime_hours AS DOUBLE) AS downtime_hours, NULLIF(failure_mode, '') AS failure_mode, status,
          _source_file, _ingested_at
FROM STREAM(work_orders);

CREATE OR REFRESH STREAMING TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders_quarantine')
  COMMENT 'Bronze work-order rows that fail a hard rule, with the reason, for data-steward review'
AS SELECT *,
     CASE WHEN equipment_id IS NULL OR equipment_id = '' THEN 'missing equipment_id'
          WHEN TRY_CAST(labour_hours AS DOUBLE) < 0 THEN 'negative labour_hours' END AS quarantine_reason
FROM STREAM(work_orders)
WHERE equipment_id IS NULL OR equipment_id = '' OR TRY_CAST(labour_hours AS DOUBLE) < 0;

USE SCHEMA IDENTIFIER(:schema_prefix || 'silver');   -- AUTO CDC targets and their sources live in the default schema (silver)
CREATE OR REFRESH STREAMING TABLE work_orders
  COMMENT 'De-duplicated, validated work orders (one row per wo_id)';

CREATE FLOW work_orders_dedupe AS AUTO CDC INTO work_orders
FROM STREAM(work_orders_validated)
KEYS (wo_id)
SEQUENCE BY _ingested_at
COLUMNS * EXCEPT (_source_file, _ingested_at)
STORED AS SCD TYPE 1;
