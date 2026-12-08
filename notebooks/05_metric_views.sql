-- Databricks notebook source
-- MAGIC %md
-- MAGIC # Lab 5: Data modelling and Metric Views (SQL only)
-- MAGIC **Time:** ~55 min (CORE ~40, STRETCH ~15)  |  **Prereq:** Lab 2 complete (gold star schema exists) or run the Lab 2 checkpoint.
-- MAGIC
-- MAGIC You will define business metrics **once** in a Unity Catalog *metric view*, then query them at any grain with `MEASURE()`.
-- MAGIC
-- MAGIC > **Names:** metric-view YAML needs literal three-level names, so the CREATE cells are wrapped in `EXECUTE IMMEDIATE` and `__CAT__.__P__` is replaced by your `catalog` and `schema_prefix` widgets (the wrapper only injects your names; the YAML is the lesson). Table names written `gold.x` in the text mean `<catalog>.<schema_prefix>gold.x`.
-- MAGIC > **Beta/experimental:** window measures (STRETCH) use `version: 0.1` and are experimental.

-- COMMAND ----------

CREATE WIDGET TEXT catalog DEFAULT 'fleet_workshop';
CREATE WIDGET TEXT schema_prefix DEFAULT '';
CREATE WIDGET TEXT schema_prefix DEFAULT '';

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 1. Look at the star schema (5 min)
-- MAGIC `fact_work_order` (grain = one work order) joins to `dim_equipment`, `dim_vessel`, `dim_vendor`, `dim_date`. The PK/FK constraints are informational; they document the model and help tools such as Genie.
-- MAGIC Check the constraints and column comments the pipeline created.

-- COMMAND ----------

SELECT table_name, constraint_type, constraint_name
FROM IDENTIFIER(:catalog || '.information_schema.table_constraints')
WHERE table_schema = 'gold' ORDER BY table_name, constraint_type;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 2. The problem: the same metric, three answers (5 min)
-- MAGIC Two analysts compute "corrective share" by vessel. One averages the vessel ratios, one uses the raw counts. They disagree as soon as groups differ in size. Metric views fix that by storing the *numerator and denominator logic*, not a pre-computed number.
-- MAGIC
-- MAGIC Run the raw SQL first (this is what every dashboard would otherwise re-implement).

-- COMMAND ----------

