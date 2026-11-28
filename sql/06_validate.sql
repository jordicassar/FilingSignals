-- 06_validate.sql: record every validation rule, run the checks that span tables, flag the failures,
-- measure join coverage and reconcile every stage's row counts.
-- Reads the clean tables built by 03_structure.sql through 05_improve.sql.
-- Run from the repo root: psql -d filing_signals -f sql/06_validate.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's tables, validation_failures first because it references validation_rules
-- CASCADE also drops later scripts' views that read these tables; re-run those scripts afterwards
DROP TABLE IF EXISTS clean.reconciliation CASCADE;
DROP TABLE IF EXISTS clean.survivorship CASCADE;
DROP TABLE IF EXISTS clean.coverage CASCADE;
DROP TABLE IF EXISTS clean.validation_failures CASCADE;
DROP TABLE IF EXISTS clean.validation_rules CASCADE;

-- clean.validation_rules: every check from the proposal, how it is enforced and where
CREATE TABLE clean.validation_rules (
    rule_id         TEXT COLLATE "C"    PRIMARY KEY CHECK (rule_id ~ '^R\d{2}$'),
    check_name      TEXT                NOT NULL,
    description     TEXT                NOT NULL,
    method          TEXT COLLATE "C"    NOT NULL
        CHECK (method IN ('constraint', 'query', 'flag', 'coverage', 'reconciliation', 'transaction')),
    enforced_in     TEXT                NOT NULL
);

-- One row per line of the proposal's validation table, with the script and object that enforce it
INSERT INTO clean.validation_rules (rule_id, check_name, description, method, enforced_in) VALUES
    ('R01', 'Identifier format',
     'CIK is a number from 1 to 9999999999; adsh matches nnnnnnnnnn-nn-nnnnnn',
     'constraint', '03_structure.sql: CHECK constraints on clean.sub and clean.tickers'),
    ('R02', 'Identifier present with every value',
     'Every fact has a filing, tag, version, date and unit, and its filing exists in clean.sub',
     'constraint', '03_structure.sql: NOT NULL columns and FOREIGN KEY clean.num (adsh) to clean.sub'),
    ('R03', 'Allowed forms and periods',
     'Form is 10-K, 10-Q, 10-K/A or 10-Q/A and fp is FY, Q1, Q2 or Q3; other forms are filtered and counted',
     'constraint', '03_structure.sql: CHECK constraints on clean.sub; counts in clean.audit_log'),
    ('R04', 'Unit matches the metric',
     'Only facts in the unit the dictionary expects for their metric are used',
     'query', '03_structure.sql: clean.v_facts joins clean.metric_dictionary on the unit'),
    ('R05', 'Mapped tags only',
     'Every mapped tag exists in the tag table and maps to a dictionary metric',
     'constraint', '03_structure.sql: FOREIGN KEYs from clean.tag_map to clean.tag and the dictionary'),
    ('R06', 'Sign and range',
     'Each value respects its metric''s sign rule: positive, non-negative or any',
     'query', '06_validate.sql: failing values are sent to clean.rejects'),
    ('R07', 'Balance sheet identity',
     'Total assets equal liabilities and equity within 1%',
     'flag', '06_validate.sql: failures in clean.validation_failures, flagged on the filing'),
    ('R08', 'Gross profit formula',
     'Gross profit equals revenue minus cost of revenue within 1% of revenue',
     'flag', '06_validate.sql: failures in clean.validation_failures, flagged on the filing'),
    ('R09', 'Ticker coverage',
     'Share of in-scope filers matched to a ticker',
     'coverage', '05_improve.sql: audit row clean.ticker_bridge (ticker); 06_validate.sql: coverage query'),
    ('R10', 'Price coverage',
     'Share of filers with a ticker whose ticker has prices, and how unmatched filers compare',
     'coverage', '05_improve.sql: audit row clean.ticker_bridge; 06_validate.sql: coverage query'),
    ('R11', 'No look-ahead',
     'Every return window starts on a trading day after the filing date',
     'constraint', '05_improve.sql: CHECK (start_date > filed) on clean.filing_returns; 06: query'),
    ('R12', 'Row-count reconciliation',
     'At every stage, rows in = rows kept + rows rejected + rows filtered',
     'reconciliation', '00_setup.sql: CHECK on clean.audit_log; 06_validate.sql: reconciliation query'),
    ('R13', 'Safe loading',
     'A failed load never leaves half-loaded data',
     'transaction', '01_load.sql to 06_validate.sql: each load runs inside BEGIN ... COMMIT');

