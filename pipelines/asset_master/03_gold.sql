-- =====================================================================
-- GOLD: star schema for reporting, Genie and metric views.
-- Facts/dimensions read SILVER (never other gold objects with row filters/masks),
-- so security policies added later on gold do not break refreshes.
-- PK/FK constraints are INFORMATIONAL (not enforced) but feed lineage, ER diagrams and Genie joins.
-- 85 = assumed blended labour rate in USD per hour (edit the literal 85 below to change it)
-- =====================================================================

-- Default catalog and schema for every object in this file (pipeline parameters :catalog and :schema_prefix).
-- AUTO CDC targets and FOREIGN KEY references cannot take IDENTIFIER(<concatenation>), so they use the default schema set here.
USE CATALOG IDENTIFIER(:catalog);
USE SCHEMA IDENTIFIER(:schema_prefix || 'gold');

CREATE OR REFRESH MATERIALIZED VIEW dim_vessel (
  vessel_id STRING NOT NULL COMMENT 'Vessel key', vessel_name STRING COMMENT 'Vessel name (fictional)', region STRING COMMENT 'Operating region',
  vessel_type STRING COMMENT 'FPSO or FSO', in_service_year INT COMMENT 'Year the vessel entered service', operator_status STRING COMMENT 'Operating status',
  CONSTRAINT pk_dim_vessel PRIMARY KEY (vessel_id)
) COMMENT 'Vessel dimension (one row per vessel)'
AS SELECT vessel_id, vessel_name, region, vessel_type, in_service_year, operator_status FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.vessels');

CREATE OR REFRESH MATERIALIZED VIEW dim_vendor (
  vendor_id STRING NOT NULL COMMENT 'Vendor key', vendor_name STRING COMMENT 'Vendor name (fictional)', country STRING COMMENT 'Vendor country',
  category STRING COMMENT 'OEM, Distributor or Service', approved_flag BOOLEAN COMMENT 'True if on the approved vendor list',
  CONSTRAINT pk_dim_vendor PRIMARY KEY (vendor_id)
) COMMENT 'Vendor dimension'
AS SELECT vendor_id, vendor_name, country, category, approved_flag FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.vendors');

CREATE OR REFRESH MATERIALIZED VIEW dim_equipment (
  equipment_id STRING NOT NULL COMMENT 'Equipment key', tag STRING COMMENT 'Functional location tag, e.g. 01-GC-K-1101',
  description STRING COMMENT 'Equipment description', equipment_class STRING COMMENT 'Equipment class, e.g. Gas Compressor',
  vessel_id STRING COMMENT 'Vessel where installed', system_code STRING COMMENT 'Process system code', system_name STRING COMMENT 'Process system, e.g. Gas Compression',
  parent_equipment_id STRING COMMENT 'Parent package/skid, if any', vendor_id STRING COMMENT 'Manufacturer', model STRING COMMENT 'Manufacturer model',
  criticality STRING COMMENT 'A = most critical (safety/production), C = least', install_date DATE COMMENT 'Installation date',
  age_years DOUBLE COMMENT 'Years since installation (as of refresh)', status STRING COMMENT 'In Service, Standby, Out of Service, Under Maintenance',
  rated_value DOUBLE COMMENT 'Rated capacity (see rated_unit)', rated_unit STRING COMMENT 'Unit of rated_value',
  is_decommissioned BOOLEAN COMMENT 'True once a delete for the item was received in the register feed', register_version_from DATE COMMENT 'Date the current register version became valid',
  CONSTRAINT pk_dim_equipment PRIMARY KEY (equipment_id),
  CONSTRAINT fk_equipment_vessel FOREIGN KEY (vessel_id) REFERENCES dim_vessel(vessel_id),
  CONSTRAINT fk_equipment_vendor FOREIGN KEY (vendor_id) REFERENCES dim_vendor(vendor_id)
) COMMENT 'Equipment dimension: latest register version per item (history is in silver.equipment_history)'
AS SELECT equipment_id, tag, description, equipment_class, vessel_id, system_code, system_name, parent_equipment_id, vendor_id, model, criticality,
          install_date, CAST(ROUND(DATEDIFF(current_date(), install_date) / 365.25, 1) AS DOUBLE) AS age_years, status, rated_value, rated_unit,
          is_decommissioned, CAST(version_valid_from AS DATE) AS register_version_from
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_current');

CREATE OR REFRESH MATERIALIZED VIEW dim_part (
  part_no STRING NOT NULL COMMENT 'Part number', description STRING COMMENT 'Part description', equipment_class STRING COMMENT 'Equipment class it fits',
  vendor_id STRING COMMENT 'Supplier', unit_cost_usd DECIMAL(12,2) COMMENT 'Unit cost in USD', lead_time_days INT COMMENT 'Supplier lead time (days)', stock_qty INT COMMENT 'Quantity in stock',
  CONSTRAINT pk_dim_part PRIMARY KEY (part_no),
  CONSTRAINT fk_part_vendor FOREIGN KEY (vendor_id) REFERENCES dim_vendor(vendor_id)
) COMMENT 'Spare-parts dimension (current prices)'
AS SELECT part_no, description, equipment_class, vendor_id, unit_cost_usd, lead_time_days, stock_qty FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.parts');

