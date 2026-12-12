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
8. [Query: tag coverage join](#query-tag-coverage-join)
9. [Queries: prices and bridge](#queries-prices-and-bridge)
10. [Structure: typed tables](#structure-typed-tables)
11. [Structure: statistics on the lookup tables](#structure-statistics-on-the-lookup-tables)
12. [Clean: deduplication](#clean-deduplication)
13. [Clean: quality tables](#clean-quality-tables)
14. [Improve: bridge, returns and flags](#improve-bridge-returns-and-flags)
15. [Validate: checks and reconciliation](#validate-checks-and-reconciliation)
16. [Tuning: returns and audit rows](#tuning-returns-and-audit-rows)
17. [Clean rebuild](#clean-rebuild)
18. [Load: freezing during the load](#load-freezing-during-the-load)

## Summary

| Change | Before | After | Effect |
|---|---|---|---|
| Count file lines with `wc -l` instead of `tail -n +2 \| wc -l` | 35.3 s | 7.5 s | 4.7× faster load (one quarter) |
| B-tree index on `num(adsh)` | 960 ms | 6.7 ms | About 140× faster lookup |
| `COLLATE "C"` on identifier columns | 85.7 s | 14.8 s | 5.8× faster index build |
| `maintenance_work_mem` 64 MB → 2 GB | 90.8 s | 85.7 s | No meaningful gain |
| `ANALYZE` on the lookup tables before counting `v_facts` | Over 4 min (cancelled) | 12.6 s | Audit row finishes; the view alone counts in 1.7 s |
| Filing start day by equality join to a trading calendar, not a scalar subquery | 35.7 s | 6.3 s | 5.6× faster returns insert, identical results |
| Count `v_facts` once with `\gset` for both deduplication audit rows | About 10 s per audit row | 0.17 s | About 18 s off `04_clean.sql` |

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

## Query: tag coverage join

```sql
SELECT n.tag, count(DISTINCT s.cik) AS filers, count(*) AS facts
FROM staging.num AS n
JOIN staging.sub AS s ON s.adsh = n.adsh
WHERE n.tag IN (…20 candidate tags…)
  AND n.version LIKE 'us-gaap/%'
  AND s.form IN ('10-K', '10-Q', '10-K/A', '10-Q/A')
  AND n.segments IS NULL AND n.coreg IS NULL
GROUP BY n.tag
ORDER BY filers DESC;
```

Counts in-scope filers per candidate tag, from discovery's tag coverage check.

| Measure | Value |
|---|---|
| Time | 4.5 s (plain run), 4.8 s (`EXPLAIN ANALYZE`) |
| Plan | Parallel Seq Scan on `num` (2 workers), Parallel Hash Join to `sub`, sort, Group Aggregate |
| Pages read | 641,080 (5.0 GB, the whole table) |
| Rows kept by the filter | 1,705,695 of 28,176,038 |
| Sort spill | About 70 MB across three processes |

**Finding:** unlike the custom-tag join, this query doesn't use the `num(tag, version)` index. The filter also needs `segments`, `coreg` and `adsh`, which the index doesn't hold, so every match would cost a visit to the table, and the 1.7M matches are spread across most of its pages. Reading the whole table once, in parallel, is cheaper, and the scan accounts for about 3.2 s of the total. An index that includes those columns could serve this query; `03_structure.sql` instead indexes consolidated facts in `clean.num` directly, so later queries on them don't scan the segment rows.

## Queries: prices and bridge

Single plain runs of the remaining discovery queries, timed with `time psql`.

| Query | Rows read | Time |
|---|---|---|
| Missing values per column | 28.2M | A few seconds (not timed) |
| Date range, distinct tickers and bad values | 28.2M | 38.2 s |
| SPY coverage | 28.2M | 1.0 s |
| Duplicate `(ticker, date)` pairs | 28.2M | 26.8 s |
| Rows outside the window | 28.2M | 1.4 s |
| In-scope filers with a ticker | 55,635 filings, 10,419 tickers | 0.15 s |
| SEC tickers with prices | 28.2M, 10,419 tickers | 7.9 s |

**Finding:** queries that only filter and count finish in about a second, while queries that group or deduplicate all 28.2M rows by ticker take 8–38 s. `staging.prices` has no index, and every `ticker` and `date` comparison runs over the full history. Keeping only 2022–2025 in `clean.prices` cuts the table to 30% of its rows before any return calculation.

## Structure: typed tables

One run of `sql/03_structure.sql` building all five typed tables, timed with `\timing` and `time psql`.

| Step | Rows | Time |
|---|---|---|
| `clean.sub`: rejects, insert, audit | 55,635 in, 49,083 kept | 0.8 s |
| `clean.num`: rejects insert | 0 written | 17.3 s |
| `clean.num`: typed insert | 24,046,216 | 2 min 2 s |
| `clean.num`: audit row | 28,176,038 counted | 22.3 s |
| Foreign key to `clean.sub` | 24,046,216 checked | 4.3 s |
| Partial unique index (consolidated facts) | 11,168,544 | 35.2 s |
| `clean.tag`: rejects, insert, audit | 739,205 in, 694,320 kept | 9.5 s |
| `clean.tickers`: rejects, insert, audit | 10,419 | 0.07 s |
| `clean.prices`: rejects insert | 0 written | 20.5 s |
| `clean.prices`: typed insert | 8,454,506 | 44.1 s |
| `clean.prices`: audit row | 28,219,090 counted | 22.0 s |
| `clean.prices` primary key | 8,454,506 | 8.6 s |
| `ANALYZE`, all tables | | 2.1 s |
| Full script | | 5 min 9 s |

The `clean.num` insert ranged from 1 min 32 s to 2 min 2 s across four runs, and its unique index from 21 s to 36 s. A later run that also built the three lookup tables took 4 min 16 s in total; the lookup tables (15, 10 and 76 rows) took under 15 ms together.

| Object | Size |
|---|---|
| `clean.num` table | 4.1 GB |
| Partial unique index on `clean.num` | 1.2 GB |
| `clean.prices` with its primary key | 890 MB |
| `clean.tag` with its primary key | 217 MB |
| `clean.sub` with its primary key | 8.4 MB |
| `clean.tickers` with its primary key | 1.1 MB |

**Finding:** for `num` and `prices`, the rejects insert and the audit row write almost nothing but take about 40 s each table, because the check view is a plain view: every statement that reads it re-runs the scan of the 28M staging rows (and, for `num`, the join to `clean.sub`). Adding the foreign key after the insert costs 4.3 s for one validation pass over all facts. Building the unique index costs more, because it sorts the 11.2M consolidated facts on six text and date columns.

## Structure: statistics on the lookup tables

The `clean.v_facts` audit row counts `clean.num` and the view, which joins `clean.num` (24.0M rows) to `tag_map` (76 rows), `metric_dictionary` (15 rows) and `clean.sub`.

| Version | Planner's view of the lookup tables | Plan | Time |
|---|---|---|---|
| Lookup tables never analyzed | `tag_map` about 640 rows, dictionary 4 rows (defaults) | Joins each consolidated USD fact to every dictionary row with the same unit before filtering by tag | Over 4 min, cancelled |
| `ANALYZE` after filling them | 76 and 15 rows | Joins facts to `tag_map` first, then the dictionary, then `clean.sub`, all as hash joins | 12.6 s for the audit row; 1.7 s for `count(*)` on the view alone |

**Finding:** a table that has just been created and filled has no statistics until it is analyzed, and the planner falls back on default guesses. Here it underestimated the dictionary and joined on the unit, which all 15 metrics share, so every USD fact was paired with every metric before the tag join removed almost all of them. With real row counts, it joins on the tag first, which leaves 1.5M facts. The script now analyzes the lookup tables immediately after inserting them, as it does for every other table. The audit row takes longer than the view's count because it counts `clean.num` and the view twice each.

The full script, with this fix, ran in 4 min 27 s.

## Clean: deduplication

One run of `sql/04_clean.sql`, timed with `\timing` and `time psql`. Each version ranks the 1.54M facts of `clean.v_facts` with `ROW_NUMBER()` and keeps the first in each group.

| Step | Rows | Time |
|---|---|---|
| `clean.facts_latest`: ranked insert | 863,839 | 11.4 s |
| `clean.facts_latest`: audit row | 1,543,939 counted | 10.0 s |
| `clean.facts_original`: ranked insert | 863,839 | 11.7 s |
| `clean.facts_original`: audit row | 1,543,939 counted | 10.1 s |
| `ANALYZE`, both tables | | 0.4 s |
| Full script | | 43.6 s |

Each table, with its primary key, takes 160 MB.

A later run added the quarterly series and the pivot for both versions (49.5 s in total):

| Step, per version | Rows | Time |
|---|---|---|
| `quarters_*`: reported quarters | 637,710 | 2.1 s |
| `quarters_*`: derived Q4 (self-join) | 59,166 | 0.6 s |
| `quarters_*`: two audit rows | | 0.5 s |
| `financials_*`: pivot | 86,002 | 0.7 s |
| `financials_*`: audit row | | 0.07 s |

`quarters_*` take 89 MB each and `financials_*` 12 MB each.

**Finding:** these steps read the deduplicated tables, not the view, so each takes about a second, and their audit rows a fraction of one. The 40 s spent on deduplication's audit rows comes entirely from re-running `clean.v_facts`.

**Finding:** each audit row takes almost as long as the insert it reports on, because `clean.v_facts` is a plain view: counting it twice re-runs its four-table join over `clean.num` twice. The script reads the view six times: once for each insert and twice for each audit row.

## Clean: quality tables

The full run of `sql/04_clean.sql`, adding the three quality tables to the deduplication, quarterly series and pivot, took 1 min 12 s.

| Step | Reads | Rows written | Time |
|---|---|---|---|
| `missing_values`: insert | 86,002 company-quarters × 15 metrics | 150 | 1.6 s |
| `missing_values`: audit row | | | 0.01 s |
| `price_gaps`: insert | 8.45M prices, joined to SPY's dates | 11,114 | 4.4 s |
| `price_gaps`: audit row | 8.45M prices (`count(DISTINCT ticker)`) | | 0.8 s |
| `outliers`: price moves (`LAG`) | 8.45M prices | 6,009 | 6.4 s |
| `outliers`: margins (`PERCENT_RANK`) | 44,254 margins | 3,618 | 0.05 s |
| `outliers`: price-move audit row | 8.45M prices, twice | | 2.0 s |
| `outliers`: margin audit row | | | 0.02 s |

The three tables together take about 2 MB.

**Finding:** the quality steps cost about 15 s of the 72 s, and almost all of it is in the steps that read `clean.prices`; the steps that read the 86,002-row `financials_latest` finish in well under two seconds. The deduplication's inserts and audit rows over `clean.v_facts` still take 46 s, about two thirds of the script.

## Improve: bridge, returns and flags

Runs of `sql/05_improve.sql`, timed with `\timing` and `time psql`. The first four sections took 39.2 s in total; the full script, with the flags and the combined view, took about 50 s.

| Step | Rows | Time |
|---|---|---|
| `ticker_bridge`: average volume, rank, keep the first | 3,831 | 1.7 s |
| `filing_returns`: `LEAD` windows, start day, reasons | 49,083 | 35.7 s |
| `filing_divisions` | 49,083 | 0.2 s |
| `derived_latest`, `derived_original`: margins, `LAG` year over year | 86,002 each | 0.5 s each |
| `filing_flags`: custom-tag share over `clean.num` | 49,083 | About 10 s (from the audit timestamps) |
| Audit rows, `COMMIT` and `ANALYZE`, all sections | | Under 0.5 s |

**Finding:** the returns insert took over 70% of the script, because each filing's start day was a scalar subquery over SPY's dates. Replacing it with an equality join to a trading calendar cut the insert to 6.3 s; [Tuning](#tuning-returns-and-audit-rows) shows the plan and the alternatives. The custom-tag share is the only other slow step, because it reads the 11.2M consolidated facts in `clean.num`.

## Validate: checks and reconciliation

The full run of `sql/06_validate.sql` took 1.95 s.

| Step | Rows | Time |
|---|---|---|
| Sign rule, latest: rejects insert | 1,232 of 696,876 | 0.20 s |
| Sign rule, latest: audit row | | 0.20 s |
| Sign rule, original: rejects insert and audit row | 1,210 | 0.39 s |
| No look-ahead check | 49,083 windows | 0.05 s |
| Formula checks R07 and R08, both versions | 946 flagged | 0.08 s |
| Write-back `UPDATE` of `failed_validation` | 49,083 | 0.35–0.49 s |
| Coverage and survivorship | 7 and 3 rows | 0.30 s |
| Reconciliation: 71 checks over the latest run of every script | 71 | 0.18 s |

**Finding:** every check reads the tables built by `04_clean.sql` and `05_improve.sql`, which hold at most about 700,000 rows, so the whole script runs in under two seconds. As in `03_structure.sql`, each sign-rule audit row takes as long as its insert, because both re-read the temporary check view.

## Tuning: returns and audit rows

`EXPLAIN ANALYZE` on the two slowest avoidable steps, each fix checked to give identical results.

### Returns insert

The plan showed that the start-day subquery, `(SELECT min(spy.date) FROM spy WHERE spy.date > s.filed)`, wasn't run once per filing. Postgres inlines the `f` CTE into the query that reads it, so the subquery was copied into every expression that uses `start_date`: about 20 subplans, each run 28,000 to 49,000 times over SPY's 1,003 dates. The earlier finding, that the cost came from scanning an unindexed CTE, named the right subquery but not why it ran so often.

| Version | Time (standalone) | Rows differing from the original |
|---|---|---|
| Original: scalar subquery in an inlined CTE | 34.3 s | |
| `f AS MATERIALIZED`, so the subquery runs once per filing | 9.4 s | 0 |
| Range join to a calendar of trading days (`filed >= prev_date AND filed < date`) | 11.4 s | 0 |
| Equality join to a calendar with one row per calendar day | 6.6 s | 0 |

The range join is slower than materializing, because a range condition can only be met with a nested loop over the 1,003 trading days. Expanding each trading day into the calendar days it covers, about 1,450 rows built with `generate_series`, turns the lookup into an equality that a hash join answers once. Inside `05_improve.sql` the insert now takes 6.3 s, down from 35.7 s, with the same 28,174 and 27,240 returns and the same reason counts. What remains is the `LEAD` window over 3.6M prices, about 4.7 s.

### Deduplication audit rows

Each audit row in `04_clean.sql` counted `clean.v_facts` twice, and each count re-runs the view's join over `clean.num` (1.7 s, longer straight after a large insert). Counting the view once into a psql variable with `\gset`, as `01_load.sql` does for line counts, cut each audit row from about 10 s to 0.17 s, with identical counts.

### Remaining costs

`03_structure.sql` still reads its check views over the 28M-row staging tables three times each for `num` and `prices`: rejects, typed insert and audit row. Materializing the check views as temporary tables would avoid the re-reads but write two 28M-row tables; the stage runs once per rebuild, so it is left as is.

## Clean rebuild

`dropdb`, `createdb` and scripts `00` to `08` in order, from the raw files, in one chained command that stops at the first failure. Every output was fingerprinted before the rebuild (row count and an MD5 of all rows in key order for the published views, the analysis views and the validation tables, and the MD5 of each CSV export) and again after it.

| Script | Rebuild | Second fresh load, timed per statement |
|---|---|---|
| `01_load.sql` and `02_discover.sql` | 12.5 min | 6.0 min (197 s and 162 s) |
| `03_structure.sql` | 8 min | 5.2 min (313 s); its first check of `num` took 17 s |
| `04_clean.sql` to `08_analyze.sql` | 1.5 min | About 1.5 min (from the re-runs) |
| Total | 22 min | About 12.5 min |

The rebuild's times come from the audit log, whose timestamps mark when each transaction starts, so `01_load.sql` and `02_discover.sql` can only be timed together.

All 15 database fingerprints and all four export checksums matched: the rebuild reproduces every published output exactly, including the quartiles of RQ3, which `NTILE` could in principle split differently where custom-tag shares tie.

**Finding:** the rebuild was twice as slow as expected, and the slowdown didn't come from the scripts. Its first check of `num` in `03_structure.sql` took 3 min 0 s; run again afterwards it took 6.1 s. One explanation, that the first full read of freshly loaded data must also write each row's commit status back to its page, was tested and ruled out (see [Load: freezing during the load](#load-freezing-during-the-load)): first scans right after a fresh load were as fast as later ones. A second fresh load into a scratch database, with every statement timed, ran `01_load.sql` in 197 s and `02_discover.sql` in 162 s, their usual speed. The rebuild's extra time therefore came from conditions on the machine during that run, such as competing disk activity, which the scripts can't control.

## Load: freezing during the load

`01_load.sql` ends with `ANALYZE` on the staging tables. `VACUUM (FREEZE, ANALYZE)` would also record every row as visible to all transactions while the data is still in memory, so the first later read wouldn't have to. Both versions were run in a scratch database, each from an empty database, then each large table was scanned twice with `count(*)`.

| Version | Load | First scans: `num` / `prices` / `pre` | Second scans |
|---|---|---|---|
| `ANALYZE` | 190 s | 0.65 / 1.12 / 0.14 s | 0.62 / 0.53 / 0.13 s |
| `VACUUM (FREEZE, ANALYZE)` | 191 s | 0.75 / 0.43 / 0.12 s | 0.55 / 0.45 / 0.11 s |

**Finding:** freezing during the load made no measurable difference to the load or to the scans after it, so `01_load.sql` keeps `ANALYZE`. A first scan after the load was already about as fast as a second one, so there was no first-read cost to remove.
