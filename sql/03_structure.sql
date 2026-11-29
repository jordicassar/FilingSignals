-- 03_structure.sql: convert the all-text staging tables into typed, constrained
-- tables in the clean schema, and build the metric dictionary, tag map and facts view.
-- Every staging row is kept, rejected to clean.rejects with a reason, or filtered
-- and counted in clean.audit_log.
-- Run from the repo root: psql -d filing_signals -f sql/03_structure.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's objects, dependents first: v_facts reads several tables, tag_map depends
-- on tag and metric_dictionary, num on sub
-- CASCADE also drops later scripts' views that read these tables; re-run those scripts afterwards
DROP VIEW IF EXISTS clean.v_facts CASCADE;
DROP TABLE IF EXISTS clean.tag_map CASCADE;
DROP TABLE IF EXISTS clean.num CASCADE;
DROP TABLE IF EXISTS clean.sub CASCADE;
DROP TABLE IF EXISTS clean.tag CASCADE;
DROP TABLE IF EXISTS clean.tickers CASCADE;
DROP TABLE IF EXISTS clean.prices CASCADE;
DROP TABLE IF EXISTS clean.metric_dictionary CASCADE;
DROP TABLE IF EXISTS clean.sic_division CASCADE;


-- clean.sub: in-scope filings, one row per filing
CREATE TABLE clean.sub (
    adsh            TEXT COLLATE "C"    PRIMARY KEY CHECK (adsh ~ '^\d{10}-\d{2}-\d{6}$'),
    cik             BIGINT              NOT NULL CHECK (cik BETWEEN 1 AND 9999999999),
    name            TEXT                NOT NULL,
    sic             SMALLINT            NULL,
    form            TEXT COLLATE "C"    NOT NULL CHECK (form IN ('10-K', '10-Q', '10-K/A', '10-Q/A')),
    period          DATE                NOT NULL,
    fy              SMALLINT            NOT NULL,
    fp              TEXT COLLATE "C"    NOT NULL CHECK (fp IN ('FY', 'Q1', 'Q2', 'Q3')),
    filed           DATE                NOT NULL,
    prevrpt         BOOLEAN             NOT NULL,
    source_quarter  TEXT                NOT NULL
);

-- Check each staging row: reason is NULL when the row is clean
CREATE TEMP VIEW sub_checked AS
SELECT
    adsh,
    cik,
    name,
    sic,
    form,
    period,
    fy,
    fp,
    filed,
    prevrpt,
    source_quarter,
    CASE
        WHEN adsh IS NULL OR adsh !~ '^\d{10}-\d{2}-\d{6}$'           THEN 'bad_adsh'
        WHEN cik IS NULL OR cik !~ '^\d{1,10}$'                       THEN 'bad_cik'
        WHEN name IS NULL                                             THEN 'missing_name'
        WHEN sic IS NOT NULL AND sic !~ '^\d{1,4}$'                   THEN 'bad_sic'
        WHEN fy IS NULL                                               THEN 'missing_fy'
        WHEN fy !~ '^\d{4}$'                                          THEN 'bad_fy'
        WHEN fp IS NULL OR fp NOT IN ('FY', 'Q1', 'Q2', 'Q3')         THEN 'bad_fp'
        WHEN period IS NULL OR NOT pg_input_is_valid(period, 'date')  THEN 'bad_period'
        WHEN filed IS NULL OR NOT pg_input_is_valid(filed, 'date')    THEN 'bad_filed'
        WHEN prevrpt IS NULL OR prevrpt NOT IN ('0', '1')             THEN 'bad_prevrpt'
        ELSE NULL
    END AS reason
FROM staging.sub;

-- Route each in-scope row: clear old rejects, write new ones, then clean rows and the audit row
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'structure' AND source_table = 'staging.sub';

-- In-scope rows that fail a check go to rejects with their reason
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT 'structure', 'staging.sub', adsh, reason, to_jsonb(c)
FROM sub_checked AS c
WHERE form IN ('10-K', '10-Q', '10-K/A', '10-Q/A') AND reason IS NOT NULL;

