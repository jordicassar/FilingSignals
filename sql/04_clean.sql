-- 04_clean.sql: deduplicate the metric facts into latest and original versions,
-- derive Q4, pivot to one row per company per period, and check data quality.
-- Reads clean.v_facts and clean.prices, built by 03_structure.sql.
-- Run from the repo root: psql -d filing_signals -f sql/04_clean.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's tables
DROP TABLE IF EXISTS clean.facts_latest;
DROP TABLE IF EXISTS clean.facts_original;
DROP TABLE IF EXISTS clean.quarters_latest;
DROP TABLE IF EXISTS clean.financials_latest;
DROP TABLE IF EXISTS clean.quarters_original;
DROP TABLE IF EXISTS clean.financials_original;


-- clean.facts_latest: one value per company, metric and period, from the newest filing
CREATE TABLE clean.facts_latest (
    cik             BIGINT              NOT NULL,
    metric          TEXT COLLATE "C"    NOT NULL,
    ddate           DATE                NOT NULL,
    qtrs            SMALLINT            NOT NULL,
    value           NUMERIC             NOT NULL,
    adsh            TEXT COLLATE "C"    NOT NULL,
    form            TEXT COLLATE "C"    NOT NULL,
    fy              SMALLINT            NOT NULL,
    fp              TEXT COLLATE "C"    NOT NULL,
    period          DATE                NOT NULL,
    filed           DATE                NOT NULL,
    sic             SMALLINT            NULL,
    tag             TEXT COLLATE "C"    NOT NULL,
    priority        SMALLINT            NOT NULL,
    includes_nci    BOOLEAN             NOT NULL,
    PRIMARY KEY (cik, metric, ddate, qtrs)
);

-- Keep one fact per value: the newest filing, primary tag first
BEGIN;

-- Number each value's facts from the newest filing down, primary tag first; keep number 1
INSERT INTO clean.facts_latest (
    cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci
)
SELECT cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci
FROM (
    SELECT
        cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci,
        ROW_NUMBER() OVER (
            PARTITION BY cik, metric, ddate, qtrs
            ORDER BY filed DESC, adsh DESC, priority
        ) AS rn
    FROM clean.v_facts
) AS ranked
WHERE rn = 1;

-- Facts in = kept + filtered (duplicates of a value kept elsewhere)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.facts_latest',
    (SELECT count(*) FROM clean.v_facts),
    (SELECT count(*) FROM clean.facts_latest),
    0,
    (SELECT count(*) FROM clean.v_facts) - (SELECT count(*) FROM clean.facts_latest);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.facts_latest;


-- clean.facts_original: one value per company, metric and period, from the first filing
CREATE TABLE clean.facts_original (
    cik             BIGINT              NOT NULL,
    metric          TEXT COLLATE "C"    NOT NULL,
    ddate           DATE                NOT NULL,
    qtrs            SMALLINT            NOT NULL,
    value           NUMERIC             NOT NULL,
    adsh            TEXT COLLATE "C"    NOT NULL,
    form            TEXT COLLATE "C"    NOT NULL,
    fy              SMALLINT            NOT NULL,
    fp              TEXT COLLATE "C"    NOT NULL,
    period          DATE                NOT NULL,
    filed           DATE                NOT NULL,
    sic             SMALLINT            NULL,
    tag             TEXT COLLATE "C"    NOT NULL,
    priority        SMALLINT            NOT NULL,
    includes_nci    BOOLEAN             NOT NULL,
    PRIMARY KEY (cik, metric, ddate, qtrs)
);

-- Keep one fact per value: the first filing, primary tag first
BEGIN;

-- Number each value's facts from the first filing up, primary tag first; keep number 1
INSERT INTO clean.facts_original (
    cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci
)
SELECT cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci
FROM (
    SELECT
        cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci,
        ROW_NUMBER() OVER (
            PARTITION BY cik, metric, ddate, qtrs
            ORDER BY filed ASC, adsh ASC, priority
        ) AS rn
    FROM clean.v_facts
) AS ranked
WHERE rn = 1;

-- Facts in = kept + filtered (duplicates of a value kept elsewhere)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.facts_original',
    (SELECT count(*) FROM clean.v_facts),
    (SELECT count(*) FROM clean.facts_original),
    0,
    (SELECT count(*) FROM clean.v_facts) - (SELECT count(*) FROM clean.facts_original);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.facts_original;


-- clean.quarters_latest: one value per company, metric and quarter end, with Q4 derived where needed
CREATE TABLE clean.quarters_latest (
    cik             BIGINT              NOT NULL,
    metric          TEXT COLLATE "C"    NOT NULL,
    ddate           DATE                NOT NULL,
    value           NUMERIC             NOT NULL,
    source          TEXT COLLATE "C"    NOT NULL CHECK (source IN ('reported', 'derived')),
    filed           DATE                NOT NULL,
    PRIMARY KEY (cik, metric, ddate)
);

-- Build the quarterly series: reported quarters first, then derived Q4s
BEGIN;

-- Reported values: instant metrics at the quarter end, duration metrics for one quarter
INSERT INTO clean.quarters_latest (cik, metric, ddate, value, source, filed)
SELECT f.cik, f.metric, f.ddate, f.value, 'reported', f.filed
FROM clean.facts_latest AS f
JOIN clean.metric_dictionary AS d ON d.metric = f.metric
WHERE (d.period_type = 'I' AND f.qtrs = 0) OR (d.period_type = 'D' AND f.qtrs = 1);

-- Derived Q4: full year minus the first nine months, where no quarter value was reported;
-- not for EPS, which can't be subtracted
INSERT INTO clean.quarters_latest (cik, metric, ddate, value, source, filed)
SELECT fy.cik, fy.metric, fy.ddate, fy.value - nm.value, 'derived', fy.filed
FROM clean.facts_latest AS fy
JOIN clean.facts_latest AS nm
    ON  nm.cik = fy.cik
    AND nm.metric = fy.metric
    AND nm.qtrs = 3
    AND nm.ddate BETWEEN fy.ddate - 98 AND fy.ddate - 84
WHERE fy.qtrs = 4
  AND fy.metric <> 'eps_diluted'
  AND NOT EXISTS (
      SELECT 1
      FROM clean.quarters_latest AS q
      WHERE q.cik = fy.cik AND q.metric = fy.metric AND q.ddate = fy.ddate
  );

-- Reported: facts in = kept + filtered (nine-month and full-year facts)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.quarters_latest',
    (SELECT count(*) FROM clean.facts_latest),
    (SELECT count(*) FROM clean.quarters_latest WHERE source = 'reported'),
    0,
    (SELECT count(*) FROM clean.facts_latest)
        - (SELECT count(*) FROM clean.quarters_latest WHERE source = 'reported');

-- Derived: full-year values in = derived + filtered (Q4 already reported, or no nine-month value)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.quarters_latest (derived Q4)',
    (SELECT count(*) FROM clean.facts_latest WHERE qtrs = 4 AND metric <> 'eps_diluted'),
    (SELECT count(*) FROM clean.quarters_latest WHERE source = 'derived'),
    0,
    (SELECT count(*) FROM clean.facts_latest WHERE qtrs = 4 AND metric <> 'eps_diluted')
        - (SELECT count(*) FROM clean.quarters_latest WHERE source = 'derived');

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.quarters_latest;


-- clean.financials_latest: one row per company and quarter end, one column per metric
CREATE TABLE clean.financials_latest (
    cik                     BIGINT              NOT NULL,
    ddate                   DATE                NOT NULL,
    revenue                 NUMERIC             NULL,
    cost_of_revenue         NUMERIC             NULL,
    gross_profit            NUMERIC             NULL,
    operating_income        NUMERIC             NULL,
    net_income              NUMERIC             NULL,
    eps_diluted             NUMERIC             NULL,
    total_assets            NUMERIC             NULL,
    current_assets          NUMERIC             NULL,
    total_liabilities       NUMERIC             NULL,
    current_liabilities     NUMERIC             NULL,
    stockholders_equity     NUMERIC             NULL,
    liabilities_and_equity  NUMERIC             NULL,
    cash                    NUMERIC             NULL,
    operating_cash_flow     NUMERIC             NULL,
    capex                   NUMERIC             NULL,
    PRIMARY KEY (cik, ddate)
);

-- Pivot the quarterly series to one row per company and quarter end
BEGIN;

-- MAX picks each metric's single value per company and quarter, or NULL if it isn't reported
INSERT INTO clean.financials_latest (
    cik, ddate,
    revenue, cost_of_revenue, gross_profit, operating_income, net_income, eps_diluted,
    total_assets, current_assets, total_liabilities, current_liabilities,
    stockholders_equity, liabilities_and_equity, cash, operating_cash_flow, capex
)
SELECT
    cik,
    ddate,
    MAX(value) FILTER (WHERE metric = 'revenue')                 AS revenue,
    MAX(value) FILTER (WHERE metric = 'cost_of_revenue')         AS cost_of_revenue,
    MAX(value) FILTER (WHERE metric = 'gross_profit')            AS gross_profit,
    MAX(value) FILTER (WHERE metric = 'operating_income')        AS operating_income,
    MAX(value) FILTER (WHERE metric = 'net_income')              AS net_income,
    MAX(value) FILTER (WHERE metric = 'eps_diluted')             AS eps_diluted,
    MAX(value) FILTER (WHERE metric = 'total_assets')            AS total_assets,
    MAX(value) FILTER (WHERE metric = 'current_assets')          AS current_assets,
    MAX(value) FILTER (WHERE metric = 'total_liabilities')       AS total_liabilities,
    MAX(value) FILTER (WHERE metric = 'current_liabilities')     AS current_liabilities,
    MAX(value) FILTER (WHERE metric = 'stockholders_equity')     AS stockholders_equity,
    MAX(value) FILTER (WHERE metric = 'liabilities_and_equity')  AS liabilities_and_equity,
    MAX(value) FILTER (WHERE metric = 'cash')                    AS cash,
    MAX(value) FILTER (WHERE metric = 'operating_cash_flow')     AS operating_cash_flow,
    MAX(value) FILTER (WHERE metric = 'capex')                   AS capex
FROM clean.quarters_latest
GROUP BY cik, ddate;

-- Long rows in = wide rows + rows merged into them (up to 15 metrics per company and quarter)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.financials_latest',
    (SELECT count(*) FROM clean.quarters_latest),
    (SELECT count(*) FROM clean.financials_latest),
    0,
    (SELECT count(*) FROM clean.quarters_latest)
        - (SELECT count(*) FROM clean.financials_latest);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.financials_latest;


-- clean.quarters_original: one value per company, metric and quarter end, with Q4 derived where needed
CREATE TABLE clean.quarters_original (
    cik             BIGINT              NOT NULL,
    metric          TEXT COLLATE "C"    NOT NULL,
    ddate           DATE                NOT NULL,
    value           NUMERIC             NOT NULL,
    source          TEXT COLLATE "C"    NOT NULL CHECK (source IN ('reported', 'derived')),
    filed           DATE                NOT NULL,
    PRIMARY KEY (cik, metric, ddate)
);

-- Build the quarterly series: reported quarters first, then derived Q4s
BEGIN;

-- Reported values: instant metrics at the quarter end, duration metrics for one quarter
INSERT INTO clean.quarters_original (cik, metric, ddate, value, source, filed)
SELECT f.cik, f.metric, f.ddate, f.value, 'reported', f.filed
FROM clean.facts_original AS f
JOIN clean.metric_dictionary AS d ON d.metric = f.metric
WHERE (d.period_type = 'I' AND f.qtrs = 0) OR (d.period_type = 'D' AND f.qtrs = 1);

-- Derived Q4: full year minus the first nine months, where no quarter value was reported;
-- not for EPS, which can't be subtracted
INSERT INTO clean.quarters_original (cik, metric, ddate, value, source, filed)
SELECT fy.cik, fy.metric, fy.ddate, fy.value - nm.value, 'derived', fy.filed
FROM clean.facts_original AS fy
JOIN clean.facts_original AS nm
    ON  nm.cik = fy.cik
    AND nm.metric = fy.metric
    AND nm.qtrs = 3
    AND nm.ddate BETWEEN fy.ddate - 98 AND fy.ddate - 84
WHERE fy.qtrs = 4
  AND fy.metric <> 'eps_diluted'
  AND NOT EXISTS (
      SELECT 1
      FROM clean.quarters_original AS q
      WHERE q.cik = fy.cik AND q.metric = fy.metric AND q.ddate = fy.ddate
  );

-- Reported: facts in = kept + filtered (nine-month and full-year facts)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.quarters_original',
    (SELECT count(*) FROM clean.facts_original),
    (SELECT count(*) FROM clean.quarters_original WHERE source = 'reported'),
    0,
    (SELECT count(*) FROM clean.facts_original)
        - (SELECT count(*) FROM clean.quarters_original WHERE source = 'reported');

-- Derived: full-year values in = derived + filtered (Q4 already reported, or no nine-month value)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.quarters_original (derived Q4)',
    (SELECT count(*) FROM clean.facts_original WHERE qtrs = 4 AND metric <> 'eps_diluted'),
    (SELECT count(*) FROM clean.quarters_original WHERE source = 'derived'),
    0,
    (SELECT count(*) FROM clean.facts_original WHERE qtrs = 4 AND metric <> 'eps_diluted')
        - (SELECT count(*) FROM clean.quarters_original WHERE source = 'derived');

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.quarters_original;


-- clean.financials_original: one row per company and quarter end, one column per metric
CREATE TABLE clean.financials_original (
    cik                     BIGINT              NOT NULL,
    ddate                   DATE                NOT NULL,
    revenue                 NUMERIC             NULL,
    cost_of_revenue         NUMERIC             NULL,
    gross_profit            NUMERIC             NULL,
    operating_income        NUMERIC             NULL,
    net_income              NUMERIC             NULL,
    eps_diluted             NUMERIC             NULL,
    total_assets            NUMERIC             NULL,
    current_assets          NUMERIC             NULL,
    total_liabilities       NUMERIC             NULL,
    current_liabilities     NUMERIC             NULL,
    stockholders_equity     NUMERIC             NULL,
    liabilities_and_equity  NUMERIC             NULL,
    cash                    NUMERIC             NULL,
    operating_cash_flow     NUMERIC             NULL,
    capex                   NUMERIC             NULL,
    PRIMARY KEY (cik, ddate)
);

-- Pivot the quarterly series to one row per company and quarter end
BEGIN;

-- MAX picks each metric's single value per company and quarter, or NULL if it isn't reported
INSERT INTO clean.financials_original (
    cik, ddate,
    revenue, cost_of_revenue, gross_profit, operating_income, net_income, eps_diluted,
    total_assets, current_assets, total_liabilities, current_liabilities,
    stockholders_equity, liabilities_and_equity, cash, operating_cash_flow, capex
)
SELECT
    cik,
    ddate,
    MAX(value) FILTER (WHERE metric = 'revenue')                 AS revenue,
    MAX(value) FILTER (WHERE metric = 'cost_of_revenue')         AS cost_of_revenue,
    MAX(value) FILTER (WHERE metric = 'gross_profit')            AS gross_profit,
    MAX(value) FILTER (WHERE metric = 'operating_income')        AS operating_income,
    MAX(value) FILTER (WHERE metric = 'net_income')              AS net_income,
    MAX(value) FILTER (WHERE metric = 'eps_diluted')             AS eps_diluted,
    MAX(value) FILTER (WHERE metric = 'total_assets')            AS total_assets,
    MAX(value) FILTER (WHERE metric = 'current_assets')          AS current_assets,
    MAX(value) FILTER (WHERE metric = 'total_liabilities')       AS total_liabilities,
    MAX(value) FILTER (WHERE metric = 'current_liabilities')     AS current_liabilities,
    MAX(value) FILTER (WHERE metric = 'stockholders_equity')     AS stockholders_equity,
    MAX(value) FILTER (WHERE metric = 'liabilities_and_equity')  AS liabilities_and_equity,
    MAX(value) FILTER (WHERE metric = 'cash')                    AS cash,
    MAX(value) FILTER (WHERE metric = 'operating_cash_flow')     AS operating_cash_flow,
    MAX(value) FILTER (WHERE metric = 'capex')                   AS capex
FROM clean.quarters_original
GROUP BY cik, ddate;

-- Long rows in = wide rows + rows merged into them (up to 15 metrics per company and quarter)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '04_clean.sql',
    'clean',
    'clean.financials_original',
    (SELECT count(*) FROM clean.quarters_original),
    (SELECT count(*) FROM clean.financials_original),
    0,
    (SELECT count(*) FROM clean.quarters_original)
        - (SELECT count(*) FROM clean.financials_original);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.financials_original;