-- 07_publish.sql: publish the outputs in the reporting schema: company financials, filing returns
-- and the data quality report, with a data dictionary, read-only access and CSV exports.
-- Reads the clean tables built by 03_structure.sql through 06_validate.sql.
-- Run from the repo root: psql -d filing_signals -f sql/07_publish.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's views and tables
DROP TABLE IF EXISTS published.data_dictionary;
DROP TABLE IF EXISTS published.data_quality_report;
DROP TABLE IF EXISTS published.filing_returns;
DROP TABLE IF EXISTS published.company_financials;
DROP TABLE IF EXISTS reporting.data_dictionary;
DROP VIEW IF EXISTS reporting.data_quality_report;
DROP VIEW IF EXISTS reporting.filing_returns;
DROP VIEW IF EXISTS reporting.company_financials;


-- reporting.company_financials: one row per company and quarter end, using the latest values.
-- Values rejected by the sign rule are published as NULL; the formula-check flags sit beside them.
CREATE VIEW reporting.company_financials AS
WITH company AS (
    SELECT cik, name, division, is_spac
    FROM (
        SELECT
            s.cik,
            s.name,
            d.division,
            d.is_spac,
            ROW_NUMBER() OVER (PARTITION BY s.cik ORDER BY s.filed DESC, s.adsh DESC) AS rn
        FROM clean.sub AS s
        JOIN clean.filing_divisions AS d ON d.adsh = s.adsh
    ) AS ranked
    WHERE rn = 1
),
rejected AS (
    SELECT
        (raw_row ->> 'cik')::bigint AS cik,
        (raw_row ->> 'ddate')::date AS ddate,
        array_agg(raw_row ->> 'metric') AS metrics
    FROM clean.rejects
    WHERE stage = 'validate' AND source_table = 'clean.quarters_latest'
    GROUP BY 1, 2
)
SELECT
    f.cik,
    c.name,
    c.division,
    c.is_spac,
    f.ddate,
    CASE WHEN 'revenue' = ANY (r.metrics) THEN NULL ELSE f.revenue END                 AS revenue,
    CASE WHEN 'cost_of_revenue' = ANY (r.metrics) THEN NULL ELSE f.cost_of_revenue END AS cost_of_revenue,
    f.gross_profit,
    f.operating_income,
    f.net_income,
    f.eps_diluted,
    CASE WHEN 'total_assets' = ANY (r.metrics) THEN NULL ELSE f.total_assets END       AS total_assets,
    CASE WHEN 'current_assets' = ANY (r.metrics) THEN NULL ELSE f.current_assets END   AS current_assets,
    f.total_liabilities,
    f.current_liabilities,
    f.stockholders_equity,
    CASE WHEN 'liabilities_and_equity' = ANY (r.metrics) THEN NULL
         ELSE f.liabilities_and_equity END AS liabilities_and_equity,
    CASE WHEN 'cash' = ANY (r.metrics) THEN NULL ELSE f.cash END                       AS cash,
    f.operating_cash_flow,
    CASE WHEN 'capex' = ANY (r.metrics) THEN NULL ELSE f.capex END                     AS capex,
    m.gross_margin,
    m.operating_margin,
    m.net_margin,
    m.revenue_growth,
    m.net_margin_change,
    m.current_ratio,
    m.debt_to_assets,
    r.cik IS NOT NULL AS has_rejected_values,
    EXISTS (
        SELECT 1 FROM clean.validation_failures AS v
        WHERE v.rule_id = 'R07' AND v.version = 'latest' AND v.cik = f.cik AND v.ddate = f.ddate
    ) AS fails_balance_sheet,
    EXISTS (
        SELECT 1 FROM clean.validation_failures AS v
        WHERE v.rule_id = 'R08' AND v.version = 'latest' AND v.cik = f.cik AND v.ddate = f.ddate
    ) AS fails_gross_profit
