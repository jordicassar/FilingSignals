-- 05_improve.sql: link each company to one primary ticker, compute 20- and 60-day
-- returns after each filing, assign industry divisions, and add derived metrics and quality flags.
-- Reads the clean tables built by 03_structure.sql and 04_clean.sql.
-- Run from the repo root: psql -d filing_signals -f sql/05_improve.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's objects, the view first because it reads the tables
-- CASCADE also drops later scripts' views that read these tables; re-run those scripts afterwards
DROP VIEW IF EXISTS clean.v_filings CASCADE;
DROP TABLE IF EXISTS clean.filing_flags CASCADE;
DROP TABLE IF EXISTS clean.derived_original CASCADE;
DROP TABLE IF EXISTS clean.derived_latest CASCADE;
DROP TABLE IF EXISTS clean.filing_divisions CASCADE;
DROP TABLE IF EXISTS clean.filing_returns CASCADE;
DROP TABLE IF EXISTS clean.ticker_bridge CASCADE;

-- clean.ticker_bridge: one primary ticker per company, the share class with the highest average volume
CREATE TABLE clean.ticker_bridge (
    cik             BIGINT              PRIMARY KEY,
    ticker          TEXT COLLATE "C"    NOT NULL,
    avg_volume      NUMERIC             NOT NULL,
    share_classes   INTEGER             NOT NULL CHECK (share_classes >= 1)
);

-- Pick each company's primary ticker
BEGIN;

-- Rank each company's priced tickers by average volume; keep the highest
INSERT INTO clean.ticker_bridge (cik, ticker, avg_volume, share_classes)
SELECT cik, ticker, avg_volume, share_classes
FROM (
    SELECT
        cik,
        ticker,
        avg_volume,
        ROW_NUMBER() OVER (PARTITION BY cik ORDER BY avg_volume DESC, ticker) AS rn,
        count(*) OVER (PARTITION BY cik) AS share_classes
    FROM (
        SELECT t.cik, t.ticker, avg(p.volume) AS avg_volume
        FROM clean.tickers AS t
        JOIN clean.prices AS p ON p.ticker = t.ticker
        WHERE t.cik IN (SELECT cik FROM clean.sub)
        GROUP BY t.cik, t.ticker
    ) AS volumes
) AS ranked
WHERE rn = 1;

-- Filers in = filers with a ticker + filers without one
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.ticker_bridge (ticker)',
    (SELECT count(DISTINCT cik) FROM clean.sub),
    (SELECT count(DISTINCT cik) FROM clean.tickers WHERE cik IN (SELECT cik FROM clean.sub)),
    0,
    (SELECT count(DISTINCT cik) FROM clean.sub)
        - (SELECT count(DISTINCT cik) FROM clean.tickers WHERE cik IN (SELECT cik FROM clean.sub));

-- Filers with a ticker = bridged + no ticker with prices
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.ticker_bridge',
    (SELECT count(DISTINCT cik) FROM clean.tickers WHERE cik IN (SELECT cik FROM clean.sub)),
    (SELECT count(*) FROM clean.ticker_bridge),
    0,
    (SELECT count(DISTINCT cik) FROM clean.tickers WHERE cik IN (SELECT cik FROM clean.sub))
        - (SELECT count(*) FROM clean.ticker_bridge);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.ticker_bridge;


-- clean.filing_returns: 20- and 60-day returns after each filing, with SPY and excess returns;
-- a NULL return carries the reason it couldn't be computed
CREATE TABLE clean.filing_returns (
    adsh            TEXT COLLATE "C"    PRIMARY KEY,
    cik             BIGINT              NOT NULL,
    ticker          TEXT COLLATE "C"    NULL,
    filed           DATE                NOT NULL,
    start_date      DATE                NULL CHECK (start_date > filed),
    return_20       NUMERIC             NULL,
    spy_return_20   NUMERIC             NULL,
    excess_20       NUMERIC             NULL,
    reason_20       TEXT COLLATE "C"    NOT NULL
        CHECK (reason_20 IN ('ok', 'no_ticker', 'no_start', 'short_history', 'gap', 'outlier')),
    return_60       NUMERIC             NULL,
    spy_return_60   NUMERIC             NULL,
    excess_60       NUMERIC             NULL,
    reason_60       TEXT COLLATE "C"    NOT NULL
        CHECK (reason_60 IN ('ok', 'no_ticker', 'no_start', 'short_history', 'gap', 'outlier'))
);

