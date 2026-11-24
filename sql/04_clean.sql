-- 04_clean.sql: deduplicate the metric facts into latest and original versions,
-- derive Q4, pivot to one row per company per period, and check data quality.
-- Reads clean.v_facts and clean.prices, built by 03_structure.sql.
-- Run from the repo root: psql -d filing_signals -f sql/04_clean.sql

\set ON_ERROR_STOP on
\timing on

-- Drop deduplicated fact tables
DROP TABLE IF EXISTS clean.facts_latest;
DROP TABLE IF EXISTS clean.facts_original;

-- clean.facts_latest: one value per company, metric and period, from the newest filing
CREATE TABLE clean.facts_latest (
    cik                 BIGINT                      NOT NULL,
    metric              TEXT COLLATE "C"            NOT NULL,
    ddate               DATE                        NOT NULL,
    qtrs                SMALLINT                    NOT NULL,
    value               NUMERIC                     NOT NULL,
    adsh                TEXT COLLATE "C"            NOT NULL,
    form                TEXT COLLATE "C"            NOT NULL,
    fy                  SMALLINT                    NOT NULL,
    fp                  TEXT COLLATE "C"            NOT NULL,
    period              DATE                        NOT NULL,
    filed               DATE                        NOT NULL,
    sic                 SMALLINT                    NULL,
    tag                 TEXT COLLATE "C"            NOT NULL,
    priority            SMALLINT                    NOT NULL,
    includes_nci        BOOLEAN                     NOT NULL,
    PRIMARY KEY (cik, metric, ddate, qtrs)
);

-- Keep one fact per value: the newest filing, primary tag first
BEGIN;

-- Number each value's facts from the newest filing down, primary tag first; keep number 1
INSERT INTO clean.facts_latest (cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci)
SELECT cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci
FROM (
    SELECT cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci,
           ROW_NUMBER() OVER (PARTITION BY cik, metric, ddate, qtrs
                              ORDER BY filed DESC, adsh DESC, priority) AS rn
    FROM clean.v_facts
) AS ranked
WHERE rn = 1;

-- Facts in = kept + filtered (duplicates of a value kept elsewhere)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '04_clean.sql', 'clean', 'clean.facts_latest', (SELECT count(*) FROM clean.v_facts), (SELECT count(*) FROM clean.facts_latest), 0, (SELECT count(*) FROM clean.v_facts) - (SELECT count(*) FROM clean.facts_latest);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.facts_latest;

-- clean.facts_original: one value per company, metric and period, from the first filing
CREATE TABLE clean.facts_original (
    cik                 BIGINT                      NOT NULL,
    metric              TEXT COLLATE "C"            NOT NULL,
    ddate               DATE                        NOT NULL,
    qtrs                SMALLINT                    NOT NULL,
    value               NUMERIC                     NOT NULL,
    adsh                TEXT COLLATE "C"            NOT NULL,
    form                TEXT COLLATE "C"            NOT NULL,
    fy                  SMALLINT                    NOT NULL,
    fp                  TEXT COLLATE "C"            NOT NULL,
    period              DATE                        NOT NULL,
    filed               DATE                        NOT NULL,
    sic                 SMALLINT                    NULL,
    tag                 TEXT COLLATE "C"            NOT NULL,
    priority            SMALLINT                    NOT NULL,
    includes_nci        BOOLEAN                     NOT NULL,
    PRIMARY KEY (cik, metric, ddate, qtrs)
);

-- Keep one fact per value: from the first filing, primary tag first
BEGIN;

-- Number each value's facts from the first filing up, primary tag first; keep number 1
INSERT INTO clean.facts_original (cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci)
SELECT cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci
FROM (
    SELECT cik, metric, ddate, qtrs, value, adsh, form, fy, fp, period, filed, sic, tag, priority, includes_nci,
           ROW_NUMBER() OVER (PARTITION BY cik, metric, ddate, qtrs
                              ORDER BY filed ASC, adsh ASC, priority) AS rn
    FROM clean.v_facts
) AS ranked
WHERE rn = 1;

-- Facts in = kept + filtered (duplicates of a value kept elsewhere)
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '04_clean.sql', 'clean', 'clean.facts_original', (SELECT count(*) FROM clean.v_facts), (SELECT count(*) FROM clean.facts_original), 0, (SELECT count(*) FROM clean.v_facts) - (SELECT count(*) FROM clean.facts_original);

COMMIT;

-- Gather statistics for the planner
ANALYZE clean.facts_original;