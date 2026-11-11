# Benchmarks

Environment: Intel MacBook Pro, PostgreSQL 17.8 (Homebrew), local server.
Times are the `real`/`total` value from `time psql -f ...`.

## Load: 2023q1 (4,343,075 rows, UNLOGGED staging tables)

| Version | Time | Notes |
|---|---|---|
| `\copy` only, no line counts | 6.1 s | 4 files, no audit inserts |
| + audit rows, line counts via `tail -n +2 \| wc -l` | 35.3 s | |
| + audit rows, line counts via `wc -l`, header subtracted in SQL | 7.5 s | |

**Finding:** `tail -n +2 num.txt | wc -l` took 16.3 s on the largest file,
while `wc -l < num.txt` took 0.5 s. Counting with `wc` alone and subtracting
the header in SQL cut the load by about 28 s per quarter, with the same result.
## Full load: all sources

| Version | Time | Rows |
|---|---|---|
| 8 SEC quarters | 1 min 17 s | 35,231,014 |
| + tickers and Stooq prices | 2 min 29 s | 63,450,105 (+ 1 ticker document) |
| + 3 indexes and `ANALYZE` | 5 min 36 s | same |

## Index builds (`maintenance_work_mem` = 64 MB, the default)

| Index | Build time | Size |
|---|---|---|
| `num(adsh)` | 90.8 s | 198 MB |
| `num(tag, version)` | 90.5 s | 262 MB |
| `sub(adsh)` | 0.5 s | 2 MB |
| `ANALYZE` (all staging tables) | 8.4 s | |

## Query: one filing's facts from `staging.num` (28.2M rows)

`SELECT tag, value FROM staging.num WHERE adsh = '0000002488-23-000047';`
(AMD's 10-K, 422 rows)

| | Plan | Rows read | Time |
|---|---|---|---|
| No index | Parallel Seq Scan | about 28.2M | 960 ms |
| B-tree on `num(adsh)` | Bitmap Index Scan | 422 | 6.7 ms |

**Finding:** the index cut the query by about 140 times. Before `ANALYZE`, the
planner estimated 67,313 matching rows (no statistics on the new table);
afterwards it estimated 682, against 422 actual.
