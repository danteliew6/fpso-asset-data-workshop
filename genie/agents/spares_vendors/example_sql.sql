-- Configure > Instructions > SQL queries: one entry per block (title = the comment, query = the SQL)

-- Out-of-stock parts by vendor
SELECT v.vendor_name, COUNT(*) AS out_of_stock_parts FROM <catalog>.<schema_prefix>gold.dim_part p JOIN <catalog>.<schema_prefix>gold.dim_vendor v USING (vendor_id) WHERE p.stock_qty = 0 GROUP BY v.vendor_name ORDER BY out_of_stock_parts DESC;

-- Stock value by equipment class
SELECT equipment_class, SUM(unit_cost_usd * stock_qty) AS stock_value_usd FROM <catalog>.<schema_prefix>gold.dim_part GROUP BY equipment_class ORDER BY stock_value_usd DESC;