-- Compute each filing's returns
BEGIN;

-- Returns from the market's first trading day after filing to 20 and 60 of the ticker's trading days later;
-- NULL with a reason where the window can't be filled exactly
INSERT INTO clean.filing_returns (
    adsh, cik, ticker, filed, start_date,
    return_20, spy_return_20, excess_20, reason_20,
    return_60, spy_return_60, excess_60, reason_60
)
WITH days AS (
    SELECT
        ticker,
        date,
        close,
        LEAD(date, 20) OVER w AS date_20,
        LEAD(close, 20) OVER w AS close_20,
        LEAD(date, 60) OVER w AS date_60,
        LEAD(close, 60) OVER w AS close_60
    FROM clean.prices
    WHERE ticker IN (SELECT ticker FROM clean.ticker_bridge) OR ticker = 'SPY'
    WINDOW w AS (PARTITION BY ticker ORDER BY date)
),
spy AS (
    SELECT date, close, date_20, close_20, date_60, close_60
    FROM days
    WHERE ticker = 'SPY'
),
calendar AS (
    -- Each calendar day mapped to the next trading day after it: every SPY date covers the days from the
    -- previous trading day up to the day before it, so a filing's start date is an equality join
    SELECT d::date AS day, t.date AS start_date
    FROM (SELECT date, LAG(date) OVER (ORDER BY date) AS prev_date FROM spy) AS t
    CROSS JOIN LATERAL generate_series(t.prev_date, t.date - 1, interval '1 day') AS d
),
f AS (
    SELECT
        s.adsh,
        s.cik,
        b.ticker,
        s.filed,
        c.start_date
    FROM clean.sub AS s
    LEFT JOIN clean.ticker_bridge AS b ON b.cik = s.cik
    LEFT JOIN calendar AS c ON c.day = s.filed
),
w AS (
    SELECT
        f.adsh,
        f.cik,
        f.ticker,
        f.filed,
        f.start_date,
        d.close,
        d.close_20,
        d.close_60,
        sp.close    AS spy_close,
        sp.close_20 AS spy_close_20,
        sp.close_60 AS spy_close_60,
        CASE
            WHEN f.ticker IS NULL THEN 'no_ticker'
            WHEN d.date IS NULL THEN 'no_start'
            WHEN d.date_20 IS NULL OR sp.date_20 IS NULL THEN 'short_history'
            WHEN d.date_20 <> sp.date_20 THEN 'gap'
            WHEN EXISTS (
                SELECT 1
                FROM clean.outliers AS o
                WHERE o.kind = 'price_move' AND o.entity = f.ticker
                  AND o.date > f.start_date AND o.date <= d.date_20
            ) THEN 'outlier'
            ELSE 'ok'
        END AS reason_20,
        CASE
            WHEN f.ticker IS NULL THEN 'no_ticker'
            WHEN d.date IS NULL THEN 'no_start'
            WHEN d.date_60 IS NULL OR sp.date_60 IS NULL THEN 'short_history'
            WHEN d.date_60 <> sp.date_60 THEN 'gap'
            WHEN EXISTS (
                SELECT 1
                FROM clean.outliers AS o
                WHERE o.kind = 'price_move' AND o.entity = f.ticker
                  AND o.date > f.start_date AND o.date <= d.date_60
            ) THEN 'outlier'
            ELSE 'ok'
        END AS reason_60
    FROM f
    LEFT JOIN days AS d ON d.ticker = f.ticker AND d.date = f.start_date
    LEFT JOIN spy AS sp ON sp.date = f.start_date
)
SELECT
    adsh,
    cik,
    ticker,
    filed,
    start_date,
    CASE WHEN reason_20 = 'ok' THEN close_20 / close - 1 END,
    CASE WHEN reason_20 = 'ok' THEN spy_close_20 / spy_close - 1 END,
    CASE WHEN reason_20 = 'ok' THEN close_20 / close - spy_close_20 / spy_close END,
    reason_20,
    CASE WHEN reason_60 = 'ok' THEN close_60 / close - 1 END,
    CASE WHEN reason_60 = 'ok' THEN spy_close_60 / spy_close - 1 END,
    CASE WHEN reason_60 = 'ok' THEN close_60 / close - spy_close_60 / spy_close END,
    reason_60
