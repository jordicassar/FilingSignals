# filing-signals

[![pipeline](https://github.com/jordicassar/filing-signals/actions/workflows/pipeline.yml/badge.svg)](https://github.com/jordicassar/filing-signals/actions/workflows/pipeline.yml)

A PostgreSQL pipeline that cleans raw SEC XBRL filings, standardizes 15 core financial metrics across thousands of public companies, links them to daily stock prices, and tests whether reported results and filing quality (failed checks, amendments, custom tags) predict post-filing stock returns. Covers 2023–2024.

## Contents

1. [Summary](#summary)
2. [Research questions](#research-questions)
3. [Data sources](#data-sources)
4. [Pipeline](#pipeline)
5. [Outputs](#outputs)
6. [Repository layout](#repository-layout)
7. [How to run](#how-to-run)
8. [Documentation](#documentation)

## Summary

| Item | Detail |
|---|---|
| Scope | SEC filings 2023 Q1 – 2024 Q4, 15 financial metrics, 20- and 60-trading-day returns |
| Scale | 63.4M source rows loaded and reconciled against the raw files |
| Stack | PostgreSQL 17 for every transformation; Python only to download source files |
| Outputs | Three published views with a data dictionary, CSV exports and a hosted copy on Supabase |
| Findings | Filings that rely heavily on custom tags trail by about 4 points over 60 days, even within the same industry, size and quarter, and by 2.8 points in a 2024 out-of-sample test; margin improvers do slightly better, though most of that gap opens before the filing. See [Analysis](docs/analysis.md) |

### Findings at a glance

Filings that rely most on company-defined (custom) tags instead of the US-GAAP standard trail the market most after filing. The gap grows to 4.0 points within the same industry, size and quarter, and holds at 2.8 points when the groups are fixed on 2023 data and tested on 2024:

```mermaid
xychart-beta
    title "60-day excess return by custom-tag quarter"
    x-axis "Custom-tag share of the filing's facts" ["Lowest quarter", "Second", "Third", "Highest quarter"]
    y-axis "Mean excess return over SPY (%)" -6 --> 0
    bar [-2.83, -2.69, -3.90, -5.62]
```

The full answers, with the queries behind them and the robustness checks, are in [Analysis](docs/analysis.md).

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

```mermaid
flowchart LR
    raw["Raw files<br/>SEC filings, tickers,<br/>Stooq prices"]
    staging["staging<br/>all-text tables"]
    typed["clean<br/>typed tables,<br/>dictionary, tag map"]
    facts["clean<br/>deduplicated facts,<br/>quarterly financials"]
    signals["clean<br/>ticker bridge, returns,<br/>derived metrics, flags"]
    checked["clean<br/>rules, failures,<br/>reconciliation"]
    reporting["reporting<br/>3 published views,<br/>data dictionary"]
    analysis["analysis<br/>research questions,<br/>robustness checks"]
    exports["exports/<br/>CSV files"]
    supabase["Supabase<br/>published tables"]

    raw -->|01 load| staging
    staging -->|02 discover| staging
    staging -->|03 structure| typed
    typed -->|04 clean| facts
    facts -->|05 improve| signals
    signals -->|06 validate| checked
    checked -->|07 publish| reporting
    reporting -->|07 publish| exports
    reporting -->|publish_supabase.sh| supabase
    reporting -->|08 analyze| analysis
```

| # | Script | Stage | Time |
|---|---|---|---|
| 0 | `sql/00_setup.sql` | Schemas, audit log and rejects table | Under 1 s |
| 1 | `sql/01_load.sql` | Load raw files into all-text staging tables | About 3 min |
| 2 | `sql/02_discover.sql` | Profile the raw data before cleaning | About 2 min |
| 3 | `sql/03_structure.sql` | Typed tables, metric dictionary and tag map | About 4.5 min |
| 4 | `sql/04_clean.sql` | Deduplicate, pivot and flag outliers | About 1 min |
| 5 | `sql/05_improve.sql` | Ticker bridge, returns, derived metrics and quality flags | About 20 s |
| 6 | `sql/06_validate.sql` | Validation rules, failure flags, coverage and reconciliation | About 2 s |
| 7 | `sql/07_publish.sql` | Published views, data dictionary, read-only `analyst` role, CSV exports and the `published` copies | About 4 s |
| 8 | `sql/08_analyze.sql` | Table-returning functions, one view per research question, and robustness checks (event study, placebo, clustered and within-group estimates) | About 25 s |
| | `scripts/publish_supabase.sh` | Optional: copy the `published` schema to Supabase and check its row counts | Depends on the connection |

Rows that fail a check go to a rejects table with a reason; nothing is silently dropped.

## Outputs

| Output | Where | Contents |
|---|---|---|
| `company_financials` | `reporting` view | One row per company and quarter end: the 15 metrics as latest reported, margins, growth, ratios and validation flags |
| `filing_returns` | `reporting` view | One row per filing: 20- and 60-day returns and excess returns over SPY, industry, quality flags and the quarter's metrics as originally filed |
| `data_quality_report` | `reporting` view | Completeness, validity, consistency and match rate by industry and filing quarter |
| `data_dictionary` | `reporting` table | Type, unit and description of every column of the three views |
| `financials_for`, `returns_for` | `reporting` functions | The two main views filtered by industry and year |
| `rq1_margins` … `rq4_top_custom_tags`, `event_study`, `robust_differences`, `out_of_sample` | `analysis` views | The queries behind each answer and robustness check in [Analysis](docs/analysis.md) |
| CSV files | `exports/` | The three views and the dictionary, regenerated by `07_publish.sql` |
| Hosted copy | Supabase, `published` schema | The same four outputs as tables |

The `analyst` role can read `reporting` and `analysis` but not `staging` or `clean`. Validation results, rejects and every stage's row counts stay in the `clean` schema (`validation_rules`, `validation_failures`, `rejects`, `audit_log` and `reconciliation`).

## Repository layout

```
filing-signals/
├── docs/       proposal, build plan, discovery findings, benchmarks, analysis
├── scripts/    download.py: downloads and unzips the source data
│               publish_supabase.sh: copies the published tables to Supabase
├── sql/        numbered pipeline scripts
│   └── fixture/    build_fixture.sql: builds the test fixture from the full data
├── fixtures/   a small copy of the source files for continuous integration
├── .github/    workflow that runs the pipeline on the fixture
├── data/       raw source files (local only, git-ignored)
└── exports/    CSV exports of the published outputs (generated, git-ignored)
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

`00_setup.sql` creates the `staging`, `clean` and `reporting` schemas and the `clean.audit_log` and `clean.rejects` tables. It is safe to run more than once. `07_publish.sql` and `08_analyze.sql` add the `published` and `analysis` schemas.

Then run the remaining scripts in numbered order. Every script stops at the first error:

```bash
psql -d filing_signals -f sql/01_load.sql
psql -d filing_signals -f sql/02_discover.sql
psql -d filing_signals -f sql/03_structure.sql
psql -d filing_signals -f sql/04_clean.sql
psql -d filing_signals -f sql/05_improve.sql
psql -d filing_signals -f sql/06_validate.sql
psql -d filing_signals -f sql/07_publish.sql
psql -P pager=off -d filing_signals -f sql/08_analyze.sql
```

A full build takes about 11 minutes, as in the Pipeline table. One recorded clean rebuild took 22 minutes, but a second fresh load ran `01_load.sql` and `02_discover.sql` at their usual speed, so the extra time came from conditions on the machine during that run rather than from the scripts (see [Benchmarks](docs/benchmarks.md#clean-rebuild)). `02_discover.sql` only reads and prints, so it can be skipped. To rebuild everything from scratch, run `dropdb filing_signals` and repeat this step; a clean rebuild reproduces every published output exactly.

Each script can be re-run on its own, but its drops cascade to the later scripts' views that read its tables, so re-run the later scripts after it. In particular, `06_validate.sql` must follow `05_improve.sql`, which rebuilds the filing flags that validation fills in.

`07_publish.sql` writes the published outputs to `exports/` as CSV (`company_financials.csv`, `filing_returns.csv`, `data_quality_report.csv` and `data_dictionary.csv`). The folder is not committed; running the script regenerates it.

### 4. Publish to Supabase (optional)

`07_publish.sql` also copies the published outputs into tables in a `published` schema, about 35 MB. To host them on Supabase, create a project, copy its **Session pooler** connection string without the password, and run:

```bash
export SUPABASE_DB_URL='postgresql://postgres.<project-ref>@<pooler-host>:5432/postgres'
bash scripts/publish_supabase.sh
```

The password is asked for at a hidden prompt (or read from `~/.pgpass`), so it never appears in a command or a file. The script replaces the earlier copy in one transaction, revokes access for Supabase's API roles, and checks that every table has the same row count as the local copy. The `published` schema isn't `public`, so Supabase's Data API doesn't expose it.

### 5. Continuous integration

Every push to `main` and every pull request runs the whole pipeline, `00_setup.sql` to `08_analyze.sql`, on PostgreSQL 17 in GitHub Actions. It uses `fixtures/raw/`, a 6 MB copy of the source files in the same layout as `data/raw/`, and fails if any script errors, any stage's row counts don't reconcile, or the event study stops reproducing the 60-day returns. The run takes a few seconds.

The fixture holds the real SEC filings and tickers of 25 companies, chosen by fixed rules to cover every path through the pipeline: priced tickers in each industry, filers with no ticker or no prices, a SPAC, an amended filing, a validation failure and a filer with no industry code. Each filing keeps its consolidated facts for the mapped tags, plus small fixed samples of other facts and segment rows. Prices are synthetic random walks on the real trading calendar, with one planted gap and one planted jump, so the fixture republishes no market data. To rebuild it from the full database:

```bash
psql -d filing_signals -f sql/fixture/build_fixture.sql
```

## Documentation

| Document | Contents |
|---|---|
| [Proposal](docs/proposal.md) | Objective, datasets, methodology, risks and deliverables |
| [Build plan](docs/plan.md) | Phase-by-phase checklist and corrections to the proposal |
| [Discovery](docs/discovery.md) | What profiling the raw data revealed, and the decisions it led to |
| [Benchmarks](docs/benchmarks.md) | Load and query timings, and what made them faster |
| [Analysis](docs/analysis.md) | Answers to the four research questions, with the queries behind them and their limitations |