-- Gather statistics for the planner
ANALYZE clean.validation_rules;


-- R06 sign rule: each quarterly value checked against its metric's allowed sign in the dictionary.
-- Failing values go to clean.rejects and stay in the quarterly tables; the published views exclude them.

-- Check each latest value: reason is NULL when the sign is allowed
CREATE TEMP VIEW quarters_latest_checked AS
SELECT
    q.cik,
    q.metric,
    q.ddate,
    q.value,
    q.source,
    q.filed,
    CASE
        WHEN d.sign_rule = 'positive' AND q.value <= 0      THEN 'sign_not_positive'
        WHEN d.sign_rule = 'non_negative' AND q.value < 0   THEN 'sign_negative'
        ELSE NULL
    END AS reason
FROM clean.quarters_latest AS q
JOIN clean.metric_dictionary AS d ON d.metric = q.metric;

-- Send the latest version's sign failures to rejects
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'validate' AND source_table = 'clean.quarters_latest';

-- Values that break their metric's sign rule go to rejects with their reason
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT 'validate', 'clean.quarters_latest', cik || ' ' || metric || ' ' || ddate, reason, to_jsonb(c)
FROM quarters_latest_checked AS c
WHERE reason IS NOT NULL;

-- Values checked = kept (allowed sign) + rejected
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.quarters_latest (sign rule)',
    count(*),
    count(*) FILTER (WHERE reason IS NULL),
    (SELECT count(*) FROM clean.rejects
     WHERE stage = 'validate' AND source_table = 'clean.quarters_latest'),
    0
FROM quarters_latest_checked;

COMMIT;


-- Check each original value: reason is NULL when the sign is allowed
CREATE TEMP VIEW quarters_original_checked AS
SELECT
    q.cik,
    q.metric,
    q.ddate,
    q.value,
    q.source,
    q.filed,
    CASE
        WHEN d.sign_rule = 'positive' AND q.value <= 0      THEN 'sign_not_positive'
        WHEN d.sign_rule = 'non_negative' AND q.value < 0   THEN 'sign_negative'
        ELSE NULL
    END AS reason
FROM clean.quarters_original AS q
JOIN clean.metric_dictionary AS d ON d.metric = q.metric;

-- Send the original version's sign failures to rejects
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'validate' AND source_table = 'clean.quarters_original';

-- Values that break their metric's sign rule go to rejects with their reason
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT 'validate', 'clean.quarters_original', cik || ' ' || metric || ' ' || ddate, reason, to_jsonb(c)
FROM quarters_original_checked AS c
WHERE reason IS NOT NULL;

-- Values checked = kept (allowed sign) + rejected
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.quarters_original (sign rule)',
    count(*),
    count(*) FILTER (WHERE reason IS NULL),
    (SELECT count(*) FROM clean.rejects
     WHERE stage = 'validate' AND source_table = 'clean.quarters_original'),
    0
FROM quarters_original_checked;

COMMIT;


-- R11 no look-ahead: each return window's start is checked against the filing date in clean.sub,
-- not only the copy of it in clean.filing_returns, since a CHECK can't reference another table

-- Send look-ahead failures to rejects
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'validate' AND source_table = 'clean.filing_returns';

