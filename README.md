# filing-signals

PostgreSQL pipeline that cleans raw SEC XBRL filings, standardizes 15 core financial metrics across thousands of public companies, links them to daily stock prices, and tests whether reported results and filing quality (failed checks, amendments, custom tags) predict post-filing stock returns. 2023–2024.

See [docs/proposal.md](docs/proposal.md) for the full project scope and [docs/plan.md](docs/plan.md) for the build order.

## How to run

### Prerequisites

- Python 3 (standard library only; no packages to install)
- PostgreSQL 17, with `psql` and `createdb` on your `PATH`
- About 7 GB of free disk space for the raw and unzipped source files

### 1. Connect to PostgreSQL

The scripts never hard-code connection details. `psql` and `createdb` read the standard `PGHOST`, `PGPORT` and `PGUSER` environment variables, and use the PostgreSQL defaults (local socket, port 5432, your OS user) when those are unset. If your server runs on a different port, set it before running anything:

```bash
export PGPORT=5434
```

### 2. Download the source data

The SEC rejects requests without a User-Agent that names the requester. Set it to your own name and email; it is read from the environment and never stored in the repo:

```bash
export SEC_USER_AGENT="Your Name you@example.com"
python3 scripts/download.py
```

The script downloads and unzips into `data/raw/` (which git ignores):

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

The remaining scripts in `sql/` run in numbered order, one per stage (load, discover, structure, clean, improve, validate, publish, analyze):

```bash
psql -d filing_signals -f sql/01_load.sql
# … through 08_analyze.sql
```

To rebuild everything from scratch, `dropdb filing_signals` and repeat this step.
