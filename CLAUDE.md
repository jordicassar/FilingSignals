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