FROM w;

-- Filings in = 20-day returns computed + NULL returns (no ticker, no start, short history, gap, outlier)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.filing_returns (20-day)',
    (SELECT count(*) FROM clean.sub),
    (SELECT count(*) FROM clean.filing_returns WHERE reason_20 = 'ok'),
    0,
    (SELECT count(*) FROM clean.sub)
        - (SELECT count(*) FROM clean.filing_returns WHERE reason_20 = 'ok');

-- Filings in = 60-day returns computed + NULL returns (no ticker, no start, short history, gap, outlier)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.filing_returns (60-day)',
    (SELECT count(*) FROM clean.sub),
    (SELECT count(*) FROM clean.filing_returns WHERE reason_60 = 'ok'),
    0,
    (SELECT count(*) FROM clean.sub)
        - (SELECT count(*) FROM clean.filing_returns WHERE reason_60 = 'ok');

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.filing_returns;


-- clean.filing_divisions: each filing's industry division from its own SIC code, with SPACs flagged
CREATE TABLE clean.filing_divisions (
    adsh            TEXT COLLATE "C"    PRIMARY KEY,
    cik             BIGINT              NOT NULL,
    sic             SMALLINT            NULL,
    division        TEXT COLLATE "C"    NOT NULL,
    is_spac         BOOLEAN             NOT NULL
);

-- Assign each filing's division
BEGIN;

-- Each filing's own SIC, not one code per company; no SIC is "Unclassified", SIC 6770 is a SPAC
INSERT INTO clean.filing_divisions (adsh, cik, sic, division, is_spac)
SELECT
    s.adsh,
    s.cik,
    s.sic,
    COALESCE(d.division, 'Unclassified'),
    COALESCE(s.sic = 6770, false)
FROM clean.sub AS s
LEFT JOIN clean.sic_division AS d ON s.sic BETWEEN d.sic_from AND d.sic_to;

-- Filings in = one division row per filing
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.filing_divisions',
    (SELECT count(*) FROM clean.sub),
    (SELECT count(*) FROM clean.filing_divisions),
    0,
    0;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.filing_divisions;


-- clean.derived_latest: margins, year-over-year changes and balance-sheet ratios per company-quarter
CREATE TABLE clean.derived_latest (
    cik                     BIGINT              NOT NULL,
    ddate                   DATE                NOT NULL,
    gross_margin            NUMERIC             NULL,
    operating_margin        NUMERIC             NULL,
    net_margin              NUMERIC             NULL,
    revenue_growth          NUMERIC             NULL,
    net_margin_change       NUMERIC             NULL,
    current_ratio           NUMERIC             NULL,
    debt_to_assets          NUMERIC             NULL,
    PRIMARY KEY (cik, ddate)
);

-- Derive margins, year-over-year changes and ratios
BEGIN;

-- Year over year: the same quarter-end month one year earlier, checked to be 357-371 days back
INSERT INTO clean.derived_latest (
    cik, ddate,
    gross_margin, operating_margin, net_margin,
    revenue_growth, net_margin_change,
    current_ratio, debt_to_assets
)
SELECT
    cik,
    ddate,
    gross_margin,
    operating_margin,
    net_margin,
    CASE WHEN ddate - prev_ddate BETWEEN 357 AND 371 AND prev_revenue > 0
         THEN revenue / prev_revenue - 1 END,
    CASE WHEN ddate - prev_ddate BETWEEN 357 AND 371
         THEN net_margin - prev_net_margin END,
    current_ratio,
    debt_to_assets
