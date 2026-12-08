# Lab 1: Unity Catalog and governance

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Time:** ~40 min (CORE ~30, STRETCH ~10) | **Notebook:** `notebooks/01_unity_catalog_governance.sql` | **Checkpoint:** `notebooks/01_checkpoint.sql`
**Language:** SQL only (no Python needed in this lab). `GRANT`/`REVOKE`/`SHOW GRANTS` are run through `EXECUTE IMMEDIATE` because `IDENTIFIER()` is not accepted in those statements.

## Objective
Understand where permissions live (metastore > catalog > schema > table/volume), create and secure your own objects, and see lineage and audit data.

## Before you start
- Pick a unique schema name, e.g. `lab_<yourname>`. Set the notebook widgets `catalog` (default `fleet_workshop`) and `my_schema`.
- Compute: a serverless SQL warehouse or serverless notebook. Permissions needed: see the pre-read §2.1.

## Steps (CORE)
1. **Explore**: run the first cells (`SHOW SCHEMAS`, `SHOW TABLES`, `SHOW VOLUMES`, `LIST` on a volume path). Note the 3-level name `catalog.schema.table` and the volume path `/Volumes/<catalog>/<schema>/<volume>/...`.
2. **Create** your schema, a volume, and a managed table copied from `gold.dim_equipment` (criticality A). Run `DESCRIBE EXTENDED` and find **Owner**, **Type** (MANAGED) and **Location**.
3. **Grant / revoke**: grant `USE SCHEMA` and `SELECT` to the practice principal, view `SHOW GRANTS`, revoke again. Remember: privileges inherit downwards, and a user also needs `USE CATALOG` + `USE SCHEMA` on the parents.
4. **Comments and tags**: add a table comment and two tags; find them in Catalog Explorer.
5. **Lineage**: in Catalog Explorer open `gold.fact_work_order > Lineage` and click through to a column. Then run the two lineage queries on `system.access.*`.

## Steps (STRETCH)
6. Query `system.access.audit` for your own actions and for permission changes.
7. Read table-access counts from lineage; browse `information_schema.tables`.

## Expected results
- `DESCRIBE EXTENDED` shows Type `MANAGED` and you as Owner.
- `SHOW GRANTS` lists the practice principal after the grant and not after the revoke.
- The lineage graph shows bronze > silver > gold for the fact table (requires the Lab 2 pipeline to have run at least once).

## Troubleshooting
| Symptom | Fix |
|---|---|
| `PERMISSION_DENIED` on `system.*` | System tables need an admin to grant `USE SCHEMA`/`SELECT` on `system.access` (and `system.query`). Skip to Catalog Explorer lineage in the UI. |
| Lineage query returns nothing | Lineage can lag several minutes; also needs the pipeline to have run. |
| `GRANT ... TO IDENTIFIER(...)` fails on a user | Use backticks around emails inside the widget value, e.g. `` `a.b@company.com` ``. |
| Tag error mentioning allowed values | Your account has governed tags with fixed values for that key; use a different key. |
| Cannot create schema | You need `CREATE SCHEMA` on the catalog. Ask your admin or use an existing schema. |

## If you fall behind
Run `notebooks/01_checkpoint.sql`; it recreates your schema, volume and table.

## Facilitator caveat
The five `system.access.*` queries (lineage, audit) were **not executed** when this lab was built because the build user had no grant on `system.access`; everything else in the notebook was executed successfully. Verify those cells before the session.
