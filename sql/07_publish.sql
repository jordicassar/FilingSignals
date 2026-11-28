-- 07_publish.sql: publish the outputs in the reporting schema: company financials, filing returns
-- and the data quality report, with a data dictionary, read-only access and CSV exports.
-- Reads the clean tables built by 03_structure.sql through 06_validate.sql.
-- Run from the repo root: psql -d filing_signals -f sql/07_publish.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's views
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
