# asset_master pipeline: how to point it at your own data (NEMO swap)

The pipeline is plain SQL and uses two **pipeline Parameters** (Pipeline settings > Parameters): `catalog` and `schema_prefix`. SQL reads them as named parameters `:catalog` and `:schema_prefix` (values are always strings). Tables are created in `<catalog>.<schema_prefix>bronze|silver|gold`.

1. **Where files land:** in `01_bronze.sql`, change the `concat('/Volumes/', :catalog, '/', :schema_prefix, 'raw/landing/<entity>')` path of each source to your own landing Volume folder. Each entity has its own sub-folder (`equipment`, `vendors`, `vessels`, `parts`, `tasks`, `work_orders`).
2. **Columns:** bronze reads everything as text; edit the column list and casts in `02_silver.sql` to match your files. The CDC keys and sequence columns are in the `AUTO CDC` flows (equipment: `equipment_id`, `last_modified`; parts: `part_no`; work orders: `wo_id`).
3. **Gold:** `03_gold.sql` is the star schema; rename dimensions and columns there. Declared column types must match the query output exactly (cast explicitly). The labour rate used for cost (85 USD/hour) is a literal in `03_gold.sql`.
4. **Rules:** data-quality rules are the `CONSTRAINT ... EXPECT` lines in `02_silver.sql`.

## Why the files use `USE SCHEMA` (found by testing)
* `STREAM(...)` accepts only an **unqualified** table name, so `02_silver.sql` sets the default schema to the bronze schema while it defines streaming tables that read bronze, and to the silver schema for the AUTO CDC flows and their sources.
* `AUTO CDC INTO` cannot take `IDENTIFIER(<concatenation>)`, so its target is unqualified in the default schema.
* Plain `CREATE ... IDENTIFIER(:catalog || '.' || :schema_prefix || 'silver.name')` targets, batch `FROM IDENTIFIER(...)` reads in materialized views, and unqualified `FOREIGN KEY ... REFERENCES` all work.