-- Windows that start on or before the filing date, or whose filing date doesn't match clean.sub
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT
    'validate',
    'clean.filing_returns',
    r.adsh,
    CASE
        WHEN r.filed <> s.filed THEN 'filed_mismatch'
        ELSE 'start_not_after_filed'
    END,
    to_jsonb(r)
FROM clean.filing_returns AS r
JOIN clean.sub AS s ON s.adsh = r.adsh
WHERE r.start_date IS NOT NULL
  AND (r.start_date <= s.filed OR r.filed <> s.filed);

-- Windows checked = kept + rejected
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.filing_returns (no look-ahead)',
    (SELECT count(*) FROM clean.filing_returns WHERE start_date IS NOT NULL),
    (SELECT count(*) FROM clean.filing_returns WHERE start_date IS NOT NULL)
        - (SELECT count(*) FROM clean.rejects
           WHERE stage = 'validate' AND source_table = 'clean.filing_returns'),
    (SELECT count(*) FROM clean.rejects WHERE stage = 'validate' AND source_table = 'clean.filing_returns'),
    0;

COMMIT;


-- clean.validation_failures: company-quarters that fail a formula check, flagged for review, never deleted
CREATE TABLE clean.validation_failures (
    rule_id         TEXT COLLATE "C"    NOT NULL REFERENCES clean.validation_rules (rule_id),
    version         TEXT COLLATE "C"    NOT NULL CHECK (version IN ('latest', 'original')),
    cik             BIGINT              NOT NULL,
    ddate           DATE                NOT NULL,
    expected        NUMERIC             NOT NULL,
    actual          NUMERIC             NOT NULL,
    gap_pct         NUMERIC             NULL,
    PRIMARY KEY (rule_id, version, cik, ddate)
);

-- Run the formula checks on both versions of the financials
BEGIN;

-- R07: liabilities and equity should equal total assets within 1% of total assets
INSERT INTO clean.validation_failures (rule_id, version, cik, ddate, expected, actual, gap_pct)
SELECT
    'R07',
    version,
    cik,
    ddate,
    total_assets,
    liabilities_and_equity,
    CASE WHEN total_assets <> 0
         THEN (liabilities_and_equity - total_assets) / abs(total_assets) END
FROM (
    SELECT 'latest' AS version, cik, ddate, total_assets, liabilities_and_equity
    FROM clean.financials_latest
    UNION ALL
    SELECT 'original', cik, ddate, total_assets, liabilities_and_equity
    FROM clean.financials_original
) AS f
WHERE total_assets IS NOT NULL
  AND liabilities_and_equity IS NOT NULL
  AND abs(liabilities_and_equity - total_assets) > 0.01 * abs(total_assets);

-- R08: gross profit should equal revenue minus cost of revenue within 1% of revenue
INSERT INTO clean.validation_failures (rule_id, version, cik, ddate, expected, actual, gap_pct)
SELECT
    'R08',
    version,
    cik,
    ddate,
    revenue - cost_of_revenue,
    gross_profit,
    CASE WHEN revenue <> 0
         THEN (gross_profit - (revenue - cost_of_revenue)) / abs(revenue) END
FROM (
    SELECT 'latest' AS version, cik, ddate, revenue, cost_of_revenue, gross_profit
    FROM clean.financials_latest
    UNION ALL
    SELECT 'original', cik, ddate, revenue, cost_of_revenue, gross_profit
    FROM clean.financials_original
) AS f
WHERE revenue IS NOT NULL
  AND cost_of_revenue IS NOT NULL
  AND gross_profit IS NOT NULL
  AND abs(gross_profit - (revenue - cost_of_revenue)) > 0.01 * abs(revenue);

-- R07: company-quarters checked = flagged + passed, both versions
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.validation_failures (R07)',
    c.checked,
    v.flagged,
    0,
    c.checked - v.flagged
