-- build_fixture.sql: write a small, reproducible copy of the source files to fixtures/raw/ for continuous
-- integration. SEC filings and tickers are real, for 25 companies chosen by fixed rules; prices are
-- synthetic.
-- Reads the full staging and clean tables, so run it after 01_load.sql through 07_publish.sql.
-- Run from the repo root: psql -d filing_signals -f sql/fixture/build_fixture.sql

\set ON_ERROR_STOP on

-- The companies: two with priced tickers per industry, and one or more for each special case the pipeline
-- handles (no ticker, a ticker without prices, a SPAC, an amended filing, a validation failure, no SIC code)
CREATE TEMP TABLE fixture_ciks AS
WITH per_company AS (
    SELECT
        cik,
        min(division)                                   AS division,
        bool_or(is_spac)                                AS spac,
        bool_or(ticker IS NOT NULL)                     AS priced,
        bool_or(is_amended)                             AS amended,
        bool_or(failed_validation)                      AS failed,
        count(*) FILTER (WHERE reason_60 = 'ok')        AS ok_returns,
        count(*)                                        AS filings
    FROM reporting.filing_returns
    GROUP BY cik
),
picks (cik, reason) AS (
    SELECT cik, 'priced, ' || division
    FROM (
        SELECT cik, division, ROW_NUMBER() OVER (PARTITION BY division ORDER BY ok_returns DESC, cik) AS rn
        FROM per_company
        WHERE priced AND NOT spac AND division <> 'Unclassified'
    ) AS ranked
    WHERE rn <= 2
    UNION ALL
    SELECT cik, 'no ticker'
    FROM (
        SELECT cik FROM per_company
        WHERE cik NOT IN (SELECT cik FROM clean.tickers) AND division <> 'Unclassified'
        ORDER BY filings DESC, cik LIMIT 3
    ) AS t
    UNION ALL
    SELECT cik, 'ticker without prices'
    FROM (
        SELECT cik FROM per_company
        WHERE NOT priced AND cik IN (SELECT cik FROM clean.tickers)
        ORDER BY filings DESC, cik LIMIT 1
    ) AS t
    UNION ALL
    SELECT cik, 'SPAC'
    FROM (SELECT cik FROM per_company WHERE spac AND priced ORDER BY ok_returns DESC, cik LIMIT 1) AS t
    UNION ALL
    SELECT cik, 'amended'
    FROM (
        SELECT cik FROM per_company
        WHERE amended AND priced AND NOT spac
        ORDER BY ok_returns DESC, cik LIMIT 1
    ) AS t
    UNION ALL
    SELECT cik, 'failed validation'
    FROM (
        SELECT cik FROM per_company
        WHERE failed AND priced AND NOT spac
        ORDER BY ok_returns DESC, cik LIMIT 1
    ) AS t
    UNION ALL
    SELECT cik, 'no SIC code'
    FROM (SELECT cik FROM per_company WHERE division = 'Unclassified' ORDER BY filings DESC, cik LIMIT 1) AS t
)
SELECT DISTINCT ON (cik) cik, reason
FROM picks
ORDER BY cik, reason;

-- The facts kept: every consolidated fact of a mapped tag, a fixed sample of ten other consolidated facts per
-- filing (so custom-tag shares exist), and five segment facts of mapped tags per filing (so the consolidated
-- filter has something to remove). md5 orders the samples, so every run keeps the same rows.
CREATE TEMP TABLE fixture_num AS
SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote, source_quarter
FROM (
    SELECT
        n.*,
        CASE
            WHEN n.segments IS NULL AND n.coreg IS NULL AND m.tag IS NOT NULL THEN 'mapped'
            WHEN n.segments IS NULL AND n.coreg IS NULL                       THEN 'other'
            WHEN m.tag IS NOT NULL                                            THEN 'segment'
        END AS kind,
        ROW_NUMBER() OVER (
            PARTITION BY n.source_quarter, n.adsh,
                (n.segments IS NULL AND n.coreg IS NULL), (m.tag IS NOT NULL)
            ORDER BY md5(n.tag || n.version || n.ddate || n.qtrs || n.uom || coalesce(n.segments, '')
                || coalesce(n.coreg, ''))
        ) AS rn
    FROM staging.num AS n
    JOIN staging.sub AS s ON s.adsh = n.adsh AND s.source_quarter = n.source_quarter
    LEFT JOIN (SELECT DISTINCT tag FROM clean.tag_map) AS m ON m.tag = n.tag
    WHERE s.cik::bigint IN (SELECT cik FROM fixture_ciks)
) AS ranked
WHERE kind = 'mapped'
   OR (kind = 'other' AND rn <= 10)
   OR (kind = 'segment' AND rn <= 5);

