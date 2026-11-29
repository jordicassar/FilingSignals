# filing-signals

A PostgreSQL pipeline that cleans raw SEC XBRL filings, standardizes 15 core financial metrics across thousands of public companies, links them to daily stock prices, and tests whether reported results and filing quality (failed checks, amendments, custom tags) predict post-filing stock returns. Covers 2023–2024.

## Contents

1. [Summary](#summary)
2. [Research questions](#research-questions)
3. [Data sources](#data-sources)
4. [Pipeline](#pipeline)
5. [Repository layout](#repository-layout)
6. [How to run](#how-to-run)
7. [Documentation](#documentation)

## Summary

| Item | Detail |
|---|---|
| Scope | SEC filings 2023 Q1 – 2024 Q4, 15 financial metrics, 20- and 60-trading-day returns |
| Scale | 63.4M source rows loaded and reconciled against the raw files |
| Stack | PostgreSQL 17 for every transformation; Python only to download source files |

---

## Research questions

1. How do profit margins differ across industries, and how did they change from 2023 to 2024?
2. Do companies whose margins improve outperform other companies in the 60 trading days after their filing?
3. Do companies whose filings fail validation checks, are later amended, or rely heavily on custom tags show different stock returns after filing?
4. Which industries rely most on custom tags instead of the US-GAAP standard, and what are those tags used for?

## Data sources

| Dataset | Source | Used for |
|---|---|---|
| [Financial Statement Data Sets](https://www.sec.gov/data-research/sec-markets-data/financial-statement-data-sets) | SEC | Financial metrics, filing dates and filing-quality signals |
| [Company tickers and exchanges](https://www.sec.gov/files/company_tickers_exchange.json) | SEC | Bridge from company ID (CIK) to ticker |
| [Daily U.S. prices](https://stooq.com/db/h/) | Stooq | Post-filing returns, and SPY as the market benchmark |

Raw data is downloaded locally and never committed to the repository.

## Pipeline

Numbered SQL scripts, run in order, one per stage. Every transformation is a table expression (derived table, CTE, view or table-returning function), and every stage logs its row counts to an audit table.

| # | Script | Stage |
|---|---|---|
| 0 | `sql/00_setup.sql` | Schemas, audit log and rejects table |
| 1 | `sql/01_load.sql` | Load raw files into all-text staging tables |
| 2 | `sql/02_discover.sql` | Profile the raw data before cleaning |
| 3 | `sql/03_structure.sql` | Typed tables, metric dictionary and tag map |
| 4 | `sql/04_clean.sql` | Deduplicate, pivot and flag outliers |
| 5 | `sql/05_improve.sql` | Ticker bridge, returns, derived metrics and quality flags |
| 6 | `sql/06_validate.sql` | Validation rules and reconciliation |
| 7 | `sql/07_publish.sql` | Published views in the `reporting` schema, data dictionary, read-only `analyst` role and CSV exports |
| 8 | `sql/08_analyze.sql` | Queries answering the research questions |

Rows that fail a check go to a rejects table with a reason; nothing is silently dropped.

## Repository layout

```
filing-signals/
├── docs/       proposal, build plan, discovery findings, benchmarks
├── scripts/    download.py: downloads and unzips the source data
├── sql/        numbered pipeline scripts
└── data/       raw source files (local only, git-ignored)
```

## How to run

### Prerequisites

- Python 3 (standard library only; no packages to install)
- PostgreSQL 17, with `psql` and `createdb` on your `PATH`
- About 7 GB of free disk space for the raw and unzipped source files

### 1. Connect to PostgreSQL

The scripts never hard-code connection details. `psql` and `createdb` read the standard `PGHOST`, `PGPORT` and `PGUSER` environment variables, and use the PostgreSQL defaults (local socket, port 5432, your OS user) when those are unset. If your server runs on a different port, set it first:

```bash
export PGPORT=5434
```

### 2. Download the source data

The SEC rejects requests without a User-Agent that names the requester. Set it to your own name and email; it is read from the environment and never stored in the repository:

```bash
export SEC_USER_AGENT="Your Name you@example.com"
python3 scripts/download.py
```

The script downloads and unzips into `data/raw/`:

| Source | Location |
|---|---|
| SEC Financial Statement Data Sets, 2023 Q1 – 2024 Q4 | `data/raw/sec/<quarter>/` |
| SEC company tickers and exchanges | `data/raw/tickers/company_tickers_exchange.json` |
| Stooq daily U.S. prices | `data/raw/stooq/d_us_txt/` |

It skips anything already present, so it is safe to rerun. Each download's URL and UTC timestamp are recorded in `data/raw/manifest.json`.

**Stooq is a manual download.** The bulk file sits behind a browser page, so the script can't fetch it. Go to <https://stooq.com/db/h/>, choose **Daily → U.S. → ASCII**, and save the file as `data/raw/stooq/d_us_txt.zip` without unzipping it. Then rerun `download.py`, which unzips it. If the zip is missing, the script prints these instructions and carries on with the SEC files.

### 3. Build the database

```bash
createdb filing_signals
psql -d filing_signals -f sql/00_setup.sql
```

`00_setup.sql` creates the `staging`, `clean` and `reporting` schemas and the `clean.audit_log` and `clean.rejects` tables. It is safe to run more than once.

Then run the remaining scripts in numbered order:

```bash
psql -d filing_signals -f sql/01_load.sql
# … through sql/08_analyze.sql
```

The full load takes about 3–4 minutes. To rebuild everything from scratch, run `dropdb filing_signals` and repeat this step. Re-running one script also drops the later scripts' views that read its tables, so re-run the later scripts after it.

`07_publish.sql` writes the published outputs to `exports/` as CSV (`company_financials.csv`, `filing_returns.csv`, `data_quality_report.csv` and `data_dictionary.csv`). The folder is not committed; running the script regenerates it.

### 4. Publish to Supabase (optional)

`07_publish.sql` also copies the published outputs into tables in a `published` schema, about 35 MB. To host them on Supabase, create a project, copy its **Session pooler** connection string without the password, and run:

```bash
export SUPABASE_DB_URL='postgresql://postgres.<project-ref>@<pooler-host>:5432/postgres'
bash scripts/publish_supabase.sh
```

The password is asked for at a hidden prompt (or read from `~/.pgpass`), so it never appears in a command or a file. The script replaces the earlier copy in one transaction, revokes access for Supabase's API roles, and checks that every table has the same row count as the local copy. The `published` schema isn't `public`, so Supabase's Data API doesn't expose it.

## Documentation

| Document | Contents |
|---|---|
| [Proposal](docs/proposal.md) | Objective, datasets, methodology, risks and deliverables |
| [Build plan](docs/plan.md) | Phase-by-phase checklist and corrections to the proposal |
| [Discovery](docs/discovery.md) | What profiling the raw data revealed, and the decisions it led to |
| [Benchmarks](docs/benchmarks.md) | Load and query timings, and what made them faster |
| [Analysis](docs/analysis.md) | Answers to the four research questions, with the queries behind them and their limitations |