FROM (
    SELECT count(*) AS checked
    FROM (
        SELECT total_assets, liabilities_and_equity FROM clean.financials_latest
        UNION ALL
        SELECT total_assets, liabilities_and_equity FROM clean.financials_original
    ) AS f
    WHERE total_assets IS NOT NULL AND liabilities_and_equity IS NOT NULL
) AS c
CROSS JOIN (SELECT count(*) AS flagged FROM clean.validation_failures WHERE rule_id = 'R07') AS v;

-- R08: company-quarters checked = flagged + passed, both versions
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.validation_failures (R08)',
    c.checked,
    v.flagged,
    0,
    c.checked - v.flagged
FROM (
    SELECT count(*) AS checked
    FROM (
        SELECT revenue, cost_of_revenue, gross_profit FROM clean.financials_latest
        UNION ALL
        SELECT revenue, cost_of_revenue, gross_profit FROM clean.financials_original
    ) AS f
    WHERE revenue IS NOT NULL AND cost_of_revenue IS NOT NULL AND gross_profit IS NOT NULL
) AS c
CROSS JOIN (SELECT count(*) AS flagged FROM clean.validation_failures WHERE rule_id = 'R08') AS v;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.validation_failures;


-- Write the results back to clean.filing_flags.failed_validation, which clean.v_filings reads.
-- A filing fails when its own quarter (original version, the values known on the filing date) fails a formula
-- check or has a value rejected by the sign rule, or when its return window failed the look-ahead check.
-- Filings with no metrics for their quarter and no look-ahead failure stay NULL: there was nothing to check.
-- 05_improve.sql rebuilds clean.filing_flags, so this script must run after it.

-- Flag each filing's validation result
BEGIN;

-- true when any check failed, false when every check passed, NULL when nothing was checked
UPDATE clean.filing_flags AS f
SET failed_validation = v.failed
FROM (
    SELECT
        s.adsh,
        CASE
            WHEN EXISTS (
                SELECT 1
                FROM clean.validation_failures AS vf
                WHERE vf.version = 'original' AND vf.cik = s.cik AND vf.ddate = s.period
            ) THEN true
            WHEN EXISTS (
                SELECT 1
                FROM clean.rejects AS r
                WHERE r.stage = 'validate' AND r.source_table = 'clean.quarters_original'
                  AND (r.raw_row ->> 'cik')::bigint = s.cik
                  AND (r.raw_row ->> 'ddate')::date = s.period
            ) THEN true
            WHEN EXISTS (
                SELECT 1
                FROM clean.rejects AS r
                WHERE r.stage = 'validate' AND r.source_table = 'clean.filing_returns'
                  AND r.row_key = s.adsh
            ) THEN true
            WHEN EXISTS (
                SELECT 1
                FROM clean.financials_original AS fo
                WHERE fo.cik = s.cik AND fo.ddate = s.period
            ) THEN false
            ELSE NULL
        END AS failed
    FROM clean.sub AS s
) AS v
WHERE v.adsh = f.adsh;

-- Filings in = given a result (true or false) + left NULL (no metrics for their quarter)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.filing_flags (failed_validation)',
    count(*),
    count(failed_validation),
    0,
    count(*) - count(failed_validation)
FROM clean.filing_flags;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.filing_flags;


-- clean.coverage: R09 and R10, how many filers and filings survive each join on the way to a return
CREATE TABLE clean.coverage (
    level           TEXT COLLATE "C"    NOT NULL CHECK (level IN ('filer', 'filing')),
    step_order      SMALLINT            NOT NULL,
    step            TEXT                NOT NULL,
    n               BIGINT              NOT NULL CHECK (n >= 0),
    share_of_prior  NUMERIC             NULL,
    share_of_all    NUMERIC             NOT NULL,
    PRIMARY KEY (level, step_order)
);

-- Measure coverage at each join
BEGIN;

-- Each step's count, with its share of the step before (LAG) and of the first step (FIRST_VALUE)
INSERT INTO clean.coverage (level, step_order, step, n, share_of_prior, share_of_all)
SELECT
    level,
    step_order,
    step,
    n,
    round(n::numeric / LAG(n) OVER w, 4),
    round(n::numeric / FIRST_VALUE(n) OVER w, 4)