FROM (
    SELECT
        cik,
        ddate,
        revenue,
        gross_margin,
        operating_margin,
        net_margin,
        current_ratio,
        debt_to_assets,
        LAG(ddate)      OVER w AS prev_ddate,
        LAG(revenue)    OVER w AS prev_revenue,
        LAG(net_margin) OVER w AS prev_net_margin
    FROM (
        SELECT
            cik,
            ddate,
            revenue,
            CASE WHEN revenue > 0 THEN gross_profit / revenue END                   AS gross_margin,
            CASE WHEN revenue > 0 THEN operating_income / revenue END               AS operating_margin,
            CASE WHEN revenue > 0 THEN net_income / revenue END                     AS net_margin,
            CASE WHEN current_liabilities > 0 THEN current_assets / current_liabilities END
                                                                                    AS current_ratio,
            CASE WHEN total_assets > 0 THEN total_liabilities / total_assets END    AS debt_to_assets
        FROM clean.financials_latest
    ) AS ratios
    WINDOW w AS (PARTITION BY cik, extract(month FROM ddate + 15) ORDER BY ddate)
) AS lagged;

-- Company-quarters in = one derived row per company-quarter
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.derived_latest',
    (SELECT count(*) FROM clean.financials_latest),
    (SELECT count(*) FROM clean.derived_latest),
    0,
    0;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.derived_latest;


-- clean.derived_original: margins, year-over-year changes and balance-sheet ratios per company-quarter
CREATE TABLE clean.derived_original (
    cik                     BIGINT              NOT NULL,
    ddate                   DATE                NOT NULL,
    gross_margin            NUMERIC             NULL,
    operating_margin        NUMERIC             NULL,
    net_margin              NUMERIC             NULL,
    revenue_growth          NUMERIC             NULL,
    net_margin_change       NUMERIC             NULL,
    current_ratio           NUMERIC             NULL,
    debt_to_assets          NUMERIC             NULL,
    PRIMARY KEY (cik, ddate)
);

-- Derive margins, year-over-year changes and ratios
BEGIN;

-- Year over year: the same quarter-end month one year earlier, checked to be 357-371 days back
INSERT INTO clean.derived_original (
    cik, ddate,
    gross_margin, operating_margin, net_margin,
    revenue_growth, net_margin_change,
    current_ratio, debt_to_assets
)
SELECT
    cik,
    ddate,
    gross_margin,
    operating_margin,
    net_margin,
    CASE WHEN ddate - prev_ddate BETWEEN 357 AND 371 AND prev_revenue > 0
         THEN revenue / prev_revenue - 1 END,
    CASE WHEN ddate - prev_ddate BETWEEN 357 AND 371
         THEN net_margin - prev_net_margin END,
    current_ratio,
    debt_to_assets
FROM (
    SELECT
        cik,
        ddate,
        revenue,
        gross_margin,
        operating_margin,
        net_margin,
        current_ratio,
        debt_to_assets,
        LAG(ddate)      OVER w AS prev_ddate,
        LAG(revenue)    OVER w AS prev_revenue,
        LAG(net_margin) OVER w AS prev_net_margin
    FROM (
        SELECT
            cik,
            ddate,
            revenue,
            CASE WHEN revenue > 0 THEN gross_profit / revenue END                   AS gross_margin,
            CASE WHEN revenue > 0 THEN operating_income / revenue END               AS operating_margin,
            CASE WHEN revenue > 0 THEN net_income / revenue END                     AS net_margin,
            CASE WHEN current_liabilities > 0 THEN current_assets / current_liabilities END
                                                                                    AS current_ratio,
            CASE WHEN total_assets > 0 THEN total_liabilities / total_assets END    AS debt_to_assets
        FROM clean.financials_original
    ) AS ratios
    WINDOW w AS (PARTITION BY cik, extract(month FROM ddate + 15) ORDER BY ddate)
) AS lagged;