FROM clean.financials_latest AS f
JOIN company AS c ON c.cik = f.cik
LEFT JOIN clean.derived_latest AS m ON m.cik = f.cik AND m.ddate = f.ddate
LEFT JOIN rejected AS r ON r.cik = f.cik AND r.ddate = f.ddate;


-- reporting.filing_returns: one row per filing, with its 20- and 60-day returns, division, quality flags
-- and the originally filed metrics of its own quarter
CREATE VIEW reporting.filing_returns AS
SELECT
    v.adsh,
    v.cik,
    s.name,
    v.ticker,
    v.form,
    v.fy,
    v.fp,
    v.period,
    v.filed,
    v.filing_quarter,
    v.division,
    v.is_spac,
    v.is_amended,
    v.days_to_data_end,
    v.custom_tag_share,
    v.failed_validation,
    v.start_date,
    v.return_20,
    v.spy_return_20,
    v.excess_20,
    v.reason_20,
    v.return_60,
    v.spy_return_60,
    v.excess_60,
    v.reason_60,
    v.gross_margin,
    v.operating_margin,
    v.net_margin,
    v.revenue_growth,
    v.net_margin_change,
    v.current_ratio,
    v.debt_to_assets
FROM clean.v_filings AS v
JOIN clean.sub AS s ON s.adsh = v.adsh;


-- reporting.data_quality_report: completeness, validity, consistency and match rate per industry and
-- filing quarter, from each filing's own quarter as originally filed. SPACs are reported as their own group.
CREATE VIEW reporting.data_quality_report AS
WITH filings AS (
    SELECT
        s.adsh,
        s.source_quarter AS filing_quarter,
        CASE WHEN d.is_spac THEN 'Blank checks (SPACs)' ELSE d.division END AS industry,
        f.cik IS NOT NULL AS has_metrics,
        (
            (f.revenue IS NOT NULL)::int + (f.cost_of_revenue IS NOT NULL)::int
            + (f.gross_profit IS NOT NULL)::int + (f.operating_income IS NOT NULL)::int
            + (f.net_income IS NOT NULL)::int + (f.eps_diluted IS NOT NULL)::int
            + (f.total_assets IS NOT NULL)::int + (f.current_assets IS NOT NULL)::int
            + (f.total_liabilities IS NOT NULL)::int + (f.current_liabilities IS NOT NULL)::int
            + (f.stockholders_equity IS NOT NULL)::int + (f.liabilities_and_equity IS NOT NULL)::int
            + (f.cash IS NOT NULL)::int + (f.operating_cash_flow IS NOT NULL)::int
            + (f.capex IS NOT NULL)::int
        ) AS metrics_present,
        EXISTS (
            SELECT 1 FROM clean.rejects AS r
            WHERE r.stage = 'validate' AND r.source_table = 'clean.quarters_original'
              AND (r.raw_row ->> 'cik')::bigint = s.cik AND (r.raw_row ->> 'ddate')::date = s.period
        ) AS fails_sign_rule,
        (f.total_assets IS NOT NULL AND f.liabilities_and_equity IS NOT NULL)
            OR (f.revenue IS NOT NULL AND f.cost_of_revenue IS NOT NULL AND f.gross_profit IS NOT NULL)
            AS formula_checked,
        EXISTS (
            SELECT 1 FROM clean.validation_failures AS v
            WHERE v.version = 'original' AND v.cik = s.cik AND v.ddate = s.period
        ) AS fails_formula,
        r.ticker IS NOT NULL AS has_priced_ticker,
        r.reason_20 = 'ok' AS has_return_20
    FROM clean.sub AS s
    JOIN clean.filing_divisions AS d ON d.adsh = s.adsh
    JOIN clean.filing_returns AS r ON r.adsh = s.adsh
    LEFT JOIN clean.financials_original AS f ON f.cik = s.cik AND f.ddate = s.period
)
SELECT
    industry,
    filing_quarter,
    count(*) AS filings,
    round(avg(metrics_present) FILTER (WHERE has_metrics) / 15.0, 4) AS completeness,
    round(avg((NOT fails_sign_rule)::int) FILTER (WHERE has_metrics), 4) AS validity,
    round(avg((NOT fails_formula)::int) FILTER (WHERE formula_checked), 4) AS consistency,
    round(avg(has_priced_ticker::int), 4) AS match_rate,
    round(avg(has_return_20::int), 4) AS return_20_rate
