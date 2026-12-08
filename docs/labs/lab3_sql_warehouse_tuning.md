# Lab 3: SQL warehouses: size, read the profile, cluster the data

> **Names in this guide:** every notebook has two widgets, `catalog` and `schema_prefix` (your own prefix, for example `alice_`). A table written `gold.fact_work_order` means `<catalog>.<schema_prefix>gold.fact_work_order`, and a Volume path `raw/landing` means `/Volumes/<catalog>/<schema_prefix>raw/landing`. Run `notebooks/00_setup` first.

**Time:** ~25 min (CORE ~20, STRETCH ~5) | **Notebook:** `notebooks/03_sql_warehouse_tuning.sql`
**Language:** SQL only. Queries are run from the **SQL Editor** so you can choose the warehouse.

## Objective
See what warehouse size does (and does not) change, read a Query Profile, and apply liquid clustering for selective queries.

## Steps (CORE)
1. In the notebook, set `catalog`, `my_schema`, keep `scale` = 300, then run **CORE 1** to build `bench_unclustered` (~33M rows, ~50 MB each) and `bench_clustered`. This takes a few minutes.
2. Open the **SQL Editor**, choose a **small** serverless warehouse (e.g. 2X-Small). Run Q1, Q2, Q3 (in the notebook markdown) on `bench_unclustered`, three runs each. Write the times in the table below.
3. Switch to a **larger** warehouse (e.g. Medium). Repeat.
4. Run Q1 on `bench_clustered`. Compare the profile: files read vs pruned.
5. Run `EXPLAIN FORMATTED` (CORE 3) and find the scan filters.

## Your results table
| Query | Table | Warehouse | Run 1 | Run 2 | Run 3 | Files read / pruned |
|---|---|---|---|---|---|---|
| Q1 | unclustered | | | | | |
| Q1 | clustered | | | | | |
| Q2 | unclustered | small | | | | |
| Q2 | unclustered | larger | | | | |

Predict first: will the larger warehouse be faster? Will clustering help Q2?

## Reference results from our dry run (measured, not estimated)
See `docs/labs/lab3_measured_results.md`. Headline: on the clustered table Q1 read 1 file instead of 30 and ran about 1.8-2.1x faster; **a Medium warehouse was not faster than a 2X-Small** at this data size. Your timings will differ; the file counts should match.

## STRETCH
- Query `system.query.history` for read/pruned files and duration.
- `ALTER TABLE ... CLUSTER BY` to change clustering keys; look at `DESCRIBE CATALOG EXTENDED` for predictive optimization.

## What to take away
- More compute only helps when there is enough data to keep it busy; at ~50 MB a 2X-Small was as fast as a Medium. Right-size, do not default up.
- Clustering helps selective filters on the clustered columns; it does little for full scans.
- The first run includes warm-up; use runs 2 to 3 for comparison. Result caching is disabled in the lab.

## Troubleshooting
| Symptom | Fix |
|---|---|
| Table creation is slow | Lower `scale` to 300 (clustering still shows pruning). |
| Timings are identical on both warehouses | Expected at this data size (see measured results). Try a much larger `scale` if you want to look for the crossover. |
| Clustered table shows no pruned files | Check `DESCRIBE DETAIL`: if `numFiles` = 1 there is nothing to prune. Keep the `delta.targetFileSize` property from the notebook. |
| `system.query.history` denied | Admin must grant access to `system.query`; use Query History UI instead. |
| Warehouse is starting | Serverless starts in seconds; classic/pro can take minutes. First query includes start time. |

## Cleanup
Drop both benchmark tables (commented cell at the end of the notebook).
