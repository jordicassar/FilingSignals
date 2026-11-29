-- 08_analyze.sql: answer the four research questions from the published views, through table-returning
-- functions that filter by industry and year.
-- Reads the reporting views built by 07_publish.sql; findings are written up in docs/analysis.md.
-- Run from the repo root: psql -d filing_signals -f sql/08_analyze.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's views and functions
DROP VIEW IF EXISTS analysis.rq4_top_custom_tags;
DROP VIEW IF EXISTS analysis.rq4_custom_share;
DROP VIEW IF EXISTS analysis.rq3_amended_by_quarter;
DROP VIEW IF EXISTS analysis.rq3_quality_returns;
DROP VIEW IF EXISTS analysis.rq2_margin_returns;
DROP VIEW IF EXISTS analysis.rq1_margins;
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


-- analysis: one view per research question. Kept apart from reporting, so the published views and their
-- data dictionary stay exactly the three outputs; analyst can read both.
CREATE SCHEMA IF NOT EXISTS analysis;


-- RQ1: how do profit margins differ across industries, and how did they change from 2023 to 2024?
-- Median margins per industry and year, over company-quarters ending in calendar Q1 to Q3 of each year:
-- 2024's fourth quarters are mostly reported in 10-Ks filed in 2025, after the data ends, so comparing
-- the same three quarters keeps seasonality out of the change. SPACs are left out (they have no revenue).
CREATE VIEW analysis.rq1_margins AS
WITH quarters AS (
    SELECT y.year, f.division, f.gross_margin, f.operating_margin, f.net_margin
    FROM (VALUES (2023), (2024)) AS y (year)
    CROSS JOIN LATERAL reporting.financials_for(NULL, y.year) AS f
    WHERE NOT f.is_spac
      AND extract(quarter FROM f.ddate) <= 3
),
by_year AS (
    SELECT
        division,
        year,
        count(net_margin)                                                       AS quarters_with_margin,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY gross_margin)               AS gross_margin,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY operating_margin)           AS operating_margin,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY net_margin)                 AS net_margin
    FROM quarters
    GROUP BY division, year
)
SELECT
    division,
    max(quarters_with_margin) FILTER (WHERE year = 2023)                        AS quarters_2023,
    max(quarters_with_margin) FILTER (WHERE year = 2024)                        AS quarters_2024,
    round(max(gross_margin) FILTER (WHERE year = 2023)::numeric, 4)             AS gross_margin_2023,
    round(max(gross_margin) FILTER (WHERE year = 2024)::numeric, 4)             AS gross_margin_2024,
    round(max(operating_margin) FILTER (WHERE year = 2023)::numeric, 4)         AS operating_margin_2023,
    round(max(operating_margin) FILTER (WHERE year = 2024)::numeric, 4)         AS operating_margin_2024,
    round(max(net_margin) FILTER (WHERE year = 2023)::numeric, 4)               AS net_margin_2023,
    round(max(net_margin) FILTER (WHERE year = 2024)::numeric, 4)               AS net_margin_2024,
    round((max(net_margin) FILTER (WHERE year = 2024)
         - max(net_margin) FILTER (WHERE year = 2023))::numeric, 4)             AS net_margin_change
FROM by_year
GROUP BY division
HAVING max(quarters_with_margin) > 0;


-- RQ2: do companies whose margins improve outperform other companies in the 60 trading days after filing?
-- Filings with a 60-day return and a year-over-year net margin change, as originally filed, split by
-- whether the margin rose or fell. SPACs are left out. The standard deviation and count give each mean's
-- standard error, so the difference between groups can be tested in the write-up.
CREATE VIEW analysis.rq2_margin_returns AS
SELECT
    CASE WHEN net_margin_change > 0 THEN 'improved' ELSE 'declined or flat' END   AS margin_group,
    count(*)                                                                        AS filings,
    round(avg(excess_60), 4)                                                        AS mean_excess_60,
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY excess_60))::numeric, 4)    AS median_excess_60,
    round(stddev_samp(excess_60), 4)                                                AS sd_excess_60,
    round(avg((excess_60 > 0)::int), 4)                                             AS share_beating_spy,
    round(avg(excess_20), 4)                                                        AS mean_excess_20,
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY excess_20))::numeric, 4)    AS median_excess_20
FROM reporting.returns_for()
WHERE reason_60 = 'ok'
  AND NOT is_spac
  AND net_margin_change IS NOT NULL
GROUP BY 1;