FROM filings
GROUP BY industry, filing_quarter;


-- Log each published view's rows against its source
BEGIN;

-- Company-quarters in = one published row per company-quarter
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '07_publish.sql',
    'publish',
    'reporting.company_financials',
    (SELECT count(*) FROM clean.financials_latest),
    (SELECT count(*) FROM reporting.company_financials),
    0,
    (SELECT count(*) FROM clean.financials_latest) - (SELECT count(*) FROM reporting.company_financials);

-- Filings in = one published row per filing
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '07_publish.sql',
    'publish',
    'reporting.filing_returns',
    (SELECT count(*) FROM clean.sub),
    (SELECT count(*) FROM reporting.filing_returns),
    0,
    (SELECT count(*) FROM clean.sub) - (SELECT count(*) FROM reporting.filing_returns);

-- Filings in = filings counted across the report's industry-quarter rows
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '07_publish.sql',
    'publish',
    'reporting.data_quality_report',
    (SELECT count(*) FROM clean.sub),
    (SELECT sum(filings) FROM reporting.data_quality_report),
    0,
    (SELECT count(*) FROM clean.sub) - (SELECT sum(filings) FROM reporting.data_quality_report);

COMMIT;


-- reporting.data_dictionary: one row per column of each published view. Names, order and types come from
-- information_schema, so they always match the views; only the unit and description are written here.
CREATE TABLE reporting.data_dictionary (
    view_name       TEXT COLLATE "C"    NOT NULL,
    column_name     TEXT COLLATE "C"    NOT NULL,
    position        SMALLINT            NOT NULL,
    data_type       TEXT                NOT NULL,
    unit            TEXT                NULL,
    description     TEXT                NULL,
    PRIMARY KEY (view_name, column_name)
);

-- Describe every published column
BEGIN;