FROM (
    SELECT 'filer' AS level, 1 AS step_order, 'In-scope filers' AS step,
           (SELECT count(DISTINCT cik) FROM clean.sub) AS n
    UNION ALL
    SELECT 'filer', 2, 'With a ticker in the SEC file',
           (SELECT count(DISTINCT cik) FROM clean.tickers WHERE cik IN (SELECT cik FROM clean.sub))
    UNION ALL
    SELECT 'filer', 3, 'With a ticker that has prices',
           (SELECT count(*) FROM clean.ticker_bridge)
    UNION ALL
    SELECT 'filing', 1, 'In-scope filings',
           (SELECT count(*) FROM clean.sub)
    UNION ALL
    SELECT 'filing', 2, 'Filed by a company with a priced ticker',
           (SELECT count(*) FROM clean.filing_returns WHERE ticker IS NOT NULL)
    UNION ALL
    SELECT 'filing', 3, 'With a 20-day return',
           (SELECT count(*) FROM clean.filing_returns WHERE reason_20 = 'ok')
    UNION ALL
    SELECT 'filing', 4, 'With a 60-day return',
           (SELECT count(*) FROM clean.filing_returns WHERE reason_60 = 'ok')
) AS steps
WINDOW w AS (PARTITION BY level ORDER BY step_order);

-- Steps measured = one row per step (3 filer steps, 4 filing steps)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.coverage',
    7,
    (SELECT count(*) FROM clean.coverage),
    0,
    7 - (SELECT count(*) FROM clean.coverage);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.coverage;


-- clean.survivorship: R10, how the companies left out of the return analysis compare with those in it.
-- Medians over each group's company-quarters (latest values), so a few extreme companies don't dominate.
CREATE TABLE clean.survivorship (
    filer_group             TEXT COLLATE "C"    PRIMARY KEY
        CHECK (filer_group IN ('priced_ticker', 'ticker_without_prices', 'no_ticker')),
    filers                  BIGINT              NOT NULL,
    company_quarters        BIGINT              NOT NULL,
    median_revenue          NUMERIC             NULL,
    median_total_assets     NUMERIC             NULL,
    median_net_margin       NUMERIC             NULL,
    median_debt_to_assets   NUMERIC             NULL,
    failed_validation_pct   NUMERIC             NULL
);

-- Compare matched and unmatched filers
BEGIN;

-- Each company-quarter takes its company's group: in the bridge, a ticker without prices, or no ticker
INSERT INTO clean.survivorship (
    filer_group, filers, company_quarters,
    median_revenue, median_total_assets, median_net_margin, median_debt_to_assets, failed_validation_pct
)
WITH groups AS (
    SELECT
        s.cik,
        CASE
            WHEN s.cik IN (SELECT cik FROM clean.ticker_bridge) THEN 'priced_ticker'
            WHEN s.cik IN (SELECT cik FROM clean.tickers) THEN 'ticker_without_prices'
            ELSE 'no_ticker'
        END AS filer_group
    FROM (SELECT DISTINCT cik FROM clean.sub) AS s
),
validation AS (
    SELECT
        cik,
        round(100.0 * count(*) FILTER (WHERE failed_validation) / NULLIF(count(failed_validation), 0), 2)
            AS failed_pct
    FROM clean.filing_flags
    GROUP BY cik
)
SELECT
    g.filer_group,
    count(DISTINCT g.cik),
    count(f.cik),
    percentile_cont(0.5) WITHIN GROUP (ORDER BY f.revenue),
    percentile_cont(0.5) WITHIN GROUP (ORDER BY f.total_assets),
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY d.net_margin))::numeric, 4),
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY d.debt_to_assets))::numeric, 4),
    round(avg(v.failed_pct), 2)
