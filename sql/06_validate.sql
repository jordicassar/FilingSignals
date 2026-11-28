-- 06_validate.sql: record every validation rule, run the checks that span tables, flag the failures,
-- measure join coverage and reconcile every stage's row counts.
-- Reads the clean tables built by 03_structure.sql through 05_improve.sql.
-- Run from the repo root: psql -d filing_signals -f sql/06_validate.sql

\set ON_ERROR_STOP on
\timing on

-- Drop this script's tables
DROP TABLE IF EXISTS clean.validation_rules;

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
