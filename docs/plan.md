# Build Plan

A step-by-step order for building the project described in [proposal.md](proposal.md), with the corrections from [CLAUDE.md](../CLAUDE.md) applied. Work through the phases in order. Each phase ends with a "Done when" check. Don't start the next phase until that check passes.

Develop each phase on 2023q1 first. Once it works there, run it on all eight quarters.

## Git routine (every phase)

1. `git switch main && git pull`
2. `git switch -c <phase-name>` (for example `load-stage`)
3. Build the phase, then commit.
4. Push and open a PR. Merge it on GitHub.
5. Return to step 1. Start the next branch only after the last PR is merged.

---

## Phase 0: Setup

- [x] Move the SEC quarters into the repo, at `data/raw/sec/2023q1/` … `data/raw/sec/2024q4/`. Git ignores `data/`, so nothing is uploaded.
- [x] Write `scripts/download.py`. It downloads and unzips into `data/raw/`, writes a small manifest of each file's URL and download date (for reproducibility), and does nothing else. It covers:
  - [x] The 8 SEC quarterly zips (`2023q1.zip` … `2024q4.zip`), skipping any that already exist. The SEC requires a User-Agent header that names you.
  - [x] `company_tickers_exchange.json` → `data/raw/tickers/`
  - [x] Stooq daily US prices → `data/raw/stooq/`. Check that the dates run into 2025, so late-2024 filings get a full 60-day window.
- [x] Create the database: `createdb filing_signals`
- [x] Write `sql/00_setup.sql`. It creates:
  - [x] Schemas: `staging`, `clean`, `reporting`
  - [x] `clean.audit_log`, recording run time, script, stage, table, rows in, rows kept, rows rejected and rows filtered out
  - [x] `clean.rejects`, recording source table, row key, reason, stage and the raw row as `jsonb`
- [x] Add a "How to run" section to the README.

**Done when:** `psql -d filing_signals -f sql/00_setup.sql` runs cleanly, and you can run it a second time with no errors.

## Phase 1: Load (`sql/01_load.sql`)

- [x] Create staging tables for `sub`, `num`, `pre` and `tag`. Store every column as `TEXT` and add a `source_quarter` column. Typing comes later, so a bad value can never stop a load.
- [x] Load each file with `\copy`. The files are tab-delimited with a header row, and use CSV quoting (`QUOTE '"'`) for fields that contain tabs or quotes.
- [x] Wrap each quarter's load in `BEGIN … COMMIT`, so a failure leaves nothing half-loaded.
- [x] Load the ticker JSON into a staging `jsonb` table.
- [x] Load the Stooq files into `staging.prices` (all text).
- [x] After each load, write the row count to `audit_log`. Check that it matches `wc -l` minus the header line.
- [x] Add indexes on `num(adsh)`, `num(tag, version)` and `sub(adsh)`.

**Done when:** all 8 quarters, the tickers and the prices are loaded, and the audit counts match the files.

**Result (Nov 11, 2026):** done. 63.4M rows loaded, and every `audit_log` row reconciles against its source files. Full run 3 min 15 s; details in [benchmarks.md](benchmarks.md). What turned out differently from the plan:

- **Quoting:** the SEC files use CSV quoting, so `QUOTE '"'` is required. A never-occurring quote character split rows with embedded tabs, and left `""` in the text while row counts still matched.
- **Row counts:** the SEC files use `wc -l` minus the header. The ticker file is a single line, so it's counted by its `],[` separators; the prices are counted as total lines minus one header per non-empty file.
- **Stooq:** each of the 13,344 non-empty files has its own header, so `\copy … FROM PROGRAM` strips line 1 of each file with `awk` before loading. 23 files are empty.
- **Collation:** identifier columns (`adsh`, `tag`, `version`, `cik`, `form`, `fp`, `uom`, `ticker`, `date`) are `COLLATE "C"`. With the database default, `en_US.UTF-8`, the two `num` indexes took about 85 s each; with `"C"`, 15 s and 25 s.

## Phase 2: Discover (`sql/02_discover.sql`)

Run the profiling queries and write what you find in `docs/discovery.md`. That file becomes evidence for your write-up.