FROM groups AS g
LEFT JOIN clean.financials_latest AS f ON f.cik = g.cik
LEFT JOIN clean.derived_latest AS d ON d.cik = f.cik AND d.ddate = f.ddate
LEFT JOIN validation AS v ON v.cik = g.cik
GROUP BY g.filer_group;

-- Filers in = filers across the three groups
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.survivorship',
    (SELECT count(DISTINCT cik) FROM clean.sub),
    (SELECT sum(filers) FROM clean.survivorship),
    0,
    (SELECT count(DISTINCT cik) FROM clean.sub) - (SELECT sum(filers) FROM clean.survivorship);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.survivorship;


-- clean.reconciliation: R12, every stage's row counts from the latest run of each script.
-- Three kinds of check: each stage's rows in = kept + rejected + filtered; what one stage keeps is what the
-- next takes in (handoff); and each logged count still matches the table (live). Zero unexplained rows
-- in every check is the Phase 6 "Done when".
CREATE TABLE clean.reconciliation (
    check_type      TEXT COLLATE "C"    NOT NULL CHECK (check_type IN ('stage', 'handoff', 'live')),
    description     TEXT                NOT NULL,
    expected        BIGINT              NULL,
    actual          BIGINT              NULL,
    unexplained     BIGINT              NULL,
    PRIMARY KEY (check_type, description)
);

-- Reconcile the audit log
BEGIN;