-- In-scope rows that pass every check, converted to their types
INSERT INTO clean.sub (adsh, cik, name, sic, form, period, fy, fp, filed, prevrpt, source_quarter)
SELECT
    adsh,
    cik::bigint,
    name,
    sic::smallint,
    form,
    period::date,
    fy::smallint,
    fp,
    filed::date,
    prevrpt = '1',
    source_quarter
FROM sub_checked
WHERE form IN ('10-K', '10-Q', '10-K/A', '10-Q/A') AND reason IS NULL;

-- Rows in = kept + rejected + filtered
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '03_structure.sql',
    'structure',
    'clean.sub',
    count(*),
    (SELECT count(*) FROM clean.sub),
    count(*) FILTER (WHERE form IN ('10-K', '10-Q', '10-K/A', '10-Q/A') AND reason IS NOT NULL),
    count(*) FILTER (WHERE form NOT IN ('10-K', '10-Q', '10-K/A', '10-Q/A'))
FROM sub_checked;

COMMIT;


-- clean.num: facts of the in-scope filings
CREATE TABLE clean.num (
    adsh            TEXT COLLATE "C"    NOT NULL,
    tag             TEXT COLLATE "C"    NOT NULL,
    version         TEXT COLLATE "C"    NOT NULL,
    ddate           DATE                NOT NULL,
    qtrs            SMALLINT            NOT NULL CHECK (qtrs >= 0),
    uom             TEXT COLLATE "C"    NOT NULL,
    segments        TEXT                NULL,
    coreg           TEXT                NULL,
    value           NUMERIC             NULL,
    source_quarter  TEXT                NOT NULL
);

-- Check each staging fact: in_scope when its filing is in clean.sub;
-- reason is NULL when the fact is clean
CREATE TEMP VIEW num_checked AS
SELECT
    n.adsh,
    n.tag,
    n.version,
    n.ddate,
    n.qtrs,
    n.uom,
    n.segments,
    n.coreg,
    n.value,
    n.source_quarter,
    s.adsh IS NOT NULL AS in_scope,
    CASE
        WHEN n.tag IS NULL OR n.version IS NULL OR n.uom IS NULL                THEN 'missing_key'
        WHEN n.ddate IS NULL OR NOT pg_input_is_valid(n.ddate, 'date')          THEN 'bad_ddate'
        WHEN n.qtrs IS NULL OR n.qtrs !~ '^\d{1,4}$'                            THEN 'bad_qtrs'
        WHEN n.value IS NOT NULL AND NOT pg_input_is_valid(n.value, 'numeric')  THEN 'bad_value'
        ELSE NULL
    END AS reason
FROM staging.num AS n
LEFT JOIN clean.sub AS s ON s.adsh = n.adsh;

-- Route each fact: clear old rejects, write new ones, then clean rows and the audit row
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'structure' AND source_table = 'staging.num';

-- In-scope facts that fail a check go to rejects with their reason
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT 'structure', 'staging.num', adsh || ' ' || tag, reason, to_jsonb(c)
FROM num_checked AS c
WHERE in_scope AND reason IS NOT NULL;

-- In-scope facts that pass every check, converted to their types
INSERT INTO clean.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, source_quarter)
SELECT
    adsh,
    tag,
    version,
    ddate::date,
    qtrs::smallint,
    uom,
    segments,
    coreg,
    value::numeric,
    source_quarter
FROM num_checked
WHERE in_scope AND reason IS NULL;

-- Rows in = kept + rejected + filtered
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '03_structure.sql',
    'structure',
    'clean.num',
    count(*),
    (SELECT count(*) FROM clean.num),
    count(*) FILTER (WHERE in_scope AND reason IS NOT NULL),
    count(*) FILTER (WHERE NOT in_scope)
FROM num_checked;

