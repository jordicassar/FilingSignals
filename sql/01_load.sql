-- 01_load.sql: load the raw SEC, ticker and Stooq files into all-text staging tables.
-- Typing and checks happen in 03_structure.sql.
-- Re-runnable: the tables are dropped and recreated on each run.
-- Run from the repo root: psql -d filing_signals -f sql/01_load.sql

\set ON_ERROR_STOP on


-- staging.tickers: the SEC ticker file, one JSON document in a single row
DROP TABLE IF EXISTS staging.tickers;
CREATE UNLOGGED TABLE staging.tickers (
    raw             JSONB
);

-- Expected securities: one more than the number of "],[" separators
\set ticker_rows `LC_ALL=C grep -o '\],\[' data/raw/tickers/company_tickers_exchange.json | wc -l`

BEGIN;

\copy staging.tickers (raw) FROM 'data/raw/tickers/company_tickers_exchange.json' WITH (FORMAT csv, DELIMITER E'\x02', QUOTE E'\x01')

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tickers', :ticker_rows + 1, jsonb_array_length(raw -> 'data'), 0, 0
FROM staging.tickers;

COMMIT;


-- SEC staging tables: every column is text; identifiers use COLLATE "C" for fast indexes
DROP TABLE IF EXISTS staging.num;
CREATE UNLOGGED TABLE staging.num (
    adsh            TEXT COLLATE "C",
    tag             TEXT COLLATE "C",
    version         TEXT COLLATE "C",
    ddate           TEXT,
    qtrs            TEXT,
    uom             TEXT COLLATE "C",
    segments        TEXT,
    coreg           TEXT,
    value           TEXT,
    footnote        TEXT,
    source_quarter  TEXT
);

DROP TABLE IF EXISTS staging.pre;
CREATE UNLOGGED TABLE staging.pre (
    adsh            TEXT COLLATE "C",
    report          TEXT,
    line            TEXT,
    stmt            TEXT,
    inpth           TEXT,
    rfile           TEXT,
    tag             TEXT COLLATE "C",
    version         TEXT COLLATE "C",
    plabel          TEXT,
    negating        TEXT,
    source_quarter  TEXT
);

DROP TABLE IF EXISTS staging.tag;
CREATE UNLOGGED TABLE staging.tag (
    tag             TEXT COLLATE "C",
    version         TEXT COLLATE "C",
    custom          TEXT,
    abstract        TEXT,
    datatype        TEXT,
    iord            TEXT,
    crdr            TEXT,
    tlabel          TEXT,
    doc             TEXT,
    source_quarter  TEXT
);

DROP TABLE IF EXISTS staging.sub;
CREATE UNLOGGED TABLE staging.sub (
    adsh            TEXT COLLATE "C",
    cik             TEXT COLLATE "C",
    name            TEXT,
    sic             TEXT,
    countryba       TEXT,
    stprba          TEXT,
    cityba          TEXT,
    zipba           TEXT,
    bas1            TEXT,
    bas2            TEXT,
    baph            TEXT,
    countryma       TEXT,
    stprma          TEXT,
    cityma          TEXT,
    zipma           TEXT,
    mas1            TEXT,
    mas2            TEXT,
    countryinc      TEXT,
    stprinc         TEXT,
    ein             TEXT,
    former          TEXT,
    changed         TEXT,
    afs             TEXT,
    wksi            TEXT,
    fye             TEXT,
    form            TEXT COLLATE "C",
    period          TEXT,
    fy              TEXT,
    fp              TEXT COLLATE "C",
    filed           TEXT,
    accepted        TEXT,
    prevrpt         TEXT,
    detail          TEXT,
    instance        TEXT,
    nciks           TEXT,
    aciks           TEXT,
    source_quarter  TEXT
);


-- 2023q1: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2023q1/num.txt`
\set sub_lines `wc -l < data/raw/sec/2023q1/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2023q1/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2023q1/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2023q1';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2023q1/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2023q1';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2023q1/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2023q1';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2023q1/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2023q1';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2023q1/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2023q1';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2023q1';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2023q1';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2023q1';

COMMIT;

-- 2023q2: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2023q2/num.txt`
\set sub_lines `wc -l < data/raw/sec/2023q2/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2023q2/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2023q2/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2023q2';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2023q2/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2023q2';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2023q2/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2023q2';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2023q2/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2023q2';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2023q2/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2023q2';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2023q2';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2023q2';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2023q2';

COMMIT;

-- 2023q3: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2023q3/num.txt`
\set sub_lines `wc -l < data/raw/sec/2023q3/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2023q3/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2023q3/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2023q3';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2023q3/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2023q3';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2023q3/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2023q3';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2023q3/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2023q3';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2023q3/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2023q3';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2023q3';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2023q3';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2023q3';

COMMIT;

-- 2023q4: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2023q4/num.txt`
\set sub_lines `wc -l < data/raw/sec/2023q4/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2023q4/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2023q4/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2023q4';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2023q4/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2023q4';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2023q4/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2023q4';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2023q4/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2023q4';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2023q4/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2023q4';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2023q4';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2023q4';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2023q4';

COMMIT;

-- 2024q1: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2024q1/num.txt`
\set sub_lines `wc -l < data/raw/sec/2024q1/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2024q1/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2024q1/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2024q1';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2024q1/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2024q1';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2024q1/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2024q1';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2024q1/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2024q1';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2024q1/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2024q1';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2024q1';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2024q1';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2024q1';

COMMIT;

-- 2024q2: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2024q2/num.txt`
\set sub_lines `wc -l < data/raw/sec/2024q2/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2024q2/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2024q2/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2024q2';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2024q2/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2024q2';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2024q2/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2024q2';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2024q2/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2024q2';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2024q2/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2024q2';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2024q2';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2024q2';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2024q2';

COMMIT;

-- 2024q3: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2024q3/num.txt`
\set sub_lines `wc -l < data/raw/sec/2024q3/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2024q3/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2024q3/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2024q3';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2024q3/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2024q3';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2024q3/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2024q3';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2024q3/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2024q3';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2024q3/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2024q3';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2024q3';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2024q3';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2024q3';

COMMIT;

-- 2024q4: count each file's lines, load the four files, and reconcile each against its file
\set num_lines `wc -l < data/raw/sec/2024q4/num.txt`
\set sub_lines `wc -l < data/raw/sec/2024q4/sub.txt`
\set pre_lines `wc -l < data/raw/sec/2024q4/pre.txt`
\set tag_lines `wc -l < data/raw/sec/2024q4/tag.txt`

BEGIN;

ALTER TABLE staging.sub ALTER COLUMN source_quarter SET DEFAULT '2024q4';
\copy staging.sub (adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks) FROM 'data/raw/sec/2024q4/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.pre ALTER COLUMN source_quarter SET DEFAULT '2024q4';
\copy staging.pre (adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating) FROM 'data/raw/sec/2024q4/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.tag ALTER COLUMN source_quarter SET DEFAULT '2024q4';
\copy staging.tag (tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc) FROM 'data/raw/sec/2024q4/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

ALTER TABLE staging.num ALTER COLUMN source_quarter SET DEFAULT '2024q4';
\copy staging.num (adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote) FROM 'data/raw/sec/2024q4/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- Rows in = data lines in the file (lines minus the header) = rows loaded
INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.sub', :sub_lines - 1, count(*), 0, 0
FROM staging.sub
WHERE source_quarter = '2024q4';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.pre', :pre_lines - 1, count(*), 0, 0
FROM staging.pre
WHERE source_quarter = '2024q4';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.tag', :tag_lines - 1, count(*), 0, 0
FROM staging.tag
WHERE source_quarter = '2024q4';

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.num', :num_lines - 1, count(*), 0, 0
FROM staging.num
WHERE source_quarter = '2024q4';

COMMIT;

-- All quarters are loaded: remove the per-quarter default
ALTER TABLE staging.sub ALTER COLUMN source_quarter DROP DEFAULT;
ALTER TABLE staging.pre ALTER COLUMN source_quarter DROP DEFAULT;
ALTER TABLE staging.tag ALTER COLUMN source_quarter DROP DEFAULT;
ALTER TABLE staging.num ALTER COLUMN source_quarter DROP DEFAULT;


-- staging.prices: Stooq daily prices, one file per ticker, each with its own header
DROP TABLE IF EXISTS staging.prices;
CREATE UNLOGGED TABLE staging.prices (
    ticker          TEXT COLLATE "C",
    per             TEXT,
    date            TEXT COLLATE "C",
    time            TEXT,
    open            TEXT,
    high            TEXT,
    low             TEXT,
    close           TEXT,
    vol             TEXT,
    openint         TEXT
);

-- Expected rows: all lines minus one header per non-empty file
\set price_lines `find data/raw/stooq/d_us_txt -type f -name '*.txt' -exec cat {} + | wc -l`
\set price_files `find data/raw/stooq/d_us_txt -type f -name '*.txt' -size +0 | wc -l`

BEGIN;

-- awk "FNR>1" drops the first line (the header) of each file
\copy staging.prices FROM PROGRAM 'find data/raw/stooq/d_us_txt -type f -name "*.txt" -exec awk "FNR>1" {} +' WITH (FORMAT csv)

INSERT INTO clean.audit_log (script, stage, table_name, rows_in, rows_kept, rows_rejected, rows_filtered)
SELECT '01_load.sql', 'load', 'staging.prices', :price_lines - :price_files, count(*), 0, 0
FROM staging.prices;

COMMIT;


-- Indexes for discovery and structure, then statistics for the planner
\timing on
CREATE INDEX ON staging.num (adsh);
CREATE INDEX ON staging.num (tag, version);
CREATE INDEX ON staging.sub (adsh);

ANALYZE staging.sub, staging.num, staging.pre, staging.tag, staging.tickers, staging.prices;
