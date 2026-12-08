# Lab 5: Data modelling and Metric Views (Day 2, 55 min)

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Notebook:** `notebooks/05_metric_views.sql` (SQL only) | **Prereq:** Lab 2 pipeline has run (gold star schema exists), or run `notebooks/02_checkpoint.sql`.
**Time plan:** CORE 40 min (steps 1-6), STRETCH 15 min (A window measures, B your own metric).

## Objective
Define business metrics **once** in Unity Catalog and query them at any grain with `MEASURE()`. Understand why a metric view is not just a view: measures are re-evaluated at the grain you group by, so ratios stay correct.

## Before you start
- Warehouse: serverless SQL warehouse (the notebook can also run on serverless compute). Metric views with `synonyms`, `display_name` and `format` need DBR 17.3+.
- Catalog: the YAML needs literal three-level names. If your catalog is not `fleet_workshop`, use Find and Replace in the notebook before running the CREATE cells.
- Privileges: `SELECT` on the gold tables, `CREATE TABLE` + `USE SCHEMA` on `gold`.

## Core steps
| # | Step | Time | What you should see |
|---|---|---|---|
| 1 | Review the star schema constraints (`information_schema.table_constraints`) | 5 | 10 PK/FK constraints on gold (informational) |
| 2 | Compute corrective share by vessel with raw SQL | 5 | 6 vessels, each ~0.288-0.292 |
| 3 | Create `gold.mv_maintenance` (YAML below) | 10 | `CREATE VIEW` succeeds |
| 4 | Query with `MEASURE()` at three grains (fleet, vessel, system x criticality) | 10 | Fleet: 33,246 WOs, corrective share 0.289, downtime 229,607 h, cost ~50.70M USD |
| 5 | Ratio correctness: metric view vs raw SQL vs average of per-equipment ratios | 5 | (a) 1,524.85 = (b) 1,524.85; (c) 1,522.33 |
| 6 | Create `gold.mv_assets`, certify and tag both views, inspect with `SHOW CREATE TABLE` | 5 | Both views tagged `system.certification_status = certified` |

Reference numbers by vessel (step 4): FPSO Meridian 5,845 WOs; Harbour Star 6,536; Cendana 5,599; Taman Laut 5,398; Selatan 4,847; Orchid 5,021. By year, cost USD: 2024 15.23M; 2025 17.96M; 2026 (to Nov) 17.51M.

> **Be honest about the data:** it is synthetic and uniform, so every vessel shows ~29% corrective share and ~18 h average downtime. The mechanics are real; the "insights" are not. Step 5's gap between (a) and (c) is small for the same reason.