-- Constraints are added after the load: validating 24M rows once is faster than row by row
ALTER TABLE clean.num ADD FOREIGN KEY (adsh) REFERENCES clean.sub (adsh);

-- One row per consolidated fact: the fact key verified in discovery
CREATE UNIQUE INDEX ON clean.num (adsh, tag, version, ddate, qtrs, uom)
WHERE segments IS NULL AND coreg IS NULL;

COMMIT;

-- Gather statistics for the planner, as after the load
ANALYZE clean.sub, clean.num;


-- clean.tag: one row per (tag, version); repeated definitions across quarters are dropped
CREATE TABLE clean.tag (
    tag             TEXT COLLATE "C"    NOT NULL,
    version         TEXT COLLATE "C"    NOT NULL,
    custom          BOOLEAN             NOT NULL,
    datatype        TEXT                NOT NULL,
    iord            TEXT COLLATE "C"    NOT NULL CHECK (iord IN ('I', 'D')),
    crdr            TEXT COLLATE "C"    NULL CHECK (crdr IN ('C', 'D')),
    tlabel          TEXT                NULL,
    doc             TEXT                NULL,
    PRIMARY KEY (tag, version)
);

-- Deduplicate definitions, then check each: reason is NULL when the definition is clean
CREATE TEMP VIEW tag_checked AS
SELECT
    tag,
    version,
    custom,
    datatype,
    iord,
    crdr,
    tlabel,
    doc,
    CASE
        WHEN tag IS NULL OR version IS NULL                 THEN 'missing_key'
        WHEN custom IS NULL OR custom NOT IN ('0', '1')     THEN 'bad_custom'
        WHEN datatype IS NULL                               THEN 'missing_datatype'
        WHEN iord IS NULL OR iord NOT IN ('I', 'D')         THEN 'bad_iord'
        WHEN crdr IS NOT NULL AND crdr NOT IN ('C', 'D')    THEN 'bad_crdr'
        ELSE NULL
    END AS reason
FROM (
    SELECT DISTINCT tag, version, custom, datatype, iord, crdr, tlabel, doc
    FROM staging.tag
) AS t;

-- Route each definition: clear old rejects, write new ones, then clean rows and the audit row
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'structure' AND source_table = 'staging.tag';

-- Definitions that fail a check go to rejects with their reason
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT 'structure', 'staging.tag', tag || ' ' || version, reason, to_jsonb(c)
FROM tag_checked AS c
WHERE reason IS NOT NULL;

-- Definitions that pass every check, one row per (tag, version)
INSERT INTO clean.tag (tag, version, custom, datatype, iord, crdr, tlabel, doc)
SELECT tag, version, custom = '1', datatype, iord, crdr, tlabel, doc
FROM tag_checked
WHERE reason IS NULL;

-- Rows in = kept + rejected + filtered (repeated definitions)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '03_structure.sql',
    'structure',
    'clean.tag',
    (SELECT count(*) FROM staging.tag),
    (SELECT count(*) FROM clean.tag),
    count(*) FILTER (WHERE reason IS NOT NULL),
    (SELECT count(*) FROM staging.tag) - count(*)
FROM tag_checked;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.tag;


-- clean.tickers: one row per security in the SEC ticker file
CREATE TABLE clean.tickers (
    ticker          TEXT COLLATE "C"    PRIMARY KEY,
    cik             BIGINT              NOT NULL CHECK (cik BETWEEN 1 AND 9999999999),
    name            TEXT                NOT NULL,
    exchange        TEXT                NULL
);

-- Unpack the ticker JSON into one row per security, then check each:
-- reason is NULL when the row is clean
CREATE TEMP VIEW tickers_checked AS
SELECT
    ticker,
    cik,
    name,
    exchange,
    CASE
        WHEN ticker IS NULL                         THEN 'missing_ticker'
        WHEN cik IS NULL OR cik !~ '^\d{1,10}$'     THEN 'bad_cik'
        WHEN name IS NULL                           THEN 'missing_name'
        ELSE NULL
    END AS reason
