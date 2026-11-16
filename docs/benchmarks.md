# Benchmarks

Timings for the pipeline's load and query steps, with what changed between runs and why. Each experiment changes one thing at a time.

## Contents

1. [Summary](#summary)
2. [Environment and method](#environment-and-method)
3. [Load: line counting](#load-line-counting)
4. [Load: full pipeline](#load-full-pipeline)
5. [Index builds](#index-builds)
6. [Query: one filing's facts](#query-one-filings-facts)
7. [Query: custom-tag share join](#query-custom-tag-share-join)

## Summary

| Change | Before | After | Effect |
|---|---|---|---|
| Count file lines with `wc -l` instead of `tail -n +2 \| wc -l` | 35.3 s | 7.5 s | 4.7× faster load (one quarter) |
| B-tree index on `num(adsh)` | 960 ms | 6.7 ms | About 140× faster lookup |
| `COLLATE "C"` on identifier columns | 85.7 s | 14.8 s | 5.8× faster index build |
| `maintenance_work_mem` 64 MB → 2 GB | 90.8 s | 85.7 s | No meaningful gain |

The full pipeline loads 63.4M rows, builds three indexes and gathers statistics in 3 min 15 s.

---

## Environment and method

| Item | Value |
|---|---|
| Machine | Intel MacBook Pro, 16 cores, 64 GB RAM |
| Database | PostgreSQL 17.8 (Homebrew), local server |
| Database collation | `en_US.UTF-8` (libc provider) |
| Staging tables | `UNLOGGED` |

- Script times are the `total` value from `time psql -f …`.
- Statement times come from psql's `\timing`; query times from `EXPLAIN ANALYZE`.
- Results are from single runs, so treat small differences (under about 10%) as noise.

## Load: line counting

Loading one quarter (2023q1, 4,343,075 rows) while reconciling each table against its source file.

| Version | Time | Notes |
|---|---|---|
| `\copy` only, no reconciliation | 6.1 s | 4 files, no audit rows |
| + audit rows, line counts via `tail -n +2 \| wc -l` | 35.3 s | |
| + audit rows, line counts via `wc -l`, header subtracted in SQL | 7.5 s | Same counts |

**Finding:** on the largest file, `tail -n +2 num.txt | wc -l` took 16.3 s, while `wc -l < num.txt` took 0.5 s. macOS's `tail` is slow at skipping lines in large files. Counting with `wc` alone and subtracting the header in SQL saved about 28 s per quarter with identical results.

## Load: full pipeline

All sources: 8 SEC quarters, the ticker file and the Stooq price history.

| Version | Time | Rows |
|---|---|---|
| 8 SEC quarters | 1 min 17 s | 35,231,014 |
| + tickers and Stooq prices | 2 min 29 s | 63,450,104, plus 1 ticker document |
| + 3 indexes and `ANALYZE` (default collation) | 5 min 36 s | Same |
| + 3 indexes and `ANALYZE` (`COLLATE "C"` identifiers) | 3 min 15 s | Same |

## Index builds

Three B-tree indexes, built after all data is loaded.

| Setting | `num(adsh)` | `num(tag, version)` | `sub(adsh)` | Full run |
|---|---|---|---|---|
| Defaults (64 MB, `en_US.UTF-8`) | 90.8 s | 90.5 s | 0.5 s | 5 min 36 s |
| `maintenance_work_mem = 2GB` | 85.7 s | 83.0 s | 0.5 s | 5 min 26 s |
| `COLLATE "C"` on identifier columns | 14.8 s | 24.5 s | 0.05 s | 3 min 15 s |

| Index | Size |
|---|---|
| `num(adsh)` | 198 MB |
| `num(tag, version)` | 262 MB |
| `sub(adsh)` | 2 MB |

`ANALYZE` on all staging tables took 8–9 s in each run.

A controlled test on one quarter of `num.adsh` (3.4M rows) isolated the cause:

| Collation | `maintenance_work_mem` | Build time |
|---|---|---|
| `en_US.UTF-8` | 64 MB | 20.0 s |
| `en_US.UTF-8` | 2 GB | 19.9 s |
| `"C"` | 2 GB | 2.9 s |
| `"C"` | 64 MB | 2.8 s |

**Finding:** memory wasn't the bottleneck; text comparison was. The database default, `en_US.UTF-8`, compares text using language rules through the operating system's C library, which is slow on macOS. An index build makes tens of millions of comparisons, so that cost dominates. Identifiers such as `adsh` and `tag` only need byte-wise comparison, so they're declared `COLLATE "C"`, while free-text columns keep the default. `num(tag, version)` gained less because its values are longer and it compares two columns.

## Query: one filing's facts

```sql
SELECT tag, value FROM staging.num WHERE adsh = '0000002488-23-000047';
```

AMD's 10-K: 422 matching rows out of 28,176,038.

| Version | Plan | Rows read | Planner estimate | Time |
|---|---|---|---|---|
| No index | Parallel Seq Scan | About 28.2M | 67,313 | 960 ms |
| B-tree on `num(adsh)` | Bitmap Index Scan | 422 | 682 | 6.7 ms |
| Same, `COLLATE "C"` | Bitmap Index Scan | 422 | 678 | 5.2 ms |

**Finding:** the index cut the lookup by about 140×. The table had no statistics before `ANALYZE`, so the planner overestimated the matching rows by 160×; afterwards its estimate was within a factor of two. The load script ends with `ANALYZE` so later stages start with accurate statistics.

## Query: custom-tag share join

```sql
SELECT count(*) AS facts, count(*) FILTER (WHERE t.custom = '1') AS custom_facts
FROM staging.num AS n
JOIN (SELECT DISTINCT tag, version, custom FROM staging.tag) AS t
  ON t.tag = n.tag AND t.version = n.version;
```

Joins all 28,176,038 facts to the 694,320 distinct tags, from discovery's tags check.

| Measure | Value |
|---|---|
| Time (two runs) | 3.7 s, 3.8 s |
| Plan | Nested Loop: deduplicate `tag`, then an Index Only Scan on `num(tag, version)` per tag |
| Index lookups | 694,320, about 41 facts each |
| Heap fetches | 0 |

**Finding:** the planner answers the join entirely from the `num(tag, version)` index without reading the 5.0 GB table, because the index holds every column the query needs. This is the first query to use that index, which justifies its 262 MB. The deduplication step sorts about 714,000 rows and spills about 56 MB to disk; it accounts for 0.65 s of the total. Under `EXPLAIN ANALYZE` the query takes 8.1 s, because timing each of the 694,320 lookups adds overhead, so the plain runs are the reliable figure.