## Final metric view YAML: `gold.mv_maintenance`
```sql
CREATE OR REPLACE VIEW fleet_workshop.gold.mv_maintenance
WITH METRICS
LANGUAGE YAML
COMMENT 'Fleet maintenance KPIs: one governed definition of work orders, downtime and cost'
AS $$
  version: 1.1
  comment: "Maintenance work-order metrics for the FPSO fleet (fictional workshop data). Grain: one work order."
  source: fleet_workshop.gold.fact_work_order

  joins:
    - name: de
      source: fleet_workshop.gold.dim_equipment
      on: source.equipment_id = de.equipment_id
      joins:
        - name: dvd
          source: fleet_workshop.gold.dim_vendor
          on: de.vendor_id = dvd.vendor_id
    - name: dv
      source: fleet_workshop.gold.dim_vessel
      on: source.vessel_id = dv.vessel_id
    - name: dc
      source: fleet_workshop.gold.dim_date
      on: source.opened_date = dc.date_key

  dimensions:
    - name: Vessel
      expr: dv.vessel_name
      comment: "Vessel name (fictional)"
      display_name: "Vessel"
      synonyms: ['ship', 'FPSO', 'unit']
    - name: Region
      expr: dv.region
      comment: "Operating region of the vessel"
      display_name: "Region"
      synonyms: ['basin', 'area']
    - name: System
      expr: de.system_name
      comment: "Process system the equipment belongs to, e.g. Gas Compression"
      display_name: "System"
      synonyms: ['process system', 'plant area']
    - name: Equipment Class
      expr: de.equipment_class
      comment: "Equipment class, e.g. Gas Compressor"
      display_name: "Equipment Class"
      synonyms: ['equipment type', 'asset class']
    - name: Criticality
      expr: de.criticality
      comment: "A = most critical (safety/production), C = least critical"
      display_name: "Criticality"
      synonyms: ['criticality rating', 'priority class']
    - name: Equipment Tag
      expr: de.tag
      comment: "Functional location tag, e.g. 01-GC-K-1101"
      display_name: "Equipment Tag"
      synonyms: ['tag', 'functional location']
    - name: Manufacturer
      expr: de.dvd.vendor_name
      comment: "Equipment manufacturer"
      display_name: "Manufacturer"
      synonyms: ['vendor', 'OEM', 'supplier']
    - name: Work Order Type
      expr: CASE wo_type WHEN 'PM' THEN 'Planned (PM)' WHEN 'CM' THEN 'Corrective (CM)' ELSE wo_type END
      comment: "Planned maintenance, corrective maintenance or inspection"
      display_name: "Work Order Type"
      synonyms: ['WO type', 'maintenance type']
    - name: Priority
      expr: priority
      comment: "P1 = highest"
      display_name: "Priority"
    - name: Failure Mode
      expr: COALESCE(failure_mode, 'None recorded')
      comment: "Failure mode recorded on corrective work"
      display_name: "Failure Mode"
      synonyms: ['failure type', 'fault', 'root cause']
    - name: Opened Month
      expr: DATE_TRUNC('MONTH', opened_date)
      comment: "Month the work order was opened"
      display_name: "Opened Month"
      synonyms: ['month']
    - name: Opened Year
      expr: dc.year
      comment: "Calendar year the work order was opened"
      display_name: "Opened Year"
      synonyms: ['year']
    - name: Opened Quarter
      expr: CONCAT(dc.year, '-Q', dc.quarter)
      comment: "Calendar quarter the work order was opened, e.g. 2026-Q3"
      display_name: "Opened Quarter"
      synonyms: ['quarter']

  measures:
    - name: Work Orders
      expr: COUNT(1)
      comment: "Number of work orders (all types)"
      display_name: "Work Orders"
      synonyms: ['WOs', 'number of work orders', 'jobs']
    - name: Corrective Work Orders
      expr: COUNT(1) FILTER (WHERE is_corrective)
      comment: "Corrective (CM) work orders: unplanned repairs"
      display_name: "Corrective Work Orders"
      synonyms: ['CM work orders', 'breakdowns', 'repairs']
    - name: Corrective Share
      expr: COUNT(1) FILTER (WHERE is_corrective) / COUNT(1)
      comment: "Corrective work orders divided by all work orders. Re-aggregates correctly at any grouping."
      display_name: "Corrective Share"
      synonyms: ['corrective ratio', 'reactive work share']
      format:
        type: percentage
    - name: Planned Work Share
      expr: COUNT(1) FILTER (WHERE wo_type = 'PM') / COUNT(1)
      comment: "Planned maintenance (PM) work orders divided by all work orders"
      display_name: "Planned Work Share"
      synonyms: ['PM share', 'planned work ratio']
      format:
        type: percentage
    - name: Open Work Orders
      expr: COUNT(1) FILTER (WHERE closed_date IS NULL)
      comment: "Work orders with no closed date"
      display_name: "Open Work Orders"
      synonyms: ['backlog', 'open WOs']
    - name: Downtime Hours
      expr: SUM(downtime_hours)
      comment: "Equipment downtime caused by work orders (hours)"
      display_name: "Downtime Hours"
      synonyms: ['downtime', 'hours down', 'outage hours']
    - name: Avg Downtime per Corrective WO
      expr: SUM(downtime_hours) FILTER (WHERE is_corrective) / COUNT(1) FILTER (WHERE is_corrective)
      comment: "Average downtime hours per corrective work order (a ratio of sums, not an average of averages)"
      display_name: "Avg Downtime per Corrective WO"
      synonyms: ['mean downtime', 'average downtime']
    - name: Labour Hours
      expr: SUM(labour_hours)
      comment: "Labour hours booked"
      display_name: "Labour Hours"
      synonyms: ['man hours', 'manhours']
    - name: Maintenance Cost USD
      expr: SUM(total_cost_usd)
      comment: "Labour (hours x assumed blended rate) plus spare parts cost, USD"
      display_name: "Maintenance Cost (USD)"
      synonyms: ['total cost', 'maintenance spend', 'cost']
      format:
        type: currency
        currency_code: USD
    - name: Parts Cost USD
      expr: SUM(parts_cost_usd)
      comment: "Spare parts cost, USD"
      display_name: "Parts Cost (USD)"
      synonyms: ['spares cost', 'materials cost']
      format:
        type: currency
        currency_code: USD
    - name: Cost per Work Order USD
      expr: SUM(total_cost_usd) / COUNT(1)
      comment: "Average maintenance cost per work order, USD"
      display_name: "Cost per Work Order (USD)"
      synonyms: ['average cost per WO']
      format:
        type: currency
        currency_code: USD
    - name: Critical Equipment Work Orders
      expr: COUNT(1) FILTER (WHERE de.criticality = 'A')
      comment: "Work orders on criticality A equipment"
      display_name: "Critical Equipment Work Orders"
      synonyms: ['criticality A work orders', 'SECE work orders']
    - name: Equipment with Corrective Work
      expr: COUNT(DISTINCT equipment_id) FILTER (WHERE is_corrective)
      comment: "Distinct equipment items that had at least one corrective work order"
      display_name: "Equipment with Corrective Work"
      synonyms: ['bad actors', 'failed equipment count']
$$;
```