FROM (
    SELECT e ->> 0 AS cik, e ->> 1 AS name, e ->> 2 AS ticker, e ->> 3 AS exchange
    FROM staging.tickers
    CROSS JOIN LATERAL jsonb_array_elements(raw -> 'data') AS e
) AS t;

-- Route each security: clear old rejects, write new ones, then clean rows and the audit row
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'structure' AND source_table = 'staging.tickers';

-- Securities that fail a check go to rejects with their reason
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT 'structure', 'staging.tickers', ticker, reason, to_jsonb(c)
FROM tickers_checked AS c
WHERE reason IS NOT NULL;

-- Securities that pass every check, converted to their types
INSERT INTO clean.tickers (ticker, cik, name, exchange)
SELECT ticker, cik::bigint, name, exchange
FROM tickers_checked
WHERE reason IS NULL;

-- Rows in = kept + rejected + filtered
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '03_structure.sql',
    'structure',
    'clean.tickers',
    count(*),
    (SELECT count(*) FROM clean.tickers),
    count(*) FILTER (WHERE reason IS NOT NULL),
    0
FROM tickers_checked;

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.tickers;


-- clean.prices: 2022-2025 daily prices, ticker without the .US suffix; one row per (ticker, date)
CREATE TABLE clean.prices (
    ticker          TEXT COLLATE "C"    NOT NULL,
    date            DATE                NOT NULL,
    open            NUMERIC             NOT NULL,
    high            NUMERIC             NOT NULL,
    low             NUMERIC             NOT NULL,
    close           NUMERIC             NOT NULL CHECK (close > 0),
    volume          NUMERIC             NOT NULL CHECK (volume >= 0)
);

-- Strip the .US suffix and rename vol, then check each price row:
-- in_window marks 2022-2025; reason is NULL when the row is clean
CREATE TEMP VIEW prices_checked AS
SELECT
    ticker,
    date,
    open,
    high,
    low,
    close,
    volume,
    date BETWEEN '20220101' AND '20251231' AS in_window,
    CASE
        WHEN ticker IS NULL OR ticker = ''                               THEN 'missing_ticker'
        WHEN date IS NULL OR NOT pg_input_is_valid(date, 'date')         THEN 'bad_date'
        WHEN NOT pg_input_is_valid(open, 'numeric')
          OR NOT pg_input_is_valid(high, 'numeric')
          OR NOT pg_input_is_valid(low, 'numeric')                       THEN 'bad_price'
        WHEN close IS NULL OR NOT pg_input_is_valid(close, 'numeric')    THEN 'bad_close'
        WHEN close::numeric <= 0                                         THEN 'nonpositive_close'
        WHEN volume IS NULL OR NOT pg_input_is_valid(volume, 'numeric')  THEN 'bad_volume'
        WHEN volume::numeric < 0                                         THEN 'negative_volume'
        ELSE NULL
    END AS reason
FROM (
    SELECT regexp_replace(ticker, '\.US$', '') AS ticker, date, open, high, low, close, vol AS volume
    FROM staging.prices
) AS p;

-- Route each price row: clear old rejects, write new ones, then clean rows and the audit row
BEGIN;

-- Clear rejects from earlier runs of this step
DELETE FROM clean.rejects
WHERE stage = 'structure' AND source_table = 'staging.prices';

-- In-window rows that fail a check go to rejects with their reason
INSERT INTO clean.rejects (stage, source_table, row_key, reason, raw_row)
SELECT 'structure', 'staging.prices', ticker || ' ' || date, reason, to_jsonb(c)
FROM prices_checked AS c
WHERE in_window AND reason IS NOT NULL;

-- In-window rows that pass every check, converted to their types
INSERT INTO clean.prices (ticker, date, open, high, low, close, volume)
SELECT
    ticker,
    date::date,
    open::numeric,
    high::numeric,
    low::numeric,
    close::numeric,
    volume::numeric