-- A script's latest run starts at the latest audit row of the first table it logs; earlier runs are ignored.
-- A check whose stage is missing from the latest run has a NULL count, so it shows up as unexplained.
INSERT INTO clean.reconciliation (check_type, description, expected, actual, unexplained)
WITH first_table (script, table_name) AS (
    VALUES
        ('01_load.sql',      'staging.tickers'),
        ('03_structure.sql', 'clean.sub'),
        ('04_clean.sql',     'clean.facts_latest'),
        ('05_improve.sql',   'clean.ticker_bridge (ticker)'),
        ('06_validate.sql',  'clean.quarters_latest (sign rule)')
),
run_start AS (
    SELECT a.script, max(a.run_at) AS started
    FROM clean.audit_log AS a
    JOIN first_table AS f ON f.script = a.script AND f.table_name = a.table_name
    GROUP BY a.script
),
t AS (
    SELECT
        a.script,
        a.table_name,
        sum(a.rows_in)       AS rows_in,
        sum(a.rows_kept)     AS rows_kept,
        sum(a.rows_rejected) AS rows_rejected,
        sum(a.rows_filtered) AS rows_filtered
    FROM clean.audit_log AS a
    JOIN run_start AS r ON r.script = a.script AND a.run_at >= r.started
    GROUP BY a.script, a.table_name
),
checks (check_type, description, expected, actual) AS (
    SELECT 'stage', script || ': ' || table_name, rows_in, rows_kept + rows_rejected + rows_filtered
    FROM t
    UNION ALL
    SELECT 'handoff', h.description, h.expected, h.actual
    FROM (VALUES
        ('staging.sub kept = clean.sub in',
         (SELECT rows_kept FROM t WHERE table_name = 'staging.sub'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.sub')),
        ('staging.num kept = clean.num in',
         (SELECT rows_kept FROM t WHERE table_name = 'staging.num'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.num')),
        ('staging.tag kept = clean.tag in',
         (SELECT rows_kept FROM t WHERE table_name = 'staging.tag'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.tag')),
        ('staging.tickers kept = clean.tickers in',
         (SELECT rows_kept FROM t WHERE table_name = 'staging.tickers'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.tickers')),
        ('staging.prices kept = clean.prices in',
         (SELECT rows_kept FROM t WHERE table_name = 'staging.prices'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.prices')),
        ('clean.num kept = clean.v_facts in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.num'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.v_facts')),
        ('clean.v_facts kept = clean.facts_latest in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.v_facts'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.facts_latest')),
        ('clean.v_facts kept = clean.facts_original in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.v_facts'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.facts_original')),
        ('clean.facts_latest kept = clean.quarters_latest in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.facts_latest'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.quarters_latest')),
        ('clean.facts_original kept = clean.quarters_original in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.facts_original'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.quarters_original')),
        ('clean.quarters_latest kept (reported + derived) = clean.financials_latest in',
         (SELECT sum(rows_kept) FROM t
          WHERE table_name IN ('clean.quarters_latest', 'clean.quarters_latest (derived Q4)')),
         (SELECT rows_in FROM t WHERE table_name = 'clean.financials_latest')),
        ('clean.quarters_original kept (reported + derived) = clean.financials_original in',
         (SELECT sum(rows_kept) FROM t
          WHERE table_name IN ('clean.quarters_original', 'clean.quarters_original (derived Q4)')),
         (SELECT rows_in FROM t WHERE table_name = 'clean.financials_original')),
        ('clean.financials_latest kept = clean.derived_latest in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.financials_latest'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.derived_latest')),
        ('clean.financials_original kept = clean.derived_original in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.financials_original'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.derived_original')),
        ('clean.sub kept = clean.filing_returns in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.sub'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.filing_returns (20-day)')),
        ('clean.sub kept = clean.v_filings in',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.sub'),
         (SELECT rows_in FROM t WHERE table_name = 'clean.v_filings')),
        ('clean.quarters_latest kept (reported + derived) = sign rule (latest) in',
         (SELECT sum(rows_kept) FROM t
          WHERE table_name IN ('clean.quarters_latest', 'clean.quarters_latest (derived Q4)')),
         (SELECT rows_in FROM t WHERE table_name = 'clean.quarters_latest (sign rule)')),
        ('clean.quarters_original kept (reported + derived) = sign rule (original) in',
         (SELECT sum(rows_kept) FROM t
          WHERE table_name IN ('clean.quarters_original', 'clean.quarters_original (derived Q4)')),
         (SELECT rows_in FROM t WHERE table_name = 'clean.quarters_original (sign rule)'))
    ) AS h (description, expected, actual)
    UNION ALL
    SELECT 'live', l.description, l.expected, l.actual
    FROM (VALUES
        ('clean.sub',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.sub'), (SELECT count(*) FROM clean.sub)),
        ('clean.tag',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.tag'), (SELECT count(*) FROM clean.tag)),
        ('clean.tickers',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.tickers'), (SELECT count(*) FROM clean.tickers)),
        ('clean.facts_latest',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.facts_latest'),
         (SELECT count(*) FROM clean.facts_latest)),
        ('clean.facts_original',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.facts_original'),
         (SELECT count(*) FROM clean.facts_original)),
        ('clean.financials_latest',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.financials_latest'),
         (SELECT count(*) FROM clean.financials_latest)),
        ('clean.financials_original',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.financials_original'),
         (SELECT count(*) FROM clean.financials_original)),
        ('clean.ticker_bridge',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.ticker_bridge'),
         (SELECT count(*) FROM clean.ticker_bridge)),
        ('clean.filing_flags',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.filing_flags'),
         (SELECT count(*) FROM clean.filing_flags)),
        ('clean.v_filings',
         (SELECT rows_kept FROM t WHERE table_name = 'clean.v_filings'),
         (SELECT count(*) FROM clean.v_filings)),
        ('clean.rejects (validate stage)',
         (SELECT sum(rows_rejected) FROM t WHERE script = '06_validate.sql'),
         (SELECT count(*) FROM clean.rejects WHERE stage = 'validate'))
    ) AS l (description, expected, actual)
)
SELECT check_type, description, expected, actual, expected - actual
FROM checks;

-- Checks run = checks with zero unexplained rows + checks with a gap or a missing stage
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '06_validate.sql',
    'validate',
    'clean.reconciliation',
    count(*),
    count(*) FILTER (WHERE unexplained = 0),
    0,
    count(*) FILTER (WHERE unexplained IS DISTINCT FROM 0)
FROM clean.reconciliation;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.reconciliation;
