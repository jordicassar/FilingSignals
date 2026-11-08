# filing-signals

BIS 379 (Data Wrangling) semester project. The approved proposal is the spec for this repo:

- [docs/proposal.pdf](docs/proposal.pdf): the submitted original
- [docs/proposal.md](docs/proposal.md): text version; read this before planning or writing any stage

Follow the proposal for scope, methodology order, table names, metrics, validation checks and deliverables. If a task would depart from it, say so and ask before doing it rather than quietly diverging.

## Ground rules from the proposal

- PostgreSQL. Every transformation is a table expression: derived table, CTE, view, or a SQL function that `RETURNS TABLE`.
- Python only downloads and unzips source files (`scripts/download.py`). No pandas cleaning or analysis.
- Numbered SQL scripts in `sql/`, run in order, one per stage: load, discover, structure, clean, improve, validate, publish, analyze.
- Staging tables are kept separate from clean tables; published outputs live in a separate reporting schema.
- Failing rows go to a rejects table with a reason; nothing is silently dropped. Every stage logs row counts to the audit table.
- Each load runs inside a transaction.
- Returns are measured from `sub.filed`, never the period end. The return analysis uses originally filed values.
- Scope is fixed: 2023 Q1–2024 Q4, the 15 metrics in the dictionary, 20- and 60-day return windows.
- Never `SELECT *` against raw tables.

## Known corrections to the proposal

Review notes from Nov 2, 2026. Apply these when building, and fold them into the proposal text if it is revised.

- CIK is stored as an integer without leading zeros in both `sub.txt` and the ticker JSON. Use `BIGINT` with a range check, or `LPAD` to 10 digits before a regex check.
- Filter `num` to `segments IS NULL AND coreg IS NULL` to get consolidated company totals.
- 10-Ks report the full year (`qtrs = 4`), not Q4. Derive Q4 as FY minus nine months (`qtrs = 3`), or compare same quarter year over year.
- Price data must extend into 2025 so late-2024 filings get a full 60-trading-day window.
- Use `sub.prevrpt` for the amendment flag, and account for later filings having less time to be amended.
- CHECK constraints cannot reference other tables. The dictionary-driven sign rule and the no-look-ahead rule must be validation queries or triggers that route failures to rejects.
- Forms outside 10-K/10-Q/10-K/A/10-Q/A (20-F, 40-F, 10-KT, …) are out of scope: filter and count them in the audit table rather than sending them to rejects.
- SIC 6770 (blank-check companies / SPACs) distorts finance-division margins: exclude or report separately. Handle filers with no SIC.
- Supabase: copy materialized tables, not views, and only published outputs (free tier is 500 MB). Keep them out of the API-exposed `public` schema or enable row-level security with a read-only policy.

## Edge cases and how to handle them

Special cases that come up in the data or the workflow, and the agreed handling. Items marked *(verify)* are expected from the SEC/Stooq documentation but not yet confirmed against the files; confirm them in `02_discover.sql` and update this list.

### Source files

- **Raw data location:** `data/raw/sec/<quarter>/` (2023q1–2024q4), `data/raw/tickers/`, `data/raw/stooq/`. Each SEC quarter folder holds `sub.txt`, `num.txt`, `pre.txt`, `tag.txt` and a `readme.htm` (documentation only; never loaded).
- **Size:** about 4.5 GB in total; `num.txt` is about 450 MB per quarter. `data/` is gitignored and must never be committed (GitHub rejects files over 100 MB). Don't ask for raw files as chat attachments (the request limit is 32 MB). Read them from disk, sampling a few lines at a time.
- **No Excel or other conversion step:** Excel stops at 1,048,576 rows and silently reformats `yyyymmdd` dates, long numbers and IDs. The `.txt` files are loaded as-is with `\copy`.
- **SEC User-Agent:** the SEC refuses requests without a User-Agent that names the requester. `download.py` reads it from the `SEC_USER_AGENT` environment variable; never hard-code a name or email in the repo.
- **Stooq is a manual download:** the bulk file sits behind a browser page (https://stooq.com/db/h/ → Daily → U.S. → ASCII). It is saved by hand as `data/raw/stooq/d_us_txt.zip`. `download.py` only unzips it, and prints instructions instead of failing if it is missing.
- **Partial downloads:** a quarter counts as present only if all four `.txt` files exist. If a download stops partway, the half-written files must not pass that check: write to a temporary file and rename it when the download completes.

### Loading

- **All-text staging:** every staging column is `TEXT` so a malformed value can never abort a load. Typing and checking happen in `03_structure.sql`, with failures sent to rejects.
- **Dates** in `sub.filed`, `sub.period` and `num.ddate` are `yyyymmdd` text. Convert them with `to_date(x, 'YYYYMMDD')` in structure, not on load.
- **Empty `num.value`** *(verify)*: some facts have no value. Treat them as missing, not zero, and count them in discovery.
- **Quoting (verified Nov 8, 2026, all 8 quarters):** `num`, `pre` and `tag` use standard CSV quoting. A field containing a tab or `"` is wrapped in `"…"` with inner quotes doubled (`""`). `num.segments` can contain embedded tabs (0–31 lines per quarter), and `tag.doc` contains backslashes. Load with `FORMAT csv, DELIMITER E'\t', QUOTE '"'`: CSV format treats backslashes as literal text. Do not use a never-occurring quote character such as `\x01`: it splits fields on embedded tabs and leaves `""` in the loaded text, while row counts can still match. `sub` contains no quotes.
- **Fact uniqueness:** a `num` row is identified by `adsh, tag, version, ddate, qtrs, uom, segments, coreg` *(verify)*. Never deduplicate on fewer columns before the consolidated filter is applied.

### Filings and facts

- **Same fact in several filings:** a later 10-Q repeats prior-period values, and amendments restate them. Keep two versions: the latest filing (for `company_financials`) and the original filing (for returns).
- **Fiscal calendars:** use `sub.fy`, `sub.fp` and `num.ddate`, never the quarter folder the file came from. A filing in `2023q1` can report fiscal 2022.
- **Units:** keep only the unit the dictionary expects for each metric (`USD`, or `USD/shares` for EPS). Count other currencies and units; don't convert them.
- **Banks and insurers** have no gross profit or current assets by design. Report these as structurally missing, not as data-quality failures.

### Companies, tickers and prices

- **No ticker** (delisted, acquired, bankrupt): count these filers at each join and compare them with matched filers to size the survivorship bias. Never drop them silently.
- **Several tickers per CIK** (share classes): pick one primary ticker by average trading volume.
- **Ticker formats** *(verify)*: Stooq symbols carry a `.US` suffix and may write share classes differently from the SEC file (for example `BRK-B` vs `BRK.B`). Normalize both sides before joining, and report the match rate.
- **Weekend or holiday filings:** the return window starts on the first trading day strictly after `sub.filed`.
- **Tickers with too little history** to fill a 20- or 60-day window: the return is NULL and counted, never computed over a shorter window.
- **SPY** is the market benchmark. Confirm in discovery that it covers the whole window.

### Workflow

- **Who writes the code:** the user writes `scripts/` and `sql/` themselves. Claude explains the requirements, gives small snippets when asked, and reviews. It does not write those files unprompted.
- **Git:** one PR at a time for changes to the same files. Start each branch from an up-to-date `main`. After merging on GitHub, run `git switch main && git pull` locally.