FROM prices_checked
WHERE in_window AND reason IS NULL;

-- Rows in = kept + rejected + filtered (outside 2022-2025)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '03_structure.sql',
    'structure',
    'clean.prices',
    count(*),
    (SELECT count(*) FROM clean.prices),
    count(*) FILTER (WHERE in_window AND reason IS NOT NULL),
    count(*) FILTER (WHERE NOT in_window)
FROM prices_checked;

-- Primary key added after the load: one validation pass over 8.5 million rows
ALTER TABLE clean.prices ADD PRIMARY KEY (ticker, date);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.prices;


-- clean.metric_dictionary: the 15 metrics with their period type, allowed sign and expected unit
CREATE TABLE clean.metric_dictionary (
    metric          TEXT COLLATE "C"    PRIMARY KEY,
    description     TEXT                NOT NULL,
    period_type     TEXT COLLATE "C"    NOT NULL CHECK (period_type IN ('I', 'D')),
    sign_rule       TEXT COLLATE "C"    NOT NULL CHECK (sign_rule IN ('positive', 'non_negative', 'any')),
    unit            TEXT COLLATE "C"    NOT NULL
);

-- The 15 metrics from the proposal's metric dictionary
INSERT INTO clean.metric_dictionary (metric, description, period_type, sign_rule, unit) VALUES
    ('revenue',                 'Sales from normal operations',                     'D', 'non_negative', 'USD'),
    ('cost_of_revenue',         'Direct cost of goods and services sold',           'D', 'non_negative', 'USD'),
    ('gross_profit',            'Revenue minus cost of revenue',                    'D', 'any',          'USD'),
    ('operating_income',        'Profit from core operations',                      'D', 'any',          'USD'),
    ('net_income',              'Bottom-line profit or loss',                       'D', 'any',          'USD'),
    ('eps_diluted',             'Net income per diluted share',                     'D', 'any',          'USD'),
    ('total_assets',            'Everything the company owns',                      'I', 'positive',     'USD'),
    ('current_assets',          'Assets expected to turn into cash within a year',  'I', 'non_negative', 'USD'),
    ('total_liabilities',       'Everything the company owes',                      'I', 'non_negative', 'USD'),
    ('current_liabilities',     'Obligations due within a year',                    'I', 'non_negative', 'USD'),
    ('stockholders_equity',     'Assets minus liabilities, owned by shareholders',  'I', 'any',          'USD'),
    ('liabilities_and_equity',  'Balance-sheet total that must equal total assets', 'I', 'positive',     'USD'),
    ('cash',                    'Cash and cash equivalents',                        'I', 'non_negative', 'USD'),
    ('operating_cash_flow',     'Cash generated by operations',                     'D', 'any',          'USD'),
    ('capex',                   'Cash spent on property and equipment',             'D', 'non_negative', 'USD');


-- clean.sic_division: SIC code ranges and the division each belongs to
CREATE TABLE clean.sic_division (
    sic_from        SMALLINT            PRIMARY KEY,
    sic_to          SMALLINT            NOT NULL,
    division        TEXT                NOT NULL,
    CHECK (sic_from <= sic_to)
);

-- The 10 SIC division ranges from the proposal
INSERT INTO clean.sic_division (sic_from, sic_to, division) VALUES
    (100,   999,    'Agriculture, forestry, fishing'),
    (1000,  1499,   'Mining'),
    (1500,  1799,   'Construction'),
    (2000,  3999,   'Manufacturing'),
    (4000,  4999,   'Transportation, communications, utilities'),
    (5000,  5199,   'Wholesale trade'),
    (5200,  5999,   'Retail trade'),
    (6000,  6799,   'Finance, insurance, real estate'),
    (7000,  8999,   'Services'),
    (9100,  9999,   'Public administration and nonclassifiable');