SELECT v.vessel_name, COUNT(*) AS work_orders, ROUND(SUM(CASE WHEN f.is_corrective THEN 1 ELSE 0 END) / COUNT(*), 4) AS corrective_share
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order') f
JOIN IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.dim_vessel') v USING (vessel_id)
GROUP BY v.vessel_name ORDER BY v.vessel_name;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 3. Create the maintenance metric view (10 min)
-- MAGIC Read the YAML before running: `source`, `joins` (many-to-one, left outer), `dimensions` (how you slice), `measures` (aggregations evaluated at query time), plus `comment`, `display_name` and `synonyms` that Genie uses later.
-- MAGIC
-- MAGIC > Gotcha we hit while building this: a join alias must not equal a dimension name (names are case-insensitive), so joins are `de`, `dv`, `dvd`, `dc` while dimensions are `Vessel`, `System`, ... Nested joins are referenced by chaining: `de.dvd.vendor_name`.

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('CREATE OR REPLACE VIEW __CAT__.__P__gold.mv_maintenance
WITH METRICS
LANGUAGE YAML
COMMENT \'Fleet maintenance KPIs: one governed definition of work orders, downtime and cost\'
AS $$
  version: 1.1
  comment: "Maintenance work-order metrics for the FPSO fleet (fictional workshop data). Grain: one work order."
  source: __CAT__.__P__gold.fact_work_order

  joins:
    - name: de
      source: __CAT__.__P__gold.dim_equipment
      on: source.equipment_id = de.equipment_id
      joins:
        - name: dvd
          source: __CAT__.__P__gold.dim_vendor
          on: de.vendor_id = dvd.vendor_id
    - name: dv
      source: __CAT__.__P__gold.dim_vessel
      on: source.vessel_id = dv.vessel_id
    - name: dc
      source: __CAT__.__P__gold.dim_date
      on: source.opened_date = dc.date_key

  dimensions:
    - name: Vessel
      expr: dv.vessel_name
      comment: "Vessel name (fictional)"
      display_name: "Vessel"
      synonyms: ["ship", "FPSO", "unit"]
    - name: Region
      expr: dv.region
      comment: "Operating region of the vessel"
      display_name: "Region"
      synonyms: ["basin", "area"]
    - name: System
      expr: de.system_name
      comment: "Process system the equipment belongs to, e.g. Gas Compression"
      display_name: "System"
      synonyms: ["process system", "plant area"]
    - name: Equipment Class
      expr: de.equipment_class
      comment: "Equipment class, e.g. Gas Compressor"
      display_name: "Equipment Class"
      synonyms: ["equipment type", "asset class"]
    - name: Criticality
      expr: de.criticality
      comment: "A = most critical (safety/production), C = least critical"
      display_name: "Criticality"
      synonyms: ["criticality rating", "priority class"]
    - name: Equipment Tag
      expr: de.tag
      comment: "Functional location tag, e.g. 01-GC-K-1101"
      display_name: "Equipment Tag"
      synonyms: ["tag", "functional location"]
    - name: Manufacturer
      expr: de.dvd.vendor_name
      comment: "Equipment manufacturer"
      display_name: "Manufacturer"
      synonyms: ["vendor", "OEM", "supplier"]
    - name: Work Order Type
      expr: CASE wo_type WHEN \'PM\' THEN \'Planned (PM)\' WHEN \'CM\' THEN \'Corrective (CM)\' ELSE wo_type END
      comment: "Planned maintenance, corrective maintenance or inspection"
      display_name: "Work Order Type"
      synonyms: ["WO type", "maintenance type"]
    - name: Priority
      expr: priority
      comment: "P1 = highest"
      display_name: "Priority"
    - name: Failure Mode
      expr: COALESCE(failure_mode, \'None recorded\')
      comment: "Failure mode recorded on corrective work"
      display_name: "Failure Mode"
      synonyms: ["failure type", "fault", "root cause"]
    - name: Opened Month
      expr: DATE_TRUNC(\'MONTH\', opened_date)
      comment: "Month the work order was opened"
      display_name: "Opened Month"
      synonyms: ["month"]
    - name: Opened Year
      expr: dc.year
      comment: "Calendar year the work order was opened"
      display_name: "Opened Year"
      synonyms: ["year"]
    - name: Opened Quarter
      expr: CONCAT(dc.year, \'-Q\', dc.quarter)
      comment: "Calendar quarter the work order was opened, e.g. 2026-Q3"
      display_name: "Opened Quarter"
      synonyms: ["quarter"]

  measures:
    - name: Work Orders
      expr: COUNT(1)
      comment: "Number of work orders (all types)"
      display_name: "Work Orders"
      synonyms: ["WOs", "number of work orders", "jobs"]
    - name: Corrective Work Orders
      expr: COUNT(1) FILTER (WHERE is_corrective)
      comment: "Corrective (CM) work orders: unplanned repairs"
      display_name: "Corrective Work Orders"
      synonyms: ["CM work orders", "breakdowns", "repairs"]
    - name: Corrective Share
      expr: COUNT(1) FILTER (WHERE is_corrective) / COUNT(1)
      comment: "Corrective work orders divided by all work orders. Re-aggregates correctly at any grouping."
      display_name: "Corrective Share"
      synonyms: ["corrective ratio", "reactive work share"]
      format:
        type: percentage
    - name: Planned Work Share
      expr: COUNT(1) FILTER (WHERE wo_type = \'PM\') / COUNT(1)
      comment: "Planned maintenance (PM) work orders divided by all work orders"
      display_name: "Planned Work Share"
      synonyms: ["PM share", "planned work ratio"]
      format:
        type: percentage
    - name: Open Work Orders
      expr: COUNT(1) FILTER (WHERE closed_date IS NULL)
      comment: "Work orders with no closed date"
      display_name: "Open Work Orders"
      synonyms: ["backlog", "open WOs"]
    - name: Downtime Hours
      expr: SUM(downtime_hours)
      comment: "Equipment downtime caused by work orders (hours)"
      display_name: "Downtime Hours"
      synonyms: ["downtime", "hours down", "outage hours"]
    - name: Avg Downtime per Corrective WO
      expr: SUM(downtime_hours) FILTER (WHERE is_corrective) / COUNT(1) FILTER (WHERE is_corrective)
      comment: "Average downtime hours per corrective work order (a ratio of sums, not an average of averages)"
      display_name: "Avg Downtime per Corrective WO"
      synonyms: ["mean downtime", "average downtime"]
    - name: Labour Hours
      expr: SUM(labour_hours)
      comment: "Labour hours booked"
      display_name: "Labour Hours"
      synonyms: ["man hours", "manhours"]
    - name: Maintenance Cost USD
      expr: SUM(total_cost_usd)
      comment: "Labour (hours x assumed blended rate) plus spare parts cost, USD"
      display_name: "Maintenance Cost (USD)"
      synonyms: ["total cost", "maintenance spend", "cost"]
      format:
        type: currency
        currency_code: USD
    - name: Parts Cost USD
      expr: SUM(parts_cost_usd)
      comment: "Spare parts cost, USD"
      display_name: "Parts Cost (USD)"
      synonyms: ["spares cost", "materials cost"]
      format:
        type: currency
        currency_code: USD
    - name: Cost per Work Order USD
      expr: SUM(total_cost_usd) / COUNT(1)
      comment: "Average maintenance cost per work order, USD"
      display_name: "Cost per Work Order (USD)"
      synonyms: ["average cost per WO"]
      format:
        type: currency
        currency_code: USD
    - name: Critical Equipment Work Orders
      expr: COUNT(1) FILTER (WHERE de.criticality = \'A\')
      comment: "Work orders on criticality A equipment"
      display_name: "Critical Equipment Work Orders"
      synonyms: ["criticality A work orders", "SECE work orders"]
    - name: Equipment with Corrective Work
      expr: COUNT(DISTINCT equipment_id) FILTER (WHERE is_corrective)
      comment: "Distinct equipment items that had at least one corrective work order"
      display_name: "Equipment with Corrective Work"
      synonyms: ["bad actors", "failed equipment count"]
$$', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 4. Query it with MEASURE() (10 min)
-- MAGIC Rules: list dimensions explicitly (no `SELECT *`), wrap every measure in `MEASURE()`, and use `GROUP BY ALL`. Note that you never write a join: it lives in the YAML.

-- COMMAND ----------

SELECT MEASURE(`Work Orders`) AS work_orders, ROUND(MEASURE(`Corrective Share`), 4) AS corrective_share,
       ROUND(MEASURE(`Downtime Hours`)) AS downtime_hours, ROUND(MEASURE(`Maintenance Cost USD`)) AS cost_usd
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance');

-- COMMAND ----------

-- Same measures, different grain: no new view, no new SQL logic
SELECT Region, Vessel, MEASURE(`Work Orders`) AS work_orders, ROUND(MEASURE(`Corrective Share`), 4) AS corrective_share,
       ROUND(MEASURE(`Avg Downtime per Corrective WO`), 1) AS avg_downtime_h
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance')
GROUP BY ALL ORDER BY ALL;

-- COMMAND ----------

-- Slice by system and criticality; filter with WHERE on dimensions
SELECT System, Criticality, MEASURE(`Critical Equipment Work Orders`) AS crit_wos, MEASURE(`Equipment with Corrective Work`) AS equipment_with_cm
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance')
WHERE `Opened Year` = 2026
GROUP BY ALL ORDER BY crit_wos DESC LIMIT 5;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 5. Why ratios re-aggregate correctly (5 min)
-- MAGIC Compare three ways to get the fleet-wide *cost per work order*: (a) the metric view, (b) raw SQL, (c) averaging per-equipment ratios (wrong).
-- MAGIC Expected from the reference build: (a) = (b) = 1,524.85 and (c) = 1,522.33. **The gap is small only because the synthetic data is uniform**; with real, unevenly sized groups it grows. The point: (a) is correct at every grain by construction, and (c) is not.

-- COMMAND ----------

WITH per_tag AS (SELECT `Equipment Tag` AS tag, MEASURE(`Cost per Work Order USD`) AS cost_per_wo FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance') GROUP BY ALL)
SELECT 'a) metric view overall' AS method, ROUND(MEASURE(`Cost per Work Order USD`), 2) AS value FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance')
UNION ALL SELECT 'b) raw SQL', ROUND(SUM(total_cost_usd) / COUNT(*), 2) FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.fact_work_order')
UNION ALL SELECT 'c) AVG of per-equipment ratios (wrong)', ROUND(AVG(cost_per_wo), 2) FROM per_tag;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## CORE 6. Asset metric view, governance and discovery (5 min)
-- MAGIC A second metric view over the equipment register. Then tag and **certify** the maintenance view (certification feeds Genie and Genie Ontology) and grant access like any other object.

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('CREATE OR REPLACE VIEW __CAT__.__P__gold.mv_assets
WITH METRICS
LANGUAGE YAML
COMMENT \'Asset register KPIs: counts, criticality mix and age\'
AS $$
  version: 1.1
  comment: "Equipment register metrics (latest register version per item). Grain: one equipment item."
  source: __CAT__.__P__gold.dim_equipment

  joins:
    - name: dv
      source: __CAT__.__P__gold.dim_vessel
      on: source.vessel_id = dv.vessel_id
    - name: dvd
      source: __CAT__.__P__gold.dim_vendor
      on: source.vendor_id = dvd.vendor_id

  dimensions:
    - name: Vessel
      expr: dv.vessel_name
      display_name: "Vessel"
      synonyms: ["ship", "FPSO", "unit"]
    - name: Region
      expr: dv.region
      display_name: "Region"
      synonyms: ["basin", "area"]
    - name: System
      expr: system_name
      comment: "Process system, e.g. Gas Compression"
      display_name: "System"
      synonyms: ["process system", "plant area"]
    - name: Equipment Class
      expr: equipment_class
      display_name: "Equipment Class"
      synonyms: ["equipment type", "asset class"]
    - name: Criticality
      expr: criticality
      comment: "A = most critical, C = least"
      display_name: "Criticality"
      synonyms: ["criticality rating"]
    - name: Status
      expr: status
      comment: "In Service, Standby, Out of Service, Under Maintenance, Decommissioned"
      display_name: "Status"
      synonyms: ["operating status"]
    - name: Manufacturer
      expr: dvd.vendor_name
      display_name: "Manufacturer"
      synonyms: ["vendor", "OEM", "supplier"]
    - name: Install Year
      expr: YEAR(install_date)
      display_name: "Install Year"
      synonyms: ["year installed", "commissioning year"]

  measures:
    - name: Assets
      expr: COUNT(1)
      comment: "Equipment items in the register (including decommissioned)"
      display_name: "Assets"
      synonyms: ["equipment count", "number of assets"]
    - name: Active Assets
      expr: COUNT(1) FILTER (WHERE NOT is_decommissioned)
      comment: "Equipment items not decommissioned"
      display_name: "Active Assets"
      synonyms: ["live assets", "installed equipment"]
    - name: Critical Assets
      expr: COUNT(1) FILTER (WHERE criticality = \'A\' AND NOT is_decommissioned)
      comment: "Active criticality A equipment"
      display_name: "Critical Assets"
      synonyms: ["criticality A assets"]
    - name: Critical Share
      expr: COUNT(1) FILTER (WHERE criticality = \'A\' AND NOT is_decommissioned) / COUNT(1) FILTER (WHERE NOT is_decommissioned)
      comment: "Share of active assets that are criticality A"
      display_name: "Critical Share"
      synonyms: ["share of critical equipment"]
      format:
        type: percentage
    - name: Avg Age Years
      expr: AVG(age_years) FILTER (WHERE NOT is_decommissioned)
      comment: "Average age in years of active equipment"
      display_name: "Average Age (years)"
      synonyms: ["mean age", "fleet age"]
    - name: Out of Service Assets
      expr: COUNT(1) FILTER (WHERE status = \'Out of Service\' AND NOT is_decommissioned)
      comment: "Active equipment currently out of service"
      display_name: "Out of Service Assets"
      synonyms: ["unavailable equipment"]
$$', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

SELECT Vessel, MEASURE(`Assets`) AS assets, MEASURE(`Active Assets`) AS active, ROUND(MEASURE(`Critical Share`), 3) AS critical_share, ROUND(MEASURE(`Avg Age Years`), 1) AS avg_age_years
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_assets') GROUP BY ALL ORDER BY ALL;

-- COMMAND ----------

ALTER VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance') SET TAGS ('system.certification_status' = 'certified', 'workshop_content' = 'metric_view');
ALTER VIEW IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_assets') SET TAGS ('system.certification_status' = 'certified', 'workshop_content' = 'metric_view');

-- COMMAND ----------

SELECT table_name, tag_name, tag_value FROM IDENTIFIER(:catalog || '.information_schema.table_tags') WHERE table_name LIKE 'mv_%' ORDER BY 1, 2;

-- COMMAND ----------

-- Inspect the stored definition (also how you export a metric view)
SHOW CREATE TABLE IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_assets');

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH A. Window measures: running total and previous month (10 min, experimental)
-- MAGIC Window measures use `version: 0.1` and may change. The reference build verified: cumulative cost for 2024-01 and 2024-02 is 1,104,622 and 2,349,395, and previous-month cost shifts correctly.

-- COMMAND ----------
EXECUTE IMMEDIATE replace(replace('CREATE OR REPLACE VIEW __CAT__.__P__gold.mv_maintenance_window
WITH METRICS LANGUAGE YAML
AS $$
  version: 0.1
  source: __CAT__.__P__gold.fact_work_order
  dimensions:
    - name: opened_month
      expr: DATE_TRUNC(\'MONTH\', opened_date)
  measures:
    - name: monthly_cost
      expr: SUM(total_cost_usd)
    - name: cumulative_cost
      expr: SUM(total_cost_usd)
      window:
        - order: opened_month
          range: cumulative
          semiadditive: last
    - name: prev_month_cost
      expr: SUM(total_cost_usd)
      window:
        - order: opened_month
          range: trailing 1 month
          semiadditive: last
$$', '__CAT__', :catalog), '__P__', :schema_prefix);
-- COMMAND ----------

SELECT opened_month, ROUND(MEASURE(monthly_cost)) AS monthly, ROUND(MEASURE(cumulative_cost)) AS cumulative, ROUND(MEASURE(prev_month_cost)) AS previous_month
FROM IDENTIFIER(:catalog || '.' || :schema_prefix || 'gold.mv_maintenance_window') GROUP BY ALL ORDER BY 1 LIMIT 6;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ## STRETCH B. Your own metric (5 min)
-- MAGIC Add a measure to `mv_maintenance` (for example *Parts Share of Cost*: `SUM(parts_cost_usd) / SUM(total_cost_usd)`), re-run CORE 3 with it included, and query it by `Failure Mode`.
-- MAGIC
-- MAGIC ### Not defined on purpose: PM compliance
-- MAGIC A true PM-compliance rate needs a *due date* per planned task. This dataset has no due dates, so we do not invent one. Show *Planned Work Share* instead and discuss what data you would need.
-- MAGIC
-- MAGIC ## Reset
-- MAGIC `DROP VIEW IF EXISTS <catalog>.<prefix>gold.mv_maintenance_window;` and re-run CORE 3 and 6 to restore the views.
