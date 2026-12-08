-- Configure > Instructions > SQL queries: one entry per block (title = the comment, query = the SQL)

-- Active assets by region and criticality
SELECT Region, Criticality, MEASURE(`Active Assets`) AS active_assets FROM <catalog>.<schema_prefix>gold.mv_assets GROUP BY ALL ORDER BY ALL;

-- Average age of active assets by process system
SELECT System, MEASURE(`Avg Age Years`) AS avg_age_years FROM <catalog>.<schema_prefix>gold.mv_assets GROUP BY ALL ORDER BY avg_age_years DESC;

-- Overhaul tasks with the most estimated hours
SELECT equipment_class, est_hours FROM <catalog>.<schema_prefix>gold.dim_task WHERE task_name LIKE '%Overhaul%' ORDER BY est_hours DESC LIMIT 5;