- [ ] Row counts and null counts per column for each staging table
- [ ] Distinct values and counts for `form`, `fp`, `uom` and `qtrs`
- [ ] Confirm the corrections from CLAUDE.md:
  - [ ] CIK has no leading zeros
  - [ ] `filed` and `ddate` use the `yyyymmdd` format
  - [ ] `segments` and `coreg` are present
  - [ ] `prevrpt` values
  - [ ] Forms outside scope (20-F, 40-F, 10-KT, …) and how many there are
- [ ] Most frequent tags, and the custom-tag share (`tag.custom = 1`)
- [ ] For each of the 15 metrics, read the tag definitions (`tlabel`, `doc`, `iord`, `crdr`) for its candidate tags
- [ ] Coverage of each candidate tag: how many filers use it
- [ ] Prices: date range per ticker, gaps, zero or negative closes, and whether SPY is present
  - [ ] Duplicate `(ticker, date)` rows: 13,344 non-empty files hold only 13,343 distinct tickers, so one ticker appears in two files
  - [ ] Rows outside the analysis window: history starts in 1962, while the project needs about 2022–2025
- [ ] Bridge: how many filers have a ticker, and how many of those tickers appear in the prices
- [ ] SIC: filers with no SIC, and the count of SIC 6770 (SPACs)

**Done when:** `docs/discovery.md` answers each item above with numbers.

## Phase 3: Structure (`sql/03_structure.sql`)

- [ ] Create typed `clean` tables for `sub`, `num`, `tag`, `tickers` and `prices`.
  - [ ] `cik` is `BIGINT` with a range check.
  - [ ] Dates are converted to `DATE`.
  - [ ] The Stooq `.US` suffix is stripped.
  - [ ] The `adsh` regex CHECK, NOT NULLs and a foreign key from `num` to `sub` are in place.
  - [ ] Identifier columns use `COLLATE "C"`, as in staging, so joins and indexes stay fast. Free-text columns such as company names keep the default.
- [ ] Insert from staging to clean. Rows that fail a type or constraint check go to `rejects` with a reason. Forms outside scope are filtered out and only counted in `audit_log`, not rejected.
- [ ] Create `clean.metric_dictionary`: the 15 metrics, each with its period type, expected sign and expected unit.
- [ ] Create `clean.tag_map`, a many-tags-to-one-metric lookup with a priority order. It has foreign keys to the tag table and the dictionary. Use your Phase 2 coverage results to choose the tags.
- [ ] Create `clean.sic_division`, holding the 10 ranges from the proposal.
- [ ] Create a `v_facts` view that:
  - [ ] keeps consolidated totals only (`segments IS NULL AND coreg IS NULL`)
  - [ ] keeps mapped tags only
  - [ ] matches each metric's expected unit
  - [ ] uses `qtrs = 0` for instant metrics, and `qtrs = 1` for duration metrics in 10-Qs
- [ ] Derive Q4 duration values as FY (`qtrs = 4`) minus 9 months (`qtrs = 3`).

**Done when:** every staging row is accounted for as kept, rejected or filtered, and the `audit_log` totals reconcile.

## Phase 4: Clean (`sql/04_clean.sql`)

- [ ] Deduplicate with `ROW_NUMBER() OVER (PARTITION BY cik, period, metric …)`, building two versions:
  - [ ] **latest** (`ORDER BY filed DESC`), used for `company_financials`
  - [ ] **original** (`ORDER BY filed ASC`), used for the return analysis
- [ ] Pivot from long to wide (one row per company per period) with a CTE and `MAX(...) FILTER (WHERE metric = …)`.
- [ ] Count missing values per metric and industry. Use `COALESCE` with the fallback tags in priority order.
- [ ] Use the period-end date and fiscal-year fields, not the file's quarter label.
- [ ] Prices: exclude closes of zero or less, and count gaps per ticker.
- [ ] Outliers: flag one-day price moves over 50% and margins beyond ±1,000% using `PERCENT_RANK()`. Flag them, never delete them.

**Done when:** each (cik, period) appears once in each version, and the outlier and missing-value counts are logged.

## Phase 5: Improve (`sql/05_improve.sql`)

- [ ] Bridge: map each CIK to one primary ticker, picking the ticker with the highest average volume when there are several share classes.
- [ ] Returns, computed with `LEAD` over each ticker's trading days:
  - [ ] The start is the first trading day strictly after `filed`. Weekend and holiday filings roll forward to the next trading day.
  - [ ] 20- and 60-trading-day returns
  - [ ] Excess returns over SPY
