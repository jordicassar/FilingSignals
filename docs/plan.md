# Build Plan

The step-by-step order for building the project described in [proposal.md](proposal.md), with the review corrections below applied. Phases run in order, and each ends with a **Done when** check that must pass before the next phase starts. Each phase is developed on 2023q1 first, then run on all eight quarters.

## Contents

1. [Summary](#summary)
2. [Corrections to the proposal](#corrections-to-the-proposal)
3. [Workflow](#workflow)
4. [Phase 0: Setup](#phase-0-setup)
5. [Phase 1: Load](#phase-1-load)
6. [Phase 2: Discover](#phase-2-discover)
7. [Phase 3: Structure](#phase-3-structure)
8. [Phase 4: Clean](#phase-4-clean)
9. [Phase 5: Improve](#phase-5-improve)
10. [Phase 6: Validate](#phase-6-validate)
11. [Phase 7: Publish](#phase-7-publish)
12. [Phase 8: Analyze](#phase-8-analyze)
13. [Phase 9: Finish](#phase-9-finish)
14. [Phase 10: Extensions](#phase-10-extensions)

## Summary

| Phase | Script | Purpose |
|---|---|---|
| 0. Setup | `scripts/download.py`, `sql/00_setup.sql` | Download the sources; create schemas, audit log and rejects table |
| 1. Load | `sql/01_load.sql` | Load raw files into all-text staging tables |
| 2. Discover | `sql/02_discover.sql` | Profile the raw data before cleaning |
| 3. Structure | `sql/03_structure.sql` | Typed tables, metric dictionary and tag map |
| 4. Clean | `sql/04_clean.sql` | Deduplicate, pivot and flag outliers |
| 5. Improve | `sql/05_improve.sql` | Ticker bridge, returns, derived metrics and quality flags |
| 6. Validate | `sql/06_validate.sql` | Validation rules and reconciliation |
| 7. Publish | `sql/07_publish.sql` | Published views in the `reporting` schema |
| 8. Analyze | `sql/08_analyze.sql` | Queries answering the research questions |
| 9. Finish | none | Clean rebuild and final review |
| 10. Extensions | `sql/01_load.sql`, `sql/08_analyze.sql`, `.github/` | Load benchmark, robustness checks, charts and continuous integration |

---

## Corrections to the proposal

- **CIK format:** CIK is stored as an integer without leading zeros in both `sub.txt` and the ticker file. Store it as `BIGINT` with a range check, or pad it to 10 digits before a format check.
- **Consolidated totals:** filter `num` to `segments IS NULL AND coreg IS NULL` to get company-wide figures.
- **Q4 values:** 10-Ks report the full year (`qtrs = 4`), not Q4. Derive Q4 as the full year minus the first nine months (`qtrs = 3`), or compare the same quarter year over year.
- **Price coverage:** price data must extend into 2025, so late-2024 filings get a full 60-trading-day window.
- **Amendments:** use `sub.prevrpt` for the amendment flag, and account for later filings having less time to be amended.
- **Cross-table rules:** CHECK constraints can't reference other tables. The dictionary-driven sign rule and the no-look-ahead rule are validation queries or triggers that route failures to rejects.
- **Out-of-scope forms:** forms other than 10-K, 10-Q, 10-K/A and 10-Q/A (20-F, 40-F, 10-KT, …) are filtered and counted in the audit table, not sent to rejects.
- **SPACs:** SIC 6770 (blank-check companies) distorts finance-division margins, so it's excluded or reported separately. Filers with no SIC get their own group.
- **Hosted copy:** Supabase receives materialized tables (not views), and only the published outputs, within the 500 MB free tier. They sit outside the API-exposed `public` schema, or behind row-level security with a read-only policy.

## Workflow

Each phase, or each part of a larger phase, is built on its own branch:

1. `git switch main && git pull`
2. `git switch -c <branch-name>`, for example `load-stage` or `structure-sub`
3. Build the phase or part, then commit.
4. Push, open a PR and merge it on GitHub.
5. Return to step 1. The next branch starts only after the last PR is merged.

---

## Phase 0: Setup

**Scripts:** `scripts/download.py`, `sql/00_setup.sql`

- [x] Place the SEC quarters at `data/raw/sec/2023q1/` … `data/raw/sec/2024q4/`. Git ignores `data/`, so nothing is uploaded.
- [x] Write `scripts/download.py`. It downloads and unzips into `data/raw/`, writes a manifest of each file's URL and download date for reproducibility, and does nothing else. It covers:
  - [x] The 8 SEC quarterly zips (`2023q1.zip` … `2024q4.zip`), skipping any that already exist. The SEC requires a User-Agent header naming the requester.
  - [x] `company_tickers_exchange.json` → `data/raw/tickers/`
  - [x] Stooq daily U.S. prices → `data/raw/stooq/`, with dates running into 2025.
- [x] Create the database: `createdb filing_signals`
- [x] Write `sql/00_setup.sql`. It creates:
  - [x] Schemas: `staging`, `clean`, `reporting`
  - [x] `clean.audit_log`: run time, script, stage, table, rows in, kept, rejected and filtered
  - [x] `clean.rejects`: source table, row key, reason, stage and the raw row as `jsonb`
- [x] Add a "How to run" section to the README.

**Done when:** `psql -d filing_signals -f sql/00_setup.sql` runs cleanly, and runs a second time with no errors.

## Phase 1: Load

**Script:** `sql/01_load.sql`

- [x] Create staging tables for `sub`, `num`, `pre` and `tag`. Every column is `TEXT`, plus a `source_quarter` column, so a bad value can never stop a load.
- [x] Load each file with `\copy`. The files are tab-delimited with a header row, and use CSV quoting (`QUOTE '"'`) for fields that contain tabs or quotes.
- [x] Wrap each quarter's load in `BEGIN … COMMIT`, so a failure leaves nothing half-loaded.
- [x] Load the ticker JSON into a staging `jsonb` table.
- [x] Load the Stooq files into `staging.prices` (all text).
- [x] After each load, write the row count to `audit_log` and check it against the source file.
- [x] Add indexes on `num(adsh)`, `num(tag, version)` and `sub(adsh)`.

**Done when:** all 8 quarters, the tickers and the prices are loaded, and the audit counts match the files.

**Implementation notes:** 63.4M rows load in 3 min 15 s, and every `audit_log` row reconciles against its source files ([benchmarks.md](benchmarks.md)). What turned out differently from the plan:

- **Quoting:** the SEC files use CSV quoting, so `QUOTE '"'` is required. A never-occurring quote character split rows with embedded tabs, and left `""` in the text while row counts still matched.
- **Row counts:** the SEC files are counted with `wc -l` minus the header. The ticker file is a single line, so it's counted by its `],[` separators. The prices are counted as total lines minus one header per non-empty file.
- **Stooq:** each of the 13,344 non-empty files has its own header, so `\copy … FROM PROGRAM` strips line 1 of each file with `awk` before loading. 23 files are empty.
- **Collation:** identifier columns (`adsh`, `tag`, `version`, `cik`, `form`, `fp`, `uom`, `ticker`, `date`) are `COLLATE "C"`. With the database default, `en_US.UTF-8`, the two `num` indexes took about 85 s each; with `"C"`, 15 s and 25 s.

## Phase 2: Discover

**Script:** `sql/02_discover.sql` · **Findings:** [discovery.md](discovery.md)

- [x] Source file formats: quoting, line endings, headers and empty files, recorded while building the load
- [x] Row counts and missing values for every column of `sub`, `num`, `pre` and `tag`
- [x] Distinct values of `form`, `fp`, `qtrs` and `uom`, including the forms outside scope and how many there are
- [x] Confirm the corrections to the proposal:
  - [x] CIK has no leading zeros, in `sub` and in the ticker file
  - [x] `filed`, `period` and `ddate` use the `yyyymmdd` format
  - [x] `prevrpt` values
  - [x] `segments` and `coreg` are present
- [x] Tags: most frequent tags, and the custom-tag share (`tag.custom = 1`), by distinct tags and by facts
- [x] Tag definitions: for each of the 15 metrics, the `tlabel`, `doc`, `iord`, `crdr` and `datatype` of its candidate tags, and whether they change between taxonomy versions
- [x] Tag coverage: how many in-scope filers use each candidate tag
- [x] Prices:
  - [x] Missing values per column
  - [x] Date range, invalid dates, non-numeric and zero or negative closes, and SPY coverage. Gaps in individual tickers are counted in Phase 4.
  - [x] Duplicate `(ticker, date)` rows
  - [x] Rows outside the 2022–2025 analysis window
- [x] Bridge: how many in-scope filers have a ticker, how many of those tickers appear in the prices, and how share classes are written on each side
- [x] SIC codes: companies with no SIC, and the count of SIC 6770 (SPACs)

**Done when:** [discovery.md](discovery.md) answers each item above with numbers and ends each finding with its decisions.

## Phase 3: Structure

**Script:** `sql/03_structure.sql`

- [x] Create typed `clean` tables. Each is built in its own part, in this order, because `num`'s foreign key needs `sub`:
  - [x] `clean.sub`
  - [x] `clean.num`
  - [x] `clean.tag`, `clean.tickers` and `clean.prices`
- [x] Rules for the typed tables:
  - [x] `cik` is `BIGINT` with a range check.
  - [x] Dates are converted to `DATE`.
  - [x] The Stooq `.US` suffix is stripped. Ticker formats otherwise match the SEC file, so no other normalization is needed.
  - [x] `clean.prices` keeps 2022–2025 only (8.5M of 28.2M rows), with primary key `(ticker, date)` and `CHECK (close > 0)`. Rows outside the window are counted as filtered. The window has no duplicate pairs, so the key holds; a duplicate in a future load would fail it and roll back the prices load.
  - [x] The `adsh` regex CHECK, NOT NULLs and a foreign key from `num` to `sub` are in place.
  - [x] `clean.num` has a unique index on the fact key (`adsh, tag, version, ddate, qtrs, uom`) for consolidated facts only (`WHERE segments IS NULL AND coreg IS NULL`), which also serves `v_facts`.
  - [x] Identifier columns use `COLLATE "C"`, as in staging, so joins and indexes stay fast. Free-text columns such as company names keep the default.
- [x] Insert from staging to clean. Rows that fail a type or constraint check go to `rejects` with a reason. Forms outside scope are filtered out and only counted in `audit_log`, not rejected.
- [x] Create `clean.metric_dictionary`: the 15 metrics, each with its period type, expected sign and expected unit.
  - [x] The expected unit is `USD` for every monetary metric, including diluted EPS, which the SEC stores as `USD` rather than `USD/shares`.
  - [x] Expected sign, as in the proposal: positive for total assets and liabilities and equity; zero or positive for current assets, total and current liabilities, cash, revenue, cost of revenue and capital expenditures; either sign for net income, operating income, gross profit, equity, EPS and operating cash flow.
- [x] Create `clean.tag_map`, a many-tags-to-one-metric lookup with a priority order, with foreign keys to the tag table and the dictionary.
  - [x] 19 tags: the proposal's candidates without `SalesRevenueNet`, which no loaded taxonomy defines. Each tag is mapped for every taxonomy version it appears in (76 rows), because the tag table's key is `(tag, version)`.
  - [x] Revenue: `RevenueFromContractWithCustomerExcludingAssessedTax`, then `Revenues`. Cost of revenue: `CostOfRevenue`, then `CostOfGoodsAndServicesSold`.
  - [x] Net income and equity: the parent-only tag first (`NetIncomeLoss`, `StockholdersEquity`), the tag including noncontrolling interests as a fallback flagged by `includes_nci`.
- [x] Create `clean.sic_division`, holding the 10 ranges from the proposal. Every SIC code among in-scope filers falls in one of them.
- [x] Create a `v_facts` view that:
  - [x] keeps consolidated totals only (`segments IS NULL AND coreg IS NULL`)
  - [x] keeps mapped tags only
  - [x] matches each metric's expected unit
  - [x] keeps facts with a value only, so a fallback tag can fill in where the first tag has none
  - [x] uses `qtrs = 0` for instant metrics, `qtrs = 1` for quarterly duration metrics and `qtrs = 4` for annual ones, and keeps `qtrs = 3` for deriving Q4 in Phase 4
  - [x] filters `qtrs = 2` and every value above 4, counting them in `audit_log`

**Done when:** every staging row is accounted for as kept, rejected or filtered, and the `audit_log` totals reconcile.

**Implementation notes:** each table is moved from staging in the same pattern, inside one transaction:

- **Check view:** a temporary view labels every staging row with a `reason` from a `CASE` expression, or NULL when the row is clean. Each check tests for NULL explicitly, because a comparison with NULL is never true. `pg_input_is_valid(x, 'date')` tests a date without raising an error, so an invalid value such as `20230231` becomes a reject rather than stopping the load.
- **Scope first:** out-of-scope rows are filtered before any check, so a 20-F with no fiscal year counts as filtered, not rejected.
- **Re-runnable:** the transaction first deletes the step's rejects from earlier runs, so running the script again replaces them instead of duplicating them. `audit_log` keeps one row per run.
- **Real reconciliation:** `rows_kept` counts the rows that actually landed in the clean table, not the view, so the `audit_log_reconciles` CHECK would catch an insert that lost or added rows.
- **Scope by filing:** a fact is in scope when its filing is in `clean.sub`, tested with a `LEFT JOIN` in the check view. Facts of filtered or rejected filings count as filtered.
- **Constraints after the load:** the foreign key and unique index on `clean.num`, and the primary key on `clean.prices`, are added after the insert, inside the same transaction, so they are validated once rather than row by row, and a violation rolls back the whole table. `clean.num` is dropped before `clean.sub`, because its foreign key depends on it.
- **Dates:** each date is checked with `pg_input_is_valid(x, 'date')` and then cast with `x::date`. Both use the same date parser, so every value that passes the check converts; `to_date` follows different, more lenient rules.
- **Safe casts:** where a check needs a number (`close > 0`), the check that the text is numeric comes on an earlier `WHEN` line. `CASE` tests its conditions in order, while the parts of an `OR` can be evaluated in any order.
- **Repeated definitions:** `staging.tag` repeats each definition in every quarter's file, so the check view reads `SELECT DISTINCT` rows, and the 44,885 repeats are counted as filtered.
- **Tickers:** the ticker file is one JSON document. The check view unpacks it with `jsonb_array_elements`, and each security counts as one input row.
- **Prices:** the check view strips `.US`, renames `vol` to `volume`, and marks rows dated 2022–2025 as `in_window`; the rest are filtered.
- **Lookup tables:** the dictionary and SIC divisions are typed in with `INSERT … VALUES`, and CHECK constraints catch invalid period types and sign rules. The tag map types each of the 19 mappings once in a `VALUES` list used as a table, and joins it to `clean.tag` to add a row for each taxonomy version. `tag_map` is dropped first, because it references both `clean.tag` and the dictionary.
- **Facts view:** `clean.v_facts` joins `clean.num` to the tag map, the dictionary and `clean.sub`, and keeps 1.54M of the 24.0M facts. It is dropped before every table, because it reads four of them. The lookup tables are analyzed right after they are filled: without statistics, the planner assumed they were nearly empty, and the audit row's count of the view ran for more than 4 minutes instead of 13 seconds ([benchmarks.md](benchmarks.md)).

| Table | Rows in | Kept | Rejected | Filtered |
|---|---|---|---|---|
| `clean.sub` | 55,635 | 49,083 | 1 (`missing_fy`) | 6,551 (out-of-scope forms) |
| `clean.num` | 28,176,038 | 24,046,216 | 0 | 4,129,822 (facts of filings not in `clean.sub`) |
| `clean.tag` | 739,205 | 694,320 | 0 | 44,885 (repeated definitions) |
| `clean.tickers` | 10,419 | 10,419 | 0 | 0 |
| `clean.prices` | 28,219,090 | 8,454,506 | 0 | 19,764,584 (outside 2022–2025) |
| `clean.v_facts` | 24,046,216 | 1,543,939 | 0 | 22,502,277 (segment and co-registrant rows, unmapped tags, other units, missing values, other period lengths) |

## Phase 4: Clean

**Script:** `sql/04_clean.sql`

- [x] Deduplicate with `ROW_NUMBER() OVER (PARTITION BY cik, metric, ddate, qtrs …)`, building two versions. A value is identified by company, metric, period end and period length; within one filing, the primary tag wins over its fallback (`priority` is the last sort key).
  - [x] **latest** (`ORDER BY filed DESC, adsh DESC, priority`) in `clean.facts_latest`, used for `company_financials`
  - [x] **original** (`ORDER BY filed ASC, adsh ASC, priority`) in `clean.facts_original`, used for the return analysis
- [x] Derive Q4 duration values as FY (`qtrs = 4`) minus 9 months (`qtrs = 3`), separately in each version, into `clean.quarters_latest` and `clean.quarters_original`. The 10-Qs cover Q1–Q3 only, so this is the only source of Q4 figures for most companies. The nine-month value comes from the Q3 10-Q, a different filing that can be amended, so Q4 is derived after deduplication rather than in Phase 3.
  - [x] The nine-month value must end 84 to 98 days before the full year, which allows for 52/53-week fiscal years; no full-year value matches more than one.
  - [x] Where a 10-K reports Q4 directly (`qtrs = 1`), that value is used and nothing is derived.
  - [x] Diluted EPS is never derived: per-share amounts can't be subtracted, because the share count changes during the year. EPS gets a Q4 only where a 10-K reports one.
- [x] Pivot from long to wide (one row per company per quarter end) with `max(value) FILTER (WHERE metric = …)` per metric, into `clean.financials_latest` and `clean.financials_original`.
- [x] Count missing values per metric and industry into `clean.missing_values`. The fallback tags are already applied by the deduplication ranking, so no separate `COALESCE` is needed. Metrics without a tag stay missing rather than being derived from other metrics.
- [x] Use the period-end date and fiscal-year fields, not the file's quarter label: every table is keyed on `ddate`, and the facts carry the filing's `fy` and `fp`.
- [x] Prices: count gaps per ticker into `clean.price_gaps`. Closes of zero or less are already excluded by `clean.prices`' `CHECK (close > 0)`.
- [x] Outliers: flag one-day price moves over 50% and margins beyond ±1,000% into `clean.outliers`, with each margin's `PERCENT_RANK()` among all margins. Flag them, never delete them.

**Done when:** each (cik, period) appears once in each version, and the outlier and missing-value counts are logged.

**Implementation notes:**

- **Two-level query:** a window function can't be filtered in the same query's `WHERE`, which runs before the numbering, so the row number is computed in a derived table and the outer query keeps `rn = 1`.
- **Primary key on the identity:** both tables have `PRIMARY KEY (cik, metric, ddate, qtrs)`, so the database guarantees one row per value.

| Table | Rows in | Kept | Filtered (duplicates) |
|---|---|---|---|
| `clean.facts_latest` | 1,543,939 | 863,839 | 680,100 |
| `clean.facts_original` | 1,543,939 | 863,839 | 680,100 |

Of the 863,839 values, 316,683 appear in more than one filing, so the two versions take them from different filings, and 33,288 have a different number in the two versions: a later filing restated or reclassified them.

- **Quarterly series:** instant metrics keep their quarter-end values (`qtrs = 0`) and duration metrics their one-quarter values (`qtrs = 1`); derived Q4s are added with `source = 'derived'`, skipping any quarter already reported (`NOT EXISTS`). Because a derived Q4 is built from two facts, it gets its own audit row.
- **Pivot:** `GROUP BY cik, ddate` collapses up to 15 rows into one; `max(value) FILTER (…)` picks each metric's single value, or NULL where it isn't reported, so missing stays missing.

| Table (each version) | Rows in | Kept | Filtered |
|---|---|---|---|
| `quarters_*`, reported | 863,839 | 637,710 | 226,129 (nine-month and full-year facts) |
| `quarters_*`, derived Q4 | 105,751 | 59,166 | 46,585 (Q4 already reported, or no nine-month value) |
| `financials_*` | 696,876 | 86,002 | 610,874 (merged into one row per company and quarter) |

`financials_latest` holds 86,002 company-quarters for 6,852 companies. Revenue is present in 47,034 of them and net income in 69,284.

- **Missing values:** a CTE gives each company-quarter its division (from the filing's SIC, "Unclassified" where there is none), a `CROSS JOIN` with the dictionary pairs it with all 15 metrics, and a `LEFT JOIN` to `quarters_latest` leaves the value NULL where the metric is missing. The audit row checks that the 15 × 86,002 pairs are all counted.
- **Price gaps:** a ticker's expected days are SPY's trading days between its first and last price, so a ticker that lists or delists mid-window isn't counted as missing outside its own range.
- **Outliers:** `LAG(close)` over each ticker's dates gives the one-day change. `PERCENT_RANK()` is computed in a derived table over all margins before the outer `WHERE` keeps the extremes, so the rank places each outlier among every company-quarter, not only among the other outliers. The primary key `(kind, entity, date)` allows one flag per value.

| Table | Rows in | Kept | Filtered |
|---|---|---|---|
| `missing_values` | 1,290,030 (company-quarter × metric pairs) | 1,290,030, in 150 rows (15 metrics × 10 divisions) | 0 |
| `price_gaps` | 11,114 tickers | 11,114 | 0 |
| `outliers`, price moves | 8,443,392 (days with a previous close) | 6,009 flagged | 8,437,383 within ±50% |
| `outliers`, margins | 44,254 (revenue > 0 and net income reported) | 3,618 flagged | 40,636 within ±1,000% |

The findings from these tables (structurally missing metrics, quarterly cash flows, price gaps and the largest moves) are in [discovery.md](discovery.md#8-data-quality-after-cleaning).

## Phase 5: Improve

**Script:** `sql/05_improve.sql`

- [x] Bridge: map each CIK to one primary ticker in `clean.ticker_bridge`, picking the ticker with the highest average volume when there are several share classes or listings. 4,590 of 6,867 in-scope filers have a ticker and 3,831 one with prices; OTC securities have no Stooq prices, so the return analysis covers exchange-listed companies.
- [x] Returns, computed with `LEAD` over each ticker's trading days, into `clean.filing_returns`:
  - [x] The start is the market's (SPY's) first trading day strictly after `filed`. Weekend and holiday filings roll forward to the next trading day; a `CHECK (start_date > filed)` enforces the no-look-ahead rule.
  - [x] 20- and 60-trading-day returns
  - [x] Excess returns over SPY over the same dates
  - [x] A window that can't be filled exactly gets a NULL return and a reason: no ticker, no price on the start day, too little history, a gap (the ticker's 20th or 60th trading day isn't the market's), or a flagged price move inside the window.
- [x] Join each filing's own SIC (`sub.sic`) to its division in `clean.filing_divisions`, not one code per company: 198 filers changed SIC during the window, mostly SPACs after a merger. SIC 6770 is flagged with `is_spac` (2,352 filings) and keeps its finance division, so it can be excluded or reported on its own; filings with no SIC (1,128, all business development companies and credit funds) are "Unclassified".
- [x] Derived metrics, per company and quarter, in `clean.derived_latest` and `clean.derived_original`:
  - [x] Gross, operating and net margins
  - [x] Year-over-year change with `LAG`, comparing the same quarter a year earlier: revenue growth and the change in net margin
  - [x] Current ratio and debt-to-assets
- [x] Filing-quality flags per filing, in `clean.filing_flags`:
  - [x] **Amended:** `sub.prevrpt = 1`, which the SEC sets on the original filing once it has been amended (954 in-scope filings). The filing quarter and the days left until the end of the data are recorded with it, because the amended share falls from 3.4% of 2023q1 filings to 0.25% of 2024q4 filings.
  - [x] **Custom-tag share** of the filing's consolidated facts
  - [x] **Failed validation:** the column exists and is filled in during Phase 6
- [x] Combine everything into `clean.v_filings`, one row per filing, with the filing's own-quarter metrics from the original version.

**Done when:** there is one row per filing with returns, division and flags, and the match rates are logged.

**Implementation notes:**

- **Bridge:** a three-level query: average volume per company and ticker, then `ROW_NUMBER()` and `count(*) OVER (PARTITION BY cik)`, then the outer query keeps rank 1. Ties are broken by ticker, so every run picks the same one. The chosen ticker is the common stock for companies that also list preferred shares or notes (AGNC, Southern Co.); for ProShares Trust II, one CIK filing for 16 ETFs, any single ticker is arbitrary.
- **Strict windows:** `LEAD(date, 20)` over each ticker's own trading days gives its 20th day; comparing it with SPY's 20th day from the same start detects missing days, so every computed return covers exactly 20 or 60 market trading days. The reason is chosen by a `CASE` whose `WHEN`s are checked in order, so each NULL has exactly one reason.
- **Year over year:** `LAG` is partitioned by company and quarter-end month (`extract(month FROM ddate + 15)`, where the 15 days absorb 52/53-week fiscal years), so the previous row is the same quarter a year earlier even when a quarter in between is missing. A plain `LAG(…, 4)` matched 49,936 quarters; this matches all 59,090 that have a quarter 357–371 days earlier, and that range is still checked.
- **Divisions by zero:** every ratio is a `CASE` with no `ELSE`, so a missing or non-positive denominator gives NULL.
- **`v_filings` is a view,** like `v_facts`, so the validation flag written by Phase 6 is always current. It uses the original-version metrics, because returns are measured against what was known at the filing date.

| Table | Rows in | Kept | Filtered |
|---|---|---|---|
| `ticker_bridge` (has a ticker) | 6,867 filers | 4,590 | 2,277 (no ticker in the SEC file) |
| `ticker_bridge` | 4,590 | 3,831 | 759 (no prices, mostly OTC) |
| `filing_returns`, 20-day | 49,083 filings | 28,174 returns | 20,909 NULL |
| `filing_returns`, 60-day | 49,083 | 27,240 | 21,843 NULL |
| `filing_divisions` | 49,083 | 49,083 | 0 |
| `derived_latest`, `derived_original` | 86,002 company-quarters | 86,002 | 0 |
| `filing_flags` | 49,083 | 49,083 | 0 |
| `v_filings` | 49,083 | 49,083 | 0 |
| `v_filings`, own-quarter metrics | 49,083 | 48,973 | 110 (no metrics for the filing's period) |

| Reason for a NULL return | 20-day | 60-day |
|---|---|---|
| No ticker | 19,115 | 19,115 |
| No price on the start day | 761 | 761 |
| Gap in the ticker's prices | 731 | 1,110 |
| Flagged price move in the window | 302 | 857 |
| Too little history | 0 | 0 |

Prices extending into 2025 leave no filing short of a full 60-day window.

## Phase 6: Validate

**Script:** `sql/06_validate.sql`

- [x] Store every rule in a `clean.validation_rules` table (rule ID, check, description, method and where it is enforced): 13 rules, one per line of the proposal's validation table. This table is a deliverable.
- [x] Use CHECK constraints for single-row rules: identifier formats, allowed forms and `fp`, NOT NULLs. These are built into the typed tables in Phase 3 and recorded as rules R01–R03.
- [x] Use validation queries for rules that need other tables, sending failures to `rejects`:
  - [x] The dictionary-driven sign rule, checked on both quarterly versions: failing values go to `rejects` and stay in the tables, so the published views can exclude them
  - [x] No look-ahead: the window start is after `sub.filed`, checked against `clean.sub` itself, not only the copy in `filing_returns`
- [x] Formula checks on both versions of the financials, into `clean.validation_failures`. Failures are flagged, not deleted.
  - [x] Assets = liabilities and equity, within 1%
  - [x] Gross profit = revenue − cost of revenue, within 1%
- [x] Write the validation results back into the "failed validation" flag from Phase 5: true when the filing's own quarter fails a formula check or the sign rule, or its window fails the look-ahead check; NULL when its quarter has no metrics.
- [x] Join coverage queries, into `clean.coverage` and `clean.survivorship`:
  - [x] Share of filers with a ticker
  - [x] Share of those tickers that have prices, and of filings that get a 20- and 60-day return
  - [x] How the financials of unmatched filers compare with matched ones (survivorship bias)
- [x] Reconcile row counts into `clean.reconciliation`, from each script's latest run: for every stage, rows in = kept + rejected + filtered; what each stage keeps is what the next takes in; and the logged counts still match the tables.

**Done when:** every check returns a result, and the reconciliation query shows zero unexplained rows.

**Implementation notes:**

- **Rules as data:** `clean.validation_rules` names each check, its method and the script and object that enforce it, so a reader can trace every rule in the proposal to code. `clean.validation_failures` references it by `rule_id`.
- **Rejected, not removed:** sign-rule failures are copied to `rejects` with the full row as JSON and stay in the quarterly tables; Phase 7's published views exclude them. Each run first deletes its own earlier rejects, so the counts don't accumulate.
- **Formula checks on both versions** use one `UNION ALL` derived table over the latest and original financials, with a `version` column.
- **Write-back:** an `UPDATE … FROM` a derived table of `CASE WHEN EXISTS (…)` tests sets `failed_validation` on every filing. `05_improve.sql` rebuilds `filing_flags`, so `06_validate.sql` must run after it.
- **Coverage shares** use `LAG` (share of the previous step) and `FIRST_VALUE` (share of all) over a `VALUES`-style `UNION ALL` of step counts.
- **Latest run:** a script's latest run starts at the latest audit row of the first table it logs, so earlier and partial runs are ignored; a stage missing from the latest run has a NULL count and shows up as unexplained.

| Table | Rows in | Kept | Rejected | Filtered |
|---|---|---|---|---|
| Sign rule, latest | 696,876 values | 695,644 | 1,232 | 0 |
| Sign rule, original | 696,876 | 695,666 | 1,210 | 0 |
| No look-ahead | 49,083 windows | 49,083 | 0 | 0 |
| `validation_failures`, R07 | 108,552 company-quarters (both versions) | 108 flagged | 0 | 108,444 passed |
| `validation_failures`, R08 | 42,272 | 838 flagged | 0 | 41,434 passed |
| `filing_flags.failed_validation` | 49,083 filings | 48,973 with a result (1,097 true) | 0 | 110 (no metrics) |
| `coverage` | 7 steps | 7 | 0 | 0 |
| `survivorship` | 6,867 filers | 6,867 | 0 | 0 |
| `reconciliation` | 71 checks (42 stage, 18 handoff, 11 live) | 71 with zero unexplained | 0 | 0 |

The findings from these checks are in [discovery.md](discovery.md#10-validation).

## Phase 7: Publish

**Script:** `sql/07_publish.sql`

- [x] Create these views in `reporting`:
  - [x] `company_financials`, using the latest values, with sign-rule rejects published as NULL and the formula-check flags beside them
  - [x] `filing_returns`, using the originally filed values
  - [x] `data_quality_report`, showing completeness, validity, consistency and match rate by industry and filing quarter, with SPACs as their own group
- [x] Create `reporting.data_dictionary`, describing each column of each view: 70 columns, with names, order and types read from `information_schema` so they always match the views, and a unit and description for each.
- [x] Create an `analyst` role with `GRANT SELECT` on `reporting` only. An audit row checks that it can read every reporting object and has no access to `staging` or `clean`.
- [x] Export each view and the dictionary to CSV with `\copy (SELECT …) TO 'exports/…csv' CSV HEADER`. `exports/` is ignored by git and regenerated by the script; each file's data lines are logged against its view's rows.
- [x] Supabase, with `scripts/publish_supabase.sh`:
  - [x] Copy materialized tables (not views), and only the published outputs, within 500 MB: the four tables of the `published` schema, about 35 MB, copied with `pg_dump` in one transaction.
  - [x] Put them in a non-`public` schema, or turn on RLS with a read-only policy: `published` isn't exposed by the Data API, and the API roles have no access to it.

**Done when:** the `analyst` role can query `reporting` but not `staging`, and the CSVs and Supabase tables match the row counts.

**Implementation notes:**

- **Re-runs:** a view stops Postgres from dropping the tables it reads, so the drop blocks of `03` to `06` use `CASCADE`. Re-running a script drops the later scripts' views that read its tables; re-run the later scripts in order afterwards, as a rebuild from that stage would.
- **Rejected values:** `company_financials` turns each value rejected by the sign rule into NULL by checking its metric against an `array_agg` of the company-quarter's rejected metrics, so a reader never sees a value that failed validation, and `has_rejected_values` says where one was removed.
- **Data quality grain:** one row per industry and filing quarter (88 rows), measured on each filing's own quarter as originally filed: completeness is the share of the 15 metrics present, validity the share without sign-rule rejects, consistency the share passing the formula checks, and match rate the share with a priced ticker.

## Phase 8: Analyze

**Script:** `sql/08_analyze.sql` · **Findings:** `analysis.md`

- [x] Write SQL functions that `RETURNS TABLE` for financials and returns, taking industry and fiscal year as parameters: `reporting.financials_for(industry, year)` filters `company_financials` by the quarter end's calendar year, since it has no fiscal year, and `reporting.returns_for(industry, fy)` filters `filing_returns` by fiscal year. NULL means all.
- [x] Write one query per research question:
  - [x] **RQ1:** margins by division and industry, 2023 compared with 2024, in `analysis.rq1_margins`: medians over calendar Q1–Q3 of each year, since most 2024 Q4s are filed after the data ends
  - [x] **RQ2:** 60-day excess returns for companies whose margins improved, compared with the rest, in `analysis.rq2_margin_returns`
  - [x] **RQ3:** returns grouped by the quality flags (failed validation, amended, high custom-tag share). Compare amended and non-amended filings within the same filing quarter, since later filings had less time to be amended. In `analysis.rq3_quality_returns` and `analysis.rq3_amended_by_quarter`, with the quarters' differences weighted by their amended filings.
  - [x] **RQ4:** custom-tag share by industry, and what the most common custom tags are used for, in `analysis.rq4_custom_share` and `analysis.rq4_top_custom_tags`. The tag list reads `clean.num` and `clean.tag`, because tag names and labels aren't published.
- [x] Write `docs/analysis.md`: a short answer to each question, with the query behind it, and a note on limitations such as survivorship and SPACs. Each comparison of returns also gives its difference in standard errors.

**Done when:** all four questions are answered with numbers that come from the published views.

## Phase 9: Finish

- [x] Rebuild from scratch: `dropdb`, `createdb`, then run scripts `00` through `08` in order. The rebuild took 22 minutes and reproduced every published output exactly: all 15 database fingerprints and the four export checksums matched the ones taken before it (see [benchmarks.md](benchmarks.md#clean-rebuild)).
- [x] Run `EXPLAIN ANALYZE` on the heaviest queries and add any missing indexes. No index was missing; the returns insert's start day became an equality join to a trading calendar (35.7 s to 6.3 s), and `04_clean.sql` counts `v_facts` once for its audit rows (about 18 s saved). See [benchmarks.md](benchmarks.md#tuning-returns-and-audit-rows).
- [x] Make sure the README covers the purpose, data sources, how to run the project, the script order and where the outputs are. It lists every script with its time, the commands in order and the re-run rule, and an Outputs section names each published view, function, export and the Supabase copy.
- [x] Final review against the deliverables list in the proposal:
  - [x] Numbered SQL scripts for every stage, commented and run in order: `00_setup.sql` to `08_analyze.sql`, rebuilt from scratch in one chained run
  - [x] Published views `company_financials`, `filing_returns` and `data_quality_report`, also exported as CSV, with a data dictionary, a read-only `analyst` role and a copy on Supabase
  - [x] The metric dictionary (15 metrics), tag map (76 tag versions) and validation rules (13 rules) stored as tables in `clean`
  - [x] A short written analysis answering the four research questions, with the queries behind each result: [analysis.md](analysis.md)

**Done when:** a clean rebuild reproduces every published output, and every deliverable in the proposal is present.

## Phase 10: Extensions

Additions beyond the proposal's deliverables that strengthen the results and the engineering, within the same scope.

- [x] Load: test whether freezing the staging tables during the load (`VACUUM (FREEZE, ANALYZE)` instead of `ANALYZE`) speeds up the first reads, and explain the slower clean rebuild. Freezing made no difference (190 s against 191 s, with the same scan times), so `01_load.sql` is unchanged; a second fresh load ran at the usual speed, so the slow rebuild came from conditions on the machine, not the scripts.
- [x] Robustness: an event-study curve of daily excess returns around the filing (from 20 trading days before to 60 after), a placebo window before filing, standard errors clustered by filing week, and RQ2 and RQ3 compared within industry, size and filing quarter. The custom-tag result strengthens, the margin result holds but mostly predates the filing, and the failed-validation and amendment gaps disappear within similar companies; see [analysis.md](analysis.md#robustness).
- [x] Charts: the main results and the pipeline as Mermaid diagrams in the README and `analysis.md`, with the numbers produced by SQL: a pipeline flowchart, the event-study curve, returns by custom-tag quarter and the change in net margin by industry.
- [x] Continuous integration: a GitHub Actions workflow that runs `00` to `08` on a small committed fixture and fails on any unexplained row in the reconciliation. The fixture (`fixtures/raw/`, 6 MB) holds real SEC filings for 25 companies chosen to cover every path and synthetic prices, and is built by `sql/fixture/build_fixture.sql`; on it the pipeline runs in about 4 seconds and all 71 reconciliation checks pass.

- [x] Out of sample: the custom-tag comparison with quarter cut-offs set on 2023 filings and tested on 2024 filings. Within similar companies the gap halves, from 5.2 to 2.8 points, but stays significant (t = −3.4, clustered); the raw 2024 gap isn't significant. See [analysis.md](analysis.md#out-of-sample).
**Done when:** each addition is measured or tested, and the docs report what held up and what didn't.
