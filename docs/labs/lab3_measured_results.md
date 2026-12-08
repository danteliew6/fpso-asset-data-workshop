# Lab 3: measured results (facilitator workspace)

**Setup:** the reference workspace (Azure), serverless **Pro** warehouses `2X-Small` and `Medium` (1 cluster each), result cache defeated with a unique no-op predicate per run (`from_cache` = False on every row below). Tables: `bench_unclustered` (33,246,000 rows, 30 files, 47.9 MB, written in arbitrary order) and `bench_clustered` (same rows, `CLUSTER BY (vessel_id, opened_date)`, 24 files, 54.4 MB after OPTIMIZE). 3 runs per cell; figures below are the **mean of runs 2 and 3** (run 1 includes warm-up). Source: query history metrics (`execution_time_ms`, `total_time_ms`), raw file `lab3_bench_raw.csv`.

**Read this before quoting numbers:** one workspace, one day, one set of runs, sub-second queries on ~50 MB tables. Treat as illustrative. Attendee results will differ.

| Query | Table | Warehouse | exec ms (mean run 2-3) | total ms (mean run 2-3) | files read | files pruned | MB read |
|---|---|---|---|---|---|---|---|
| Q1 | unclustered | 2X-Small | 322 | 558 | 30 | 0 | 47.9 |
| Q1 | unclustered | Medium | 322 | 566 | 30 | 0 | 47.9 |
| Q1 | clustered | 2X-Small | 152 | 370 | 1 | 23 | 2.9 |
| Q1 | clustered | Medium | 184 | 418 | 1 | 23 | 2.9 |
| Q2 | unclustered | 2X-Small | 428 | 649 | 30 | 0 | 47.9 |
| Q2 | unclustered | Medium | 397 | 660 | 30 | 0 | 47.9 |
| Q2 | clustered | 2X-Small | 408 | 600 | 24 | 0 | 54.4 |
| Q2 | clustered | Medium | 331 | 577 | 24 | 0 | 54.4 |
| Q3 | unclustered | 2X-Small | 440 | 728 | 31 | 0 | 47.9 |
| Q3 | unclustered | Medium | 544 | 902 | 31 | 0 | 47.9 |
| Q3 | clustered | 2X-Small | 487 | 772 | 25 | 0 | 54.5 |
| Q3 | clustered | Medium | 451 | 777 | 25 | 0 | 54.5 |

## What the numbers show

1. **Clustering helped the selective query (Q1).** On the same warehouse, Q1 read **1 file (2.9 MB)** on the clustered table versus **30 files (47.9 MB)** on the unclustered one (23 files pruned), and its execution time was about 1.8-2.1x lower (322 ms to 152 ms on 2X-Small, 322 ms to 184 ms on Medium). The scan-everything queries (Q2, Q3) were not meaningfully different between the two tables, as expected.
2. **A bigger warehouse did not help here.** Medium was not faster than 2X-Small on these ~50 MB tables; differences are within run-to-run noise and Medium was slightly slower in some cells. The tables are too small to keep more compute busy. Teaching point: size a warehouse to the data and concurrency, not by default. We did **not** measure the larger-data regime, so we make no claim about when a bigger size starts to pay off.
3. **First-run effect:** the very first query on a warehouse took 3.4 s on Medium (Q1 unclustered run 1; warm-up/cold start), versus 0.5-0.6 s afterwards.
4. **A trap we hit:** with a single ~55 MB file per table, clustering showed no pruning at all (one file cannot be skipped). The notebook therefore sets a small `delta.targetFileSize` (2 MB) on the clustered table and repartitions the unclustered copy into 30 files so the comparison is fair. Real tables of this size would not need clustering; it matters at hundreds of files and up.
5. Earlier attempt, discarded: a `{r} = {r}` predicate was constant-folded and repeat runs hit the result cache, giving meaningless ~250 ms timings. Always check `from_cache` in query history.