-- A description for view '*' applies to that column in every view; a view's own description wins
INSERT INTO reporting.data_dictionary (view_name, column_name, position, data_type, unit, description)
SELECT view_name, column_name, position, data_type, unit, description
FROM (
    SELECT
        c.table_name AS view_name,
        c.column_name,
        c.ordinal_position AS position,
        c.data_type,
        d.unit,
        d.description,
        ROW_NUMBER() OVER (
            PARTITION BY c.table_name, c.column_name
            ORDER BY (d.view_name = '*')
        ) AS rn
    FROM information_schema.columns AS c
    LEFT JOIN (VALUES
        ('*', 'cik', 'id', 'SEC Central Index Key of the company'),
        ('*', 'name', 'text', 'Company name, from its latest filing'),
        ('*', 'division', 'text',
            'SIC division of the company: from its latest filing in company_financials, '
            || 'from the filing''s own SIC code in filing_returns; "Unclassified" when there is no SIC code'),
        ('*', 'is_spac', 'boolean', 'SIC 6770, a blank-check company (SPAC); its division stays finance'),
        ('*', 'filing_quarter', 'text', 'SEC quarter in which the filing was made, for example 2023q1'),
        ('*', 'gross_margin', 'ratio',
            'Gross profit / revenue; NULL when revenue is missing or not positive'),
        ('*', 'operating_margin', 'ratio',
            'Operating income / revenue; NULL when revenue is missing or not positive'),
        ('*', 'net_margin', 'ratio', 'Net income / revenue; NULL when revenue is missing or not positive'),
        ('*', 'revenue_growth', 'ratio',
            'Revenue / revenue of the same quarter a year earlier, minus 1; NULL without that quarter'),
        ('*', 'net_margin_change', 'ratio',
            'Net margin minus the net margin of the same quarter a year earlier'),
        ('*', 'current_ratio', 'ratio', 'Current assets / current liabilities'),
        ('*', 'debt_to_assets', 'ratio', 'Total liabilities / total assets'),

        ('company_financials', 'ddate', 'date', 'Quarter end of the values'),
        ('company_financials', 'revenue', 'USD', 'Revenue for the quarter'),
        ('company_financials', 'cost_of_revenue', 'USD', 'Cost of revenue for the quarter'),
        ('company_financials', 'gross_profit', 'USD', 'Gross profit for the quarter'),
        ('company_financials', 'operating_income', 'USD', 'Operating income for the quarter'),
        ('company_financials', 'net_income', 'USD',
            'Net income for the quarter, parent company only where reported'),
        ('company_financials', 'eps_diluted', 'USD per share',
            'Diluted earnings per share; never derived, so a Q4 value appears only where a 10-K reports one'),
        ('company_financials', 'total_assets', 'USD', 'Total assets at the quarter end'),
        ('company_financials', 'current_assets', 'USD', 'Current assets at the quarter end'),
        ('company_financials', 'total_liabilities', 'USD', 'Total liabilities at the quarter end'),
        ('company_financials', 'current_liabilities', 'USD', 'Current liabilities at the quarter end'),
        ('company_financials', 'stockholders_equity', 'USD', 'Stockholders'' equity at the quarter end'),
        ('company_financials', 'liabilities_and_equity', 'USD',
            'Total liabilities and equity at the quarter end'),
        ('company_financials', 'cash', 'USD', 'Cash and cash equivalents at the quarter end'),
        ('company_financials', 'operating_cash_flow', 'USD',
            'Operating cash flow for the quarter; mostly Q1 and Q4, as 10-Qs report cash flow year to date'),
        ('company_financials', 'capex', 'USD',
            'Capital expenditures for the quarter; mostly Q1 and Q4, as above'),
        ('company_financials', 'has_rejected_values', 'boolean',
            'At least one value of this quarter failed the sign rule and is published as NULL'),
        ('company_financials', 'fails_balance_sheet', 'boolean',
            'Total assets differ from liabilities and equity by more than 1% (rule R07)'),
        ('company_financials', 'fails_gross_profit', 'boolean',
            'Gross profit differs from revenue minus cost of revenue by more than 1% of revenue (rule R08)'),

        ('filing_returns', 'adsh', 'id', 'SEC accession number of the filing'),
        ('filing_returns', 'ticker', 'text',
            'Primary ticker of the company; NULL when it has none with prices'),
        ('filing_returns', 'form', 'text', '10-K, 10-Q, 10-K/A or 10-Q/A'),
        ('filing_returns', 'fy', 'year', 'Fiscal year the filing reports'),
        ('filing_returns', 'fp', 'text', 'Fiscal period the filing reports: FY, Q1, Q2 or Q3'),
        ('filing_returns', 'period', 'date', 'Balance-sheet date of the filing (period end)'),
        ('filing_returns', 'filed', 'date',
            'Date the filing was accepted by the SEC; returns are measured from here'),
        ('filing_returns', 'is_amended', 'boolean', 'The filing was later amended (sub.prevrpt)'),
        ('filing_returns', 'days_to_data_end', 'days',
            'Days from filing to the last filing in the data: less time means less chance to be amended'),
        ('filing_returns', 'custom_tag_share', 'share',
            'Share of the filing''s consolidated facts that use a company-defined (custom) tag'),
        ('filing_returns', 'failed_validation', 'boolean',
            'The filing''s own quarter failed a sign or formula check; NULL when it has no metrics'),
        ('filing_returns', 'start_date', 'date', 'First trading day strictly after the filing date'),
        ('filing_returns', 'return_20', 'ratio',
            'Stock return over the next 20 trading days; NULL with reason_20'),
        ('filing_returns', 'spy_return_20', 'ratio', 'SPY return over the same 20 trading days'),
        ('filing_returns', 'excess_20', 'ratio', 'return_20 minus spy_return_20'),
        ('filing_returns', 'reason_20', 'text',
            'ok, or why return_20 is NULL: no_ticker, no_start, short_history, gap or outlier'),
        ('filing_returns', 'return_60', 'ratio',
            'Stock return over the next 60 trading days; NULL with reason_60'),
        ('filing_returns', 'spy_return_60', 'ratio', 'SPY return over the same 60 trading days'),
        ('filing_returns', 'excess_60', 'ratio', 'return_60 minus spy_return_60'),
        ('filing_returns', 'reason_60', 'text', 'ok, or why return_60 is NULL, as for reason_20'),

        ('data_quality_report', 'industry', 'text',
            'SIC division of the filings, with SPACs as their own group'),
        ('data_quality_report', 'filings', 'count', 'Filings in the industry and quarter'),
        ('data_quality_report', 'completeness', 'share',
            'Average share of the 15 metrics present in the filings'' own quarters, as originally filed'),
        ('data_quality_report', 'validity', 'share',
            'Share of filings whose own quarter has no sign-rule rejects'),
        ('data_quality_report', 'consistency', 'share',
            'Share of checkable filings whose own quarter passes the formula checks (R07, R08)'),
        ('data_quality_report', 'match_rate', 'share', 'Share of filings whose company has a priced ticker'),
        ('data_quality_report', 'return_20_rate', 'share', 'Share of filings with a 20-day return')
    ) AS d (view_name, column_name, unit, description)
        ON d.column_name = c.column_name AND d.view_name IN (c.table_name, '*')
    WHERE c.table_schema = 'reporting' AND c.table_name <> 'data_dictionary'
) AS described
WHERE rn = 1;

-- Published columns in = described + rejected (no description, to be added above)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '07_publish.sql',
    'publish',
    'reporting.data_dictionary',
    (SELECT count(*) FROM information_schema.columns
     WHERE table_schema = 'reporting' AND table_name <> 'data_dictionary'),
    (SELECT count(*) FROM reporting.data_dictionary WHERE description IS NOT NULL),
    (SELECT count(*) FROM reporting.data_dictionary WHERE description IS NULL),
    0;

COMMIT;

-- Gather statistics for the planner
ANALYZE reporting.data_dictionary;


-- analyst: a read-only role that sees the published outputs and nothing else.
-- Views run with their owner's rights, so analyst can read them without any access to clean or staging.
-- Grants are made after the views are created, because re-creating a view removes its grants.

-- Create the role once; roles belong to the server, not the database, so they outlive a rebuild
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'analyst') THEN
        CREATE ROLE analyst NOLOGIN;
    END IF;
END
$$;

-- Read access to reporting only
REVOKE ALL ON SCHEMA staging, clean FROM analyst;
REVOKE ALL ON ALL TABLES IN SCHEMA staging, clean FROM analyst;
GRANT USAGE ON SCHEMA reporting TO analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA reporting TO analyst;

-- Confirm the role's access
BEGIN;

-- Checks in = passed + failed: analyst can read every reporting object, and can't reach staging or clean
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '07_publish.sql',
    'publish',
    'analyst access',
    count(*),
    count(*) FILTER (WHERE passed),
    0,
    count(*) FILTER (WHERE NOT passed)
FROM (
    SELECT has_table_privilege('analyst', c.oid, 'SELECT') AS passed
    FROM pg_class AS c
    JOIN pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname = 'reporting' AND c.relkind IN ('r', 'v')
    UNION ALL
    SELECT has_schema_privilege('analyst', 'reporting', 'USAGE')
    UNION ALL
    SELECT NOT has_schema_privilege('analyst', 'staging', 'USAGE')
    UNION ALL
    SELECT NOT has_schema_privilege('analyst', 'clean', 'USAGE')
) AS checks;

COMMIT;


-- Export each published view and the dictionary to CSV in exports/, ignored by git.
-- Each file's data lines are counted and logged against its view's rows.
\! mkdir -p exports