-- Presentation rows and tag definitions for the kept facts only
CREATE TEMP TABLE fixture_pre AS
SELECT
    p.adsh, p.report, p.line, p.stmt, p.inpth, p.rfile, p.tag, p.version, p.plabel, p.negating,
    p.source_quarter
FROM staging.pre AS p
WHERE EXISTS (
    SELECT 1 FROM fixture_num AS n
    WHERE n.source_quarter = p.source_quarter AND n.adsh = p.adsh AND n.tag = p.tag AND n.version = p.version
);

CREATE TEMP TABLE fixture_tag AS
SELECT t.tag, t.version, t.custom, t.abstract, t.datatype, t.iord, t.crdr, t.tlabel, t.doc, t.source_quarter
FROM staging.tag AS t
WHERE EXISTS (
    SELECT 1 FROM fixture_num AS n
    WHERE n.source_quarter = t.source_quarter AND n.tag = t.tag AND n.version = t.version
);

-- Synthetic prices on the real trading calendar for 2022 to 2025: a random walk per ticker, drawn from md5
-- hashes of the ticker and date so every run gives the same files. Tickers of the "ticker without prices"
-- company get none. One ticker loses three trading days (a gap) and one jumps 80% in a day (an outlier).
CREATE TEMP TABLE fixture_prices AS
WITH tickers AS (
    SELECT t.ticker
    FROM clean.tickers AS t
    JOIN fixture_ciks AS f ON f.cik = t.cik
    WHERE f.reason <> 'ticker without prices'
    UNION
    SELECT 'SPY'
),
special AS (
    SELECT
        (SELECT min(ticker) FROM tickers WHERE ticker <> 'SPY') AS gap_ticker,
        (SELECT max(ticker) FROM tickers WHERE ticker <> 'SPY') AS jump_ticker
),
calendar AS (
    SELECT date FROM clean.prices WHERE ticker = 'SPY'
),
draws AS (
    SELECT
        t.ticker,
        c.date,
        (
            ('x' || substr(md5(t.ticker || c.date || 'a'), 1, 8))::bit(32)::bigint
          + ('x' || substr(md5(t.ticker || c.date || 'b'), 1, 8))::bit(32)::bigint
          + ('x' || substr(md5(t.ticker || c.date || 'c'), 1, 8))::bit(32)::bigint
          + ('x' || substr(md5(t.ticker || c.date || 'd'), 1, 8))::bit(32)::bigint
        ) / 4294967296.0 - 2.0 AS z
    FROM tickers AS t
    CROSS JOIN calendar AS c
),
walks AS (
    SELECT
        d.ticker,
        d.date,
        d.z,
        50 * exp(sum(CASE WHEN d.ticker = 'SPY' THEN 0.0004 + 0.017 * d.z ELSE 0.0002 + 0.035 * d.z END)
            OVER (PARTITION BY d.ticker ORDER BY d.date))
        * CASE WHEN d.ticker = s.jump_ticker AND d.date >= DATE '2024-06-03' THEN 1.8 ELSE 1 END AS close
    FROM draws AS d
    CROSS JOIN special AS s
)
SELECT
    w.ticker || '.US'                                       AS "<TICKER>",
    'D'                                                     AS "<PER>",
    to_char(w.date, 'YYYYMMDD')                             AS "<DATE>",
    '000000'                                                AS "<TIME>",
    round(w.close * (1 - 0.004 * w.z), 4)                   AS "<OPEN>",
    round(w.close * (1 + 0.006 + 0.002 * abs(w.z)), 4)      AS "<HIGH>",
    round(w.close * (1 - 0.006 - 0.002 * abs(w.z)), 4)      AS "<LOW>",
    round(w.close, 4)                                       AS "<CLOSE>",
    round(1000000 * (2.5 + w.z), 2)                         AS "<VOL>",
    0                                                       AS "<OPENINT>"
FROM walks AS w
CROSS JOIN special AS s
WHERE NOT (w.ticker = s.gap_ticker AND w.date IN (DATE '2023-07-10', DATE '2023-07-11', DATE '2023-07-12'));

-- Write the files in the same layout and format as data/raw/
\! mkdir -p fixtures/raw/tickers fixtures/raw/stooq/d_us_txt/data/daily/us/fixture