-- Company-quarters in = one derived row per company-quarter
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.derived_original',
    (SELECT count(*) FROM clean.financials_original),
    (SELECT count(*) FROM clean.derived_original),
    0,
    0;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.derived_original;


-- clean.filing_flags: per filing, the quality flags used as analysis variables in RQ3
CREATE TABLE clean.filing_flags (
    adsh                TEXT COLLATE "C"    PRIMARY KEY,
    cik                 BIGINT              NOT NULL,
    filing_quarter      TEXT COLLATE "C"    NOT NULL,
    is_amended          BOOLEAN             NOT NULL,
    days_to_data_end    INTEGER             NOT NULL CHECK (days_to_data_end >= 0),
    custom_tag_share    NUMERIC             NULL CHECK (custom_tag_share BETWEEN 0 AND 1),
    failed_validation   BOOLEAN             NULL
);

-- Flag each filing
BEGIN;

-- Amended: the SEC sets prevrpt on a filing once it has been amended; later filings had less time to be.
-- Custom-tag share: consolidated facts only, so segment breakdowns don't weigh in.
-- Failed validation: filled in by 06_validate.sql
INSERT INTO clean.filing_flags (
    adsh, cik, filing_quarter, is_amended, days_to_data_end, custom_tag_share, failed_validation
)
SELECT
    s.adsh,
    s.cik,
    s.source_quarter,
    s.prevrpt,
    (SELECT max(filed) FROM clean.sub) - s.filed,
    c.custom_tag_share,
    NULL
FROM clean.sub AS s
LEFT JOIN (
    SELECT n.adsh, avg(t.custom::int) AS custom_tag_share
    FROM clean.num AS n
    JOIN clean.tag AS t ON t.tag = n.tag AND t.version = n.version
    WHERE n.segments IS NULL AND n.coreg IS NULL
    GROUP BY n.adsh
) AS c ON c.adsh = s.adsh;

-- Filings in = one flag row per filing
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.filing_flags',
    (SELECT count(*) FROM clean.sub),
    (SELECT count(*) FROM clean.filing_flags),
    0,
    0;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.filing_flags;


-- clean.v_filings: one row per filing with its returns, division, quality flags and own-quarter metrics;
-- a view, so the validation flag filled in by 06_validate.sql is always current
CREATE VIEW clean.v_filings AS
SELECT
    s.adsh,
    s.cik,
    r.ticker,
    s.form,
    s.fy,
    s.fp,
    s.period,
    s.filed,
    d.division,
    d.is_spac,
    f.filing_quarter,
    f.is_amended,
    f.days_to_data_end,
    f.custom_tag_share,
    f.failed_validation,
    r.start_date,
    r.return_20,
    r.spy_return_20,
    r.excess_20,
    r.reason_20,
    r.return_60,
    r.spy_return_60,
    r.excess_60,
    r.reason_60,
    m.gross_margin,
    m.operating_margin,
    m.net_margin,
    m.revenue_growth,
    m.net_margin_change,
    m.current_ratio,
    m.debt_to_assets,
    m.cik IS NOT NULL AS has_metrics
FROM clean.sub AS s
JOIN clean.filing_returns AS r ON r.adsh = s.adsh
JOIN clean.filing_divisions AS d ON d.adsh = s.adsh
JOIN clean.filing_flags AS f ON f.adsh = s.adsh
LEFT JOIN clean.derived_original AS m ON m.cik = s.cik AND m.ddate = s.period;

-- Log the view's coverage
BEGIN;

-- Filings in = one view row per filing
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.v_filings',
    (SELECT count(*) FROM clean.sub),
    (SELECT count(*) FROM clean.v_filings),
    0,
    (SELECT count(*) FROM clean.sub) - (SELECT count(*) FROM clean.v_filings);

-- Filings in = matched to their own quarter's original metrics + not matched
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '05_improve.sql',
    'improve',
    'clean.v_filings (metrics)',
    (SELECT count(*) FROM clean.v_filings),
    (SELECT count(*) FROM clean.v_filings WHERE has_metrics),
    0,
    (SELECT count(*) FROM clean.v_filings WHERE NOT has_metrics);

COMMIT;