CREATE OR REFRESH MATERIALIZED VIEW dim_task (
  task_id STRING NOT NULL COMMENT 'Task key', equipment_class STRING COMMENT 'Equipment class the task applies to', task_name STRING COMMENT 'Task name',
  interval_days INT COMMENT 'Planned interval in days', discipline STRING COMMENT 'Mechanical, Electrical, Instrumentation, Inspection, Operations', est_hours DOUBLE COMMENT 'Estimated hours per execution',
  CONSTRAINT pk_dim_task PRIMARY KEY (task_id)
) COMMENT 'Maintenance task library (PM strategy templates)'
AS SELECT task_id, equipment_class, task_name, interval_days, discipline, est_hours FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.tasks');

CREATE OR REFRESH MATERIALIZED VIEW dim_date (
  date_key DATE NOT NULL COMMENT 'Calendar date', year INT COMMENT 'Calendar year', quarter INT COMMENT 'Quarter 1-4', month INT COMMENT 'Month 1-12',
  month_name STRING COMMENT 'Month name', year_month STRING COMMENT 'yyyy-MM', week_of_year INT COMMENT 'ISO-like week number', day_of_week STRING COMMENT 'Day name', is_weekend BOOLEAN COMMENT 'Saturday/Sunday',
  CONSTRAINT pk_dim_date PRIMARY KEY (date_key)
) COMMENT 'Calendar dimension 2024-2027'
AS SELECT d AS date_key, year(d) AS year, quarter(d) AS quarter, month(d) AS month, date_format(d, 'MMMM') AS month_name,
          date_format(d, 'yyyy-MM') AS year_month, weekofyear(d) AS week_of_year, date_format(d, 'EEEE') AS day_of_week,
          dayofweek(d) IN (1, 7) AS is_weekend
FROM (SELECT explode(sequence(DATE'2024-01-01', DATE'2027-12-31', INTERVAL 1 DAY)) AS d);

CREATE OR REFRESH MATERIALIZED VIEW fact_work_order (
  wo_id STRING NOT NULL COMMENT 'Work order number', equipment_id STRING COMMENT 'Equipment worked on', vessel_id STRING COMMENT 'Vessel (denormalised for filtering)',
  opened_date DATE COMMENT 'Date opened', closed_date DATE COMMENT 'Date closed (null if open)', wo_type STRING COMMENT 'PM = planned, CM = corrective, Inspection',
  priority STRING COMMENT 'P1 highest', labour_hours DOUBLE COMMENT 'Labour hours booked', parts_cost_usd DECIMAL(12,2) COMMENT 'Spare parts cost USD',
  labour_cost_usd DOUBLE COMMENT 'labour_hours x assumed blended rate', total_cost_usd DOUBLE COMMENT 'labour_cost_usd + parts_cost_usd',
  downtime_hours DOUBLE COMMENT 'Equipment downtime caused (hours)', failure_mode STRING COMMENT 'Failure mode for corrective work', status STRING COMMENT 'Closed/Open',
  is_corrective BOOLEAN COMMENT 'True for CM work orders', days_to_close INT COMMENT 'closed_date - opened_date', date_anomaly BOOLEAN COMMENT 'True if closed before opened (data-quality flag)',
  CONSTRAINT pk_fact_work_order PRIMARY KEY (wo_id),
  CONSTRAINT fk_wo_equipment FOREIGN KEY (equipment_id) REFERENCES dim_equipment(equipment_id),
  CONSTRAINT fk_wo_vessel FOREIGN KEY (vessel_id) REFERENCES dim_vessel(vessel_id),
  CONSTRAINT fk_wo_date FOREIGN KEY (opened_date) REFERENCES dim_date(date_key)
) COMMENT 'Work-order fact (one row per work order); grain = wo_id'
AS SELECT w.wo_id, w.equipment_id, e.vessel_id, w.opened_date, w.closed_date, w.wo_type, w.priority, w.labour_hours, w.parts_cost_usd,
          w.labour_hours * 85 AS labour_cost_usd,
          w.labour_hours * 85 + COALESCE(CAST(w.parts_cost_usd AS DOUBLE), 0) AS total_cost_usd,
          w.downtime_hours, w.failure_mode, w.status, (w.wo_type = 'CM') AS is_corrective,
          DATEDIFF(w.closed_date, w.opened_date) AS days_to_close, (w.closed_date < w.opened_date) AS date_anomaly
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.work_orders') w
LEFT JOIN IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.equipment_current') e ON w.equipment_id = e.equipment_id;