-- 2023q1
\! mkdir -p fixtures/raw/sec/2023q1
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2023q1' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2023q1/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2023q1' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2023q1/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2023q1' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2023q1/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2023q1' ORDER BY tag, version) TO 'fixtures/raw/sec/2023q1/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- 2023q2
\! mkdir -p fixtures/raw/sec/2023q2
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2023q2' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2023q2/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2023q2' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2023q2/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2023q2' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2023q2/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2023q2' ORDER BY tag, version) TO 'fixtures/raw/sec/2023q2/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- 2023q3
\! mkdir -p fixtures/raw/sec/2023q3
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2023q3' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2023q3/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2023q3' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2023q3/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2023q3' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2023q3/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2023q3' ORDER BY tag, version) TO 'fixtures/raw/sec/2023q3/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- 2023q4
\! mkdir -p fixtures/raw/sec/2023q4
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2023q4' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2023q4/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2023q4' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2023q4/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2023q4' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2023q4/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2023q4' ORDER BY tag, version) TO 'fixtures/raw/sec/2023q4/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- 2024q1
\! mkdir -p fixtures/raw/sec/2024q1
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2024q1' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2024q1/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2024q1' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2024q1/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2024q1' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2024q1/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2024q1' ORDER BY tag, version) TO 'fixtures/raw/sec/2024q1/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- 2024q2
\! mkdir -p fixtures/raw/sec/2024q2
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2024q2' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2024q2/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2024q2' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2024q2/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2024q2' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2024q2/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2024q2' ORDER BY tag, version) TO 'fixtures/raw/sec/2024q2/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- 2024q3
\! mkdir -p fixtures/raw/sec/2024q3
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2024q3' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2024q3/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2024q3' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2024q3/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2024q3' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2024q3/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2024q3' ORDER BY tag, version) TO 'fixtures/raw/sec/2024q3/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- 2024q4
\! mkdir -p fixtures/raw/sec/2024q4
\copy (SELECT adsh, cik, name, sic, countryba, stprba, cityba, zipba, bas1, bas2, baph, countryma, stprma, cityma, zipma, mas1, mas2, countryinc, stprinc, ein, former, changed, afs, wksi, fye, form, period, fy, fp, filed, accepted, prevrpt, detail, instance, nciks, aciks FROM staging.sub WHERE source_quarter = '2024q4' AND cik::bigint IN (SELECT cik FROM fixture_ciks) ORDER BY adsh) TO 'fixtures/raw/sec/2024q4/sub.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, tag, version, ddate, qtrs, uom, segments, coreg, value, footnote FROM fixture_num WHERE source_quarter = '2024q4' ORDER BY adsh, tag, version, ddate, qtrs, uom, segments, coreg) TO 'fixtures/raw/sec/2024q4/num.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT adsh, report, line, stmt, inpth, rfile, tag, version, plabel, negating FROM fixture_pre WHERE source_quarter = '2024q4' ORDER BY adsh, report::int, line::int) TO 'fixtures/raw/sec/2024q4/pre.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')
\copy (SELECT tag, version, custom, abstract, datatype, iord, crdr, tlabel, doc FROM fixture_tag WHERE source_quarter = '2024q4' ORDER BY tag, version) TO 'fixtures/raw/sec/2024q4/tag.txt' WITH (FORMAT csv, DELIMITER E'\t', HEADER true, QUOTE '"')

-- The ticker file: the fixture companies' entries, written compactly like the SEC's file, which 01_load.sql
-- counts by its "],[" separators
\copy (SELECT '{"fields":["cik","name","ticker","exchange"],"data":[' || string_agg('[' || t.cik || ',' || to_json(t.name)::text || ',' || to_json(t.ticker)::text || ',' || coalesce(to_json(t.exchange)::text, 'null') || ']', ',' ORDER BY t.ticker) || ']}' FROM clean.tickers AS t WHERE t.cik IN (SELECT cik FROM fixture_ciks)) TO 'fixtures/raw/tickers/company_tickers_exchange.json'

-- Prices, one file with a Stooq-style header
\copy (SELECT * FROM fixture_prices ORDER BY "<TICKER>", "<DATE>") TO 'fixtures/raw/stooq/d_us_txt/data/daily/us/fixture/prices.txt' WITH (FORMAT csv, HEADER true)

-- What was written
SELECT reason, count(*) AS companies FROM fixture_ciks GROUP BY reason ORDER BY reason;
SELECT
    (SELECT count(*) FROM fixture_num)                      AS num_rows,
    (SELECT count(*) FROM fixture_pre)                      AS pre_rows,
    (SELECT count(*) FROM fixture_tag)                      AS tag_rows,
    (SELECT count(DISTINCT "<TICKER>") FROM fixture_prices) AS price_tickers,
    (SELECT count(*) FROM fixture_prices)                   AS price_rows;