## Final metric view YAML: `gold.mv_assets`
```sql
CREATE OR REPLACE VIEW fleet_workshop.gold.mv_assets
WITH METRICS
LANGUAGE YAML
COMMENT 'Asset register KPIs: counts, criticality mix and age'
AS $$
  version: 1.1
  comment: "Equipment register metrics (latest register version per item). Grain: one equipment item."
  source: fleet_workshop.gold.dim_equipment

  joins:
    - name: dv
      source: fleet_workshop.gold.dim_vessel
      on: source.vessel_id = dv.vessel_id
    - name: dvd
      source: fleet_workshop.gold.dim_vendor
      on: source.vendor_id = dvd.vendor_id

  dimensions:
    - name: Vessel
      expr: dv.vessel_name
      display_name: "Vessel"
      synonyms: ['ship', 'FPSO', 'unit']
    - name: Region
      expr: dv.region
      display_name: "Region"
      synonyms: ['basin', 'area']
    - name: System
      expr: system_name
      comment: "Process system, e.g. Gas Compression"
      display_name: "System"
      synonyms: ['process system', 'plant area']
    - name: Equipment Class
      expr: equipment_class
      display_name: "Equipment Class"
      synonyms: ['equipment type', 'asset class']
    - name: Criticality
      expr: criticality
      comment: "A = most critical, C = least"
      display_name: "Criticality"
      synonyms: ['criticality rating']
    - name: Status
      expr: status
      comment: "In Service, Standby, Out of Service, Under Maintenance, Decommissioned"
      display_name: "Status"
      synonyms: ['operating status']
    - name: Manufacturer
      expr: dvd.vendor_name
      display_name: "Manufacturer"
      synonyms: ['vendor', 'OEM', 'supplier']
    - name: Install Year
      expr: YEAR(install_date)
      display_name: "Install Year"
      synonyms: ['year installed', 'commissioning year']

  measures:
    - name: Assets
      expr: COUNT(1)
      comment: "Equipment items in the register (including decommissioned)"
      display_name: "Assets"
      synonyms: ['equipment count', 'number of assets']
    - name: Active Assets
      expr: COUNT(1) FILTER (WHERE NOT is_decommissioned)
      comment: "Equipment items not decommissioned"
      display_name: "Active Assets"
      synonyms: ['live assets', 'installed equipment']
    - name: Critical Assets
      expr: COUNT(1) FILTER (WHERE criticality = 'A' AND NOT is_decommissioned)
      comment: "Active criticality A equipment"
      display_name: "Critical Assets"
      synonyms: ['criticality A assets']
    - name: Critical Share
      expr: COUNT(1) FILTER (WHERE criticality = 'A' AND NOT is_decommissioned) / COUNT(1) FILTER (WHERE NOT is_decommissioned)
      comment: "Share of active assets that are criticality A"
      display_name: "Critical Share"
      synonyms: ['share of critical equipment']
      format:
        type: percentage
    - name: Avg Age Years
      expr: AVG(age_years) FILTER (WHERE NOT is_decommissioned)
      comment: "Average age in years of active equipment"
      display_name: "Average Age (years)"
      synonyms: ['mean age', 'fleet age']
    - name: Out of Service Assets
      expr: COUNT(1) FILTER (WHERE status = 'Out of Service' AND NOT is_decommissioned)
      comment: "Active equipment currently out of service"
      display_name: "Out of Service Assets"
      synonyms: ['unavailable equipment']
$$;
```

