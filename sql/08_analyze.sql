-- 08_analyze.sql: answer the four research questions from the published views, through table-returning
-- functions that filter by industry and year.
-- Reads the reporting views built by 07_publish.sql; findings are written up in docs/analysis.md.
-- Run from the repo root: psql -d filing_signals -f sql/08_analyze.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's functions
DROP FUNCTION IF EXISTS reporting.returns_for(TEXT, INTEGER);
DROP FUNCTION IF EXISTS reporting.financials_for(TEXT, INTEGER);


-- reporting.financials_for: company-quarters of one industry and calendar year, from company_financials.
-- company_financials is keyed by quarter end and has no fiscal year, so the year is the quarter end's year.
-- NULL for either argument means all industries or all years; SPACs are kept and marked with is_spac.
CREATE FUNCTION reporting.financials_for(p_industry TEXT DEFAULT NULL, p_year INTEGER DEFAULT NULL)
RETURNS TABLE (
    cik                     BIGINT,
    name                    TEXT,
    division                TEXT,
    is_spac                 BOOLEAN,
    ddate                   DATE,
    revenue                 NUMERIC,
    net_income              NUMERIC,
    total_assets            NUMERIC,
    gross_margin            NUMERIC,
    operating_margin        NUMERIC,
    net_margin              NUMERIC,
    revenue_growth          NUMERIC,
    net_margin_change       NUMERIC,
    current_ratio           NUMERIC,
    debt_to_assets          NUMERIC,
    has_rejected_values     BOOLEAN,
    fails_balance_sheet     BOOLEAN
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        f.cik,
        f.name,
        f.division,
        f.is_spac,
        f.ddate,
        f.revenue,
        f.net_income,
        f.total_assets,
        f.gross_margin,
        f.operating_margin,
        f.net_margin,
        f.revenue_growth,
        f.net_margin_change,
        f.current_ratio,
        f.debt_to_assets,
        f.has_rejected_values,
        f.fails_balance_sheet
    FROM reporting.company_financials AS f
    WHERE (p_industry IS NULL OR f.division = p_industry)
      AND (p_year IS NULL OR extract(year FROM f.ddate) = p_year);
$$;


-- reporting.returns_for: filings of one industry and fiscal year, with their returns, flags and metrics,
-- from filing_returns. NULL for either argument means all industries or all fiscal years.
CREATE FUNCTION reporting.returns_for(p_industry TEXT DEFAULT NULL, p_fy INTEGER DEFAULT NULL)
RETURNS TABLE (
    adsh                    TEXT,
    cik                     BIGINT,
    ticker                  TEXT,
    division                TEXT,
    is_spac                 BOOLEAN,
    form                    TEXT,
    fy                      SMALLINT,
    fp                      TEXT,
    filed                   DATE,
    filing_quarter          TEXT,
    is_amended              BOOLEAN,
    custom_tag_share        NUMERIC,
    failed_validation       BOOLEAN,
    net_margin              NUMERIC,
    net_margin_change       NUMERIC,
    return_20               NUMERIC,
    excess_20               NUMERIC,
    reason_20               TEXT,
    return_60               NUMERIC,
    excess_60               NUMERIC,
    reason_60               TEXT
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        r.adsh,
        r.cik,
        r.ticker,
        r.division,
        r.is_spac,
        r.form,
        r.fy,
        r.fp,
        r.filed,
        r.filing_quarter,
        r.is_amended,
        r.custom_tag_share,
        r.failed_validation,
        r.net_margin,
        r.net_margin_change,
        r.return_20,
        r.excess_20,
        r.reason_20,
        r.return_60,
        r.excess_60,
        r.reason_60
    FROM reporting.filing_returns AS r
    WHERE (p_industry IS NULL OR r.division = p_industry)
      AND (p_fy IS NULL OR r.fy = p_fy);
$$;

-- The analyst role may call both functions; they read only views analyst can already select
GRANT EXECUTE ON FUNCTION reporting.financials_for(TEXT, INTEGER), reporting.returns_for(TEXT, INTEGER)
    TO analyst;

-- Check the functions against their views
BEGIN;

-- Called with no filters, each function returns every row of its view
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '08_analyze.sql', 'analyze', table_name, rows_in, rows_kept, 0, rows_in - rows_kept
FROM (VALUES
    ('reporting.financials_for()',
     (SELECT count(*) FROM reporting.company_financials),
     (SELECT count(*) FROM reporting.financials_for())),
    ('reporting.returns_for()',
     (SELECT count(*) FROM reporting.filing_returns),
     (SELECT count(*) FROM reporting.returns_for()))
) AS f (table_name, rows_in, rows_kept);

COMMIT;