-- clean.tag_map: which tags feed each metric, in priority order, for every taxonomy version
CREATE TABLE clean.tag_map (
    metric          TEXT COLLATE "C"    NOT NULL REFERENCES clean.metric_dictionary (metric),
    tag             TEXT COLLATE "C"    NOT NULL,
    version         TEXT COLLATE "C"    NOT NULL,
    priority        SMALLINT            NOT NULL CHECK (priority >= 1),
    includes_nci    BOOLEAN             NOT NULL,
    PRIMARY KEY (tag, version),
    FOREIGN KEY (tag, version) REFERENCES clean.tag (tag, version)
);

-- Type each mapping once; the join adds a row for every taxonomy version of the tag
INSERT INTO clean.tag_map (metric, tag, version, priority, includes_nci)
SELECT m.metric, t.tag, t.version, m.priority, m.includes_nci
FROM (VALUES
    ('revenue',                 'RevenueFromContractWithCustomerExcludingAssessedTax',                     1, false),
    ('revenue',                 'Revenues',                                                                2, false),
    ('cost_of_revenue',         'CostOfRevenue',                                                           1, false),
    ('cost_of_revenue',         'CostOfGoodsAndServicesSold',                                              2, false),
    ('gross_profit',            'GrossProfit',                                                             1, false),
    ('operating_income',        'OperatingIncomeLoss',                                                     1, false),
    ('net_income',              'NetIncomeLoss',                                                           1, false),
    ('net_income',              'ProfitLoss',                                                              2, true),
    ('eps_diluted',             'EarningsPerShareDiluted',                                                 1, false),
    ('total_assets',            'Assets',                                                                  1, false),
    ('current_assets',          'AssetsCurrent',                                                           1, false),
    ('total_liabilities',       'Liabilities',                                                             1, false),
    ('current_liabilities',     'LiabilitiesCurrent',                                                      1, false),
    ('stockholders_equity',     'StockholdersEquity',                                                      1, false),
    ('stockholders_equity',     'StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest',  2, true),
    ('liabilities_and_equity',  'LiabilitiesAndStockholdersEquity',                                        1, false),
    ('cash',                    'CashAndCashEquivalentsAtCarryingValue',                                   1, false),
    ('operating_cash_flow',     'NetCashProvidedByUsedInOperatingActivities',                              1, false),
    ('capex',                   'PaymentsToAcquirePropertyPlantAndEquipment',                              1, false)
) AS m (metric, tag, priority, includes_nci)
JOIN clean.tag AS t ON t.tag = m.tag AND t.version LIKE 'us-gaap/%';

-- Gather statistics on the lookup tables, so v_facts gets a good plan
ANALYZE clean.metric_dictionary, clean.sic_division, clean.tag_map;


-- clean.v_facts: consolidated facts of the 15 metrics, in the expected unit and
-- period length, with their filing
CREATE VIEW clean.v_facts AS
SELECT
    s.cik,
    s.adsh,
    s.form,
    s.fy,
    s.fp,
    s.period,
    s.filed,
    s.sic,
    tm.metric,
    n.tag,
    tm.priority,
    tm.includes_nci,
    n.ddate,
    n.qtrs,
    n.value
FROM clean.num AS n
JOIN clean.tag_map AS tm            ON tm.tag = n.tag AND tm.version = n.version
JOIN clean.metric_dictionary AS d   ON d.metric = tm.metric
JOIN clean.sub AS s                 ON s.adsh = n.adsh
WHERE n.segments IS NULL AND n.coreg IS NULL
  AND n.uom = d.unit
  AND n.value IS NOT NULL
  AND ((d.period_type = 'I' AND n.qtrs = 0) OR (d.period_type = 'D' AND n.qtrs IN (1, 3, 4)));

-- Facts in = kept + filtered (not consolidated, unmapped, other unit, no value, or other period length)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT
    '03_structure.sql',
    'structure',
    'clean.v_facts',
    (SELECT count(*) FROM clean.num),
    (SELECT count(*) FROM clean.v_facts),
    0,
    (SELECT count(*) FROM clean.num) - (SELECT count(*) FROM clean.v_facts);
