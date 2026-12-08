-- Configure > Instructions > SQL queries: one entry per block (title = the comment, query = the SQL)

-- Work orders and downtime hours by region
SELECT Region, MEASURE(`Work Orders`) AS work_orders, MEASURE(`Downtime Hours`) AS downtime_hours FROM <catalog>.<schema_prefix>gold.mv_maintenance GROUP BY ALL ORDER BY work_orders DESC;

-- Corrective share by process system
SELECT System, MEASURE(`Corrective Share`) AS corrective_share FROM <catalog>.<schema_prefix>gold.mv_maintenance GROUP BY ALL ORDER BY corrective_share DESC;

-- Maintenance cost by failure mode
SELECT `Failure Mode`, MEASURE(`Maintenance Cost USD`) AS cost_usd FROM <catalog>.<schema_prefix>gold.mv_maintenance WHERE `Failure Mode` <> 'None recorded' GROUP BY ALL ORDER BY cost_usd DESC;

-- Assets by criticality and status
SELECT Criticality, Status, MEASURE(`Active Assets`) AS active_assets FROM <catalog>.<schema_prefix>gold.mv_assets GROUP BY ALL ORDER BY ALL;

-- Work orders by quarter and type
SELECT `Opened Quarter`, `Work Order Type`, MEASURE(`Work Orders`) AS work_orders FROM <catalog>.<schema_prefix>gold.mv_maintenance GROUP BY ALL ORDER BY ALL;

-- Critical equipment work orders by vessel in 2026
SELECT Vessel, MEASURE(`Critical Equipment Work Orders`) AS critical_wos FROM <catalog>.<schema_prefix>gold.mv_maintenance WHERE `Opened Year` = 2026 GROUP BY ALL ORDER BY critical_wos DESC;