-- RQ3: do filings that fail validation, are later amended, or rely heavily on custom tags show different
-- returns after filing? One row per flag and group, over filings with a 60-day return; SPACs are left out.
-- Custom-tag share is split into quartiles of the same filings (1 = fewest custom tags).
CREATE VIEW analysis.rq3_quality_returns AS
WITH filings AS (
    SELECT
        failed_validation,
        is_amended,
        NTILE(4) OVER (ORDER BY custom_tag_share) AS custom_quartile,
        custom_tag_share,
        excess_60
    FROM reporting.returns_for()
    WHERE reason_60 = 'ok'
      AND NOT is_spac
),
groups AS (
    SELECT 'failed_validation' AS flag, failed_validation::text AS group_value, excess_60
    FROM filings
    WHERE failed_validation IS NOT NULL
    UNION ALL
    SELECT 'amended', is_amended::text, excess_60
    FROM filings
    UNION ALL
    SELECT 'custom_tag_share_quartile', custom_quartile::text, excess_60
    FROM filings
    WHERE custom_tag_share IS NOT NULL
)
SELECT
    flag,
    group_value,
    count(*)                                                                        AS filings,
    round(avg(excess_60), 4)                                                        AS mean_excess_60,
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY excess_60))::numeric, 4)    AS median_excess_60,
    round(stddev_samp(excess_60), 4)                                                AS sd_excess_60,
    round(avg((excess_60 > 0)::int), 4)                                             AS share_beating_spy
FROM groups
GROUP BY flag, group_value;


-- RQ3, amendments: amended and non-amended filings compared within each filing quarter, because later
-- filings had less time to be amended. The last row averages the quarters' differences, weighting each
-- quarter by its amended filings.
CREATE VIEW analysis.rq3_amended_by_quarter AS
WITH by_quarter AS (
    SELECT
        filing_quarter,
        count(*) FILTER (WHERE is_amended)                      AS amended_filings,
        count(*) FILTER (WHERE NOT is_amended)                  AS other_filings,
        avg(excess_60) FILTER (WHERE is_amended)                AS amended_mean,
        avg(excess_60) FILTER (WHERE NOT is_amended)            AS other_mean
    FROM reporting.returns_for()
    WHERE reason_60 = 'ok'
      AND NOT is_spac
    GROUP BY filing_quarter
)
SELECT
    filing_quarter,
    amended_filings,
    other_filings,
    round(amended_mean, 4)                  AS amended_mean_excess_60,
    round(other_mean, 4)                    AS other_mean_excess_60,
    round(amended_mean - other_mean, 4)     AS difference
FROM by_quarter
UNION ALL
SELECT
    'all (weighted)',
    sum(amended_filings),
    sum(other_filings),
    NULL,
    NULL,
    round(sum(amended_filings * (amended_mean - other_mean)) / sum(amended_filings), 4)
FROM by_quarter
WHERE amended_filings > 0;


-- RQ4: which industries rely most on custom tags? Custom-tag share of each filing's consolidated facts,
-- per industry, with SPACs as their own group.
CREATE VIEW analysis.rq4_custom_share AS
SELECT
    CASE WHEN is_spac THEN 'Blank checks (SPACs)' ELSE division END                     AS industry,
    count(custom_tag_share)                                                             AS filings,
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY custom_tag_share))::numeric, 4) AS median_custom_share,
    round(avg(custom_tag_share), 4)                                                     AS mean_custom_share,
    round(avg((custom_tag_share > 0.2)::int), 4)                                        AS share_above_20pct
FROM reporting.returns_for()
WHERE custom_tag_share IS NOT NULL
GROUP BY 1;


-- RQ4: what are the custom tags used for? The 25 custom tags used by the most filers, in consolidated facts,
-- with their most common label. Tag names and labels aren't published, so this one query reads the clean
-- tables instead of a reporting view.
CREATE VIEW analysis.rq4_top_custom_tags AS
SELECT tag, filers, facts, label
FROM (
    SELECT
        n.tag,
        count(DISTINCT s.cik)                                   AS filers,
        count(*)                                                AS facts,
        mode() WITHIN GROUP (ORDER BY t.tlabel)                 AS label,
        ROW_NUMBER() OVER (ORDER BY count(DISTINCT s.cik) DESC, n.tag) AS rank
    FROM clean.num AS n
    JOIN clean.tag AS t ON t.tag = n.tag AND t.version = n.version
    JOIN clean.sub AS s ON s.adsh = n.adsh
    WHERE t.custom
      AND n.segments IS NULL
      AND n.coreg IS NULL
    GROUP BY n.tag
) AS ranked
WHERE rank <= 25;

-- The analyst role can read the answers as well as the published views
GRANT USAGE ON SCHEMA analysis TO analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA analysis TO analyst;

-- Print the answers
SELECT * FROM analysis.rq1_margins ORDER BY net_margin_2024 DESC NULLS LAST;
SELECT * FROM analysis.rq2_margin_returns ORDER BY margin_group DESC;
SELECT * FROM analysis.rq3_quality_returns ORDER BY flag, group_value;
SELECT * FROM analysis.rq3_amended_by_quarter ORDER BY filing_quarter;
SELECT * FROM analysis.rq4_custom_share ORDER BY median_custom_share DESC;
SELECT * FROM analysis.rq4_top_custom_tags ORDER BY filers DESC, tag;