\copy (SELECT * FROM reporting.company_financials ORDER BY cik, ddate) TO 'exports/company_financials.csv' CSV HEADER
\copy (SELECT * FROM reporting.filing_returns ORDER BY filed, adsh) TO 'exports/filing_returns.csv' CSV HEADER
\copy (SELECT * FROM reporting.data_quality_report ORDER BY industry, filing_quarter) TO 'exports/data_quality_report.csv' CSV HEADER
\copy (SELECT * FROM reporting.data_dictionary ORDER BY view_name, position) TO 'exports/data_dictionary.csv' CSV HEADER

-- Lines in each file, including the header
\set financials_lines `wc -l < exports/company_financials.csv`
\set returns_lines `wc -l < exports/filing_returns.csv`
\set quality_lines `wc -l < exports/data_quality_report.csv`
\set dictionary_lines `wc -l < exports/data_dictionary.csv`

-- Log each export
BEGIN;

-- View rows in = data lines written (file lines minus the header)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '07_publish.sql', 'publish', table_name, rows_in, rows_kept, 0, rows_in - rows_kept
FROM (VALUES
    ('exports/company_financials.csv',
     (SELECT count(*) FROM reporting.company_financials), :financials_lines - 1),
    ('exports/filing_returns.csv',
     (SELECT count(*) FROM reporting.filing_returns), :returns_lines - 1),
    ('exports/data_quality_report.csv',
     (SELECT count(*) FROM reporting.data_quality_report), :quality_lines - 1),
    ('exports/data_dictionary.csv',
     (SELECT count(*) FROM reporting.data_dictionary), :dictionary_lines - 1)
) AS e (table_name, rows_in, rows_kept);

COMMIT;


-- published: materialized copies of the published outputs, for the hosted copy on Supabase.
-- Supabase receives tables, not views, because views can't be copied without the clean tables behind them.
-- The schema isn't public, so Supabase's Data API doesn't expose it. scripts/publish_supabase.sh copies it.
CREATE SCHEMA IF NOT EXISTS published;

-- Copy each published output into a table
BEGIN;

-- One row per company and quarter end
CREATE TABLE published.company_financials AS
SELECT * FROM reporting.company_financials;

-- One row per filing
CREATE TABLE published.filing_returns AS
SELECT * FROM reporting.filing_returns;

-- One row per industry and filing quarter
CREATE TABLE published.data_quality_report AS
SELECT * FROM reporting.data_quality_report;

-- One row per published column
CREATE TABLE published.data_dictionary AS
SELECT * FROM reporting.data_dictionary;

-- Keys, so the copies keep the same one-row-per-key guarantee as their sources
ALTER TABLE published.company_financials ADD PRIMARY KEY (cik, ddate);
ALTER TABLE published.filing_returns ADD PRIMARY KEY (adsh);
ALTER TABLE published.data_quality_report ADD PRIMARY KEY (industry, filing_quarter);
ALTER TABLE published.data_dictionary ADD PRIMARY KEY (view_name, column_name);

-- View rows in = rows copied into each table
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '07_publish.sql', 'publish', table_name, rows_in, rows_kept, 0, rows_in - rows_kept
FROM (VALUES
    ('published.company_financials',
     (SELECT count(*) FROM reporting.company_financials),
     (SELECT count(*) FROM published.company_financials)),
    ('published.filing_returns',
     (SELECT count(*) FROM reporting.filing_returns), (SELECT count(*) FROM published.filing_returns)),
    ('published.data_quality_report',
     (SELECT count(*) FROM reporting.data_quality_report),
     (SELECT count(*) FROM published.data_quality_report)),
    ('published.data_dictionary',
     (SELECT count(*) FROM reporting.data_dictionary), (SELECT count(*) FROM published.data_dictionary))
) AS p (table_name, rows_in, rows_kept);

COMMIT;

-- Gather statistics for the planner
ANALYZE published.company_financials, published.filing_returns, published.data_quality_report,
    published.data_dictionary;