## Stretch
**A. Window measures (experimental, `version: 0.1`)** in `notebooks/05_metric_views.sql`: cumulative and previous-month cost. Verified: 2024-01 cost 1,104,622; 2024-02 cumulative 2,349,395; previous-month column shifts by one month (null for the first month). Window measures need `version: 0.1` in the docs, so we put them in a separate view `gold.mv_maintenance_window`. Whether they can be combined with `version: 1.1` features such as `synonyms` in one view was **not tested**.
**B. Add your own measure**, for example `Parts Share of Cost = SUM(parts_cost_usd) / SUM(total_cost_usd)`; recreate the view and query it by `Failure Mode`.
**C. Dashboard (not built in the reference):** AI/BI dashboards can use the metric view as a dataset. Not prepared; suggest it as a take-home.

## Not defined on purpose: PM compliance
A true PM-compliance rate needs a planned **due date** per task. The workshop data has none, so we show *Planned Work Share* instead and discuss the data you would need. (Do not invent a due date to make a KPI look complete.)

## Troubleshooting (all hit while building)
| Symptom | Cause / fix |
|---|---|
| `Can't extract a value from "vessel.vessel_name"` | A join alias (`vessel`) equals a dimension name (`Vessel`); names are case-insensitive. Rename the join alias (we use `dv`, `de`, `dvd`, `dc`) |
| `cannot be resolved ... dvd.vendor_name` | Nested join columns must be chained: `de.dvd.vendor_name` |
| `SELECT *` fails on a metric view | Metric views require explicit dimensions plus `MEASURE()` |
| `MEASURE()` with `FROM IDENTIFIER(:catalog || ...)` | Works with a notebook widget parameter; does **not** work with a session variable (not a constant) |
| Column named with spaces | Use backticks: `` `Corrective Share` `` |
| Joins | Must be many-to-one; unmatched dimension rows are NULL (left outer). A many-to-many join silently uses the first match |

## Reset
`DROP VIEW IF EXISTS fleet_workshop.gold.mv_maintenance_window;` then re-run steps 3 and 6 to restore.

## Facilitator notes
- Governance hooks for later modules: comments, `display_name` and `synonyms` feed Genie (Lab 6a); certification feeds Genie Ontology (Lab 6c).
- Row filters and column masks on the underlying gold tables apply to metric-view queries using the **querying user's** identity (verified in Lab 6a).
- Materialization (pre-computed aggregates) is experimental; we did not test it.
