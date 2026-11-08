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