- [ ] Join each company's SIC to its division. Mark SIC 6770 as SPAC so it can be excluded or reported on its own, and give filers with no SIC an "Unclassified" group.
- [ ] Derived metrics:
  - [ ] Gross, operating and net margins
  - [ ] Year-over-year change with `LAG`, comparing the same quarter a year earlier
  - [ ] Current ratio and debt-to-assets
- [ ] Filing-quality flags per filing:
  - [ ] **Amended:** a later filing's `prevrpt` points back to it. Record the days left until the end of the data, so late filings, which had less time to be amended, can be accounted for.
  - [ ] **Custom-tag share**
  - [ ] **Failed validation:** filled in during Phase 6

**Done when:** you have one row per filing with returns, division and flags, and the match rates are logged.

## Phase 6: Validate (`sql/06_validate.sql`)

- [ ] Store every rule in a `clean.validation_rules` table (rule ID, description, SQL check). This table is a deliverable.
- [ ] Use CHECK constraints for single-row rules: identifier formats, allowed forms and `fp`, NOT NULLs.
- [ ] Use validation queries or triggers for rules that need other tables, sending failures to `rejects`:
  - [ ] The dictionary-driven sign rule
  - [ ] No look-ahead: the window start is after `sub.filed`
- [ ] Formula checks. Failures are flagged, not deleted.
  - [ ] Assets = liabilities and equity, within 1%
  - [ ] Gross profit = revenue − cost of revenue, within 1%
- [ ] Write the validation results back into the "failed validation" flag from Phase 5.
- [ ] Join coverage queries:
  - [ ] Share of filers with a ticker
  - [ ] Share of those tickers that have prices
  - [ ] How the financials of unmatched filers compare with matched ones (survivorship bias)
- [ ] Reconcile row counts: for every stage, rows in = kept + rejected + filtered.

**Done when:** every check returns a result, and the reconciliation query shows zero unexplained rows.

## Phase 7: Publish (`sql/07_publish.sql`)

- [ ] Create these views in `reporting`:
  - [ ] `company_financials`, using the latest values
  - [ ] `filing_returns`, using the originally filed values
  - [ ] `data_quality_report`, showing completeness, validity, consistency and match rate by industry and quarter
- [ ] Create `reporting.data_dictionary`, describing each column of each view.
- [ ] Create an `analyst` role with `GRANT SELECT` on `reporting` only.
- [ ] Export each view to CSV with `\copy (SELECT …) TO 'exports/…csv' CSV HEADER`. First decide whether `exports/` is committed to git or ignored.
- [ ] Supabase:
  - [ ] Copy materialized tables (not views), and only the published outputs. Check that they fit in 500 MB.
  - [ ] Put them in a non-`public` schema, or turn on RLS with a read-only policy.

**Done when:** the `analyst` role can query `reporting` but not `staging`, and the CSVs and Supabase tables match the row counts.

## Phase 8: Analyze (`sql/08_analyze.sql`)

- [ ] Write SQL functions that `RETURNS TABLE` for financials and returns, taking industry and fiscal year as parameters.
- [ ] Write one query per research question:
  - [ ] **RQ1:** margins by division and industry, 2023 compared with 2024
  - [ ] **RQ2:** 60-day excess returns for companies whose margins improved compared with the rest
  - [ ] **RQ3:** returns grouped by the quality flags (failed validation, amended, high custom-tag share)
  - [ ] **RQ4:** custom-tag share by industry, and what the most common custom tags are used for
- [ ] Write `docs/analysis.md`: a short answer to each question, with the query behind it, and a note on limitations such as survivorship and SPACs.

**Done when:** all four questions are answered with numbers that come from the published views.

## Phase 9: Finish

- [ ] Rebuild from scratch: `dropdb`, then `createdb`, then run scripts `00` through `08` in order. Everything should rebuild.
- [ ] Run `EXPLAIN ANALYZE` on the heaviest queries and add any missing indexes.
- [ ] Make sure the README covers the purpose, data sources, how to run the project, the script order and where the outputs are.
- [ ] Do a final review against the deliverables list in the proposal.
