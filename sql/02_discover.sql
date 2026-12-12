-- 02_discover.sql: profile the staging tables before any cleaning.
-- Read-only: SELECT queries only; nothing is created or changed.
-- Findings and the decisions they lead to are recorded in docs/discovery.md.
-- Run from the repo root: psql -d filing_signals -f sql/02_discover.sql

\set ON_ERROR_STOP on


-- Row counts and missing values

-- staging.num
SELECT
    count(*)                        AS total_rows,
    count(*) - count(adsh)          AS adsh_missing,
    count(*) - count(tag)           AS tag_missing,
    count(*) - count(version)       AS version_missing,
    count(*) - count(ddate)         AS ddate_missing,
    count(*) - count(qtrs)          AS qtrs_missing,
    count(*) - count(uom)           AS uom_missing,
    count(*) - count(segments)      AS segments_missing,
    count(*) - count(coreg)         AS coreg_missing,
    count(*) - count(value)         AS value_missing,
    count(*) - count(footnote)      AS footnote_missing
FROM staging.num;

-- staging.sub
SELECT
    count(*)                        AS total_rows,
    count(*) - count(adsh)          AS adsh_missing,
    count(*) - count(cik)           AS cik_missing,
    count(*) - count(name)          AS name_missing,
    count(*) - count(sic)           AS sic_missing,
    count(*) - count(countryba)     AS countryba_missing,
    count(*) - count(stprba)        AS stprba_missing,
    count(*) - count(cityba)        AS cityba_missing,
    count(*) - count(zipba)         AS zipba_missing,
    count(*) - count(bas1)          AS bas1_missing,
    count(*) - count(bas2)          AS bas2_missing,
    count(*) - count(baph)          AS baph_missing,
    count(*) - count(countryma)     AS countryma_missing,
    count(*) - count(stprma)        AS stprma_missing,
    count(*) - count(cityma)        AS cityma_missing,
    count(*) - count(zipma)         AS zipma_missing,
    count(*) - count(mas1)          AS mas1_missing,
    count(*) - count(mas2)          AS mas2_missing,
    count(*) - count(countryinc)    AS countryinc_missing,
    count(*) - count(stprinc)       AS stprinc_missing,
    count(*) - count(ein)           AS ein_missing,
    count(*) - count(former)        AS former_missing,
    count(*) - count(changed)       AS changed_missing,
    count(*) - count(afs)           AS afs_missing,
    count(*) - count(wksi)          AS wksi_missing,
    count(*) - count(fye)           AS fye_missing,
    count(*) - count(form)          AS form_missing,
    count(*) - count(period)        AS period_missing,
    count(*) - count(fy)            AS fy_missing,
    count(*) - count(fp)            AS fp_missing,
    count(*) - count(filed)         AS filed_missing,
    count(*) - count(accepted)      AS accepted_missing,
    count(*) - count(prevrpt)       AS prevrpt_missing,
    count(*) - count(detail)        AS detail_missing,
    count(*) - count(instance)      AS instance_missing,
    count(*) - count(nciks)         AS nciks_missing,
    count(*) - count(aciks)         AS aciks_missing
FROM staging.sub;

-- staging.pre
SELECT
    count(*)                        AS total_rows,
    count(*) - count(adsh)          AS adsh_missing,
    count(*) - count(report)        AS report_missing,
    count(*) - count(line)          AS line_missing,
    count(*) - count(stmt)          AS stmt_missing,
    count(*) - count(inpth)         AS inpth_missing,
    count(*) - count(rfile)         AS rfile_missing,
    count(*) - count(tag)           AS tag_missing,
    count(*) - count(version)       AS version_missing,
    count(*) - count(plabel)        AS plabel_missing,
    count(*) - count(negating)      AS negating_missing
FROM staging.pre;

-- staging.tag
SELECT
    count(*)                        AS total_rows,
    count(*) - count(tag)           AS tag_missing,
    count(*) - count(version)       AS version_missing,
    count(*) - count(custom)        AS custom_missing,
    count(*) - count(abstract)      AS abstract_missing,
    count(*) - count(datatype)      AS datatype_missing,
    count(*) - count(iord)          AS iord_missing,
    count(*) - count(crdr)          AS crdr_missing,
    count(*) - count(tlabel)        AS tlabel_missing,
    count(*) - count(doc)           AS doc_missing
FROM staging.tag;


-- Distinct values of form, fp, qtrs and uom

SELECT form, count(*) AS filings
FROM staging.sub
GROUP BY form
ORDER BY count(*) DESC;

SELECT fp, count(*) AS filings
FROM staging.sub
GROUP BY fp
ORDER BY count(*) DESC;

SELECT qtrs, count(*) AS facts
FROM staging.num
GROUP BY qtrs
ORDER BY count(*) DESC;

SELECT uom, count(*) AS facts
FROM staging.num
GROUP BY uom
ORDER BY count(*) DESC
LIMIT 20;

SELECT count(DISTINCT uom) AS distinct_units
FROM staging.num;


-- Check assumptions against the data: CIK format, date formats and the amendment flag

-- CIK format in the filings
SELECT
    count(*) FILTER (WHERE cik ~ '^0')  AS leading_zeros,
    min(length(cik))                    AS min_length,
    max(length(cik))                    AS max_length
FROM staging.sub;

-- CIK type in the ticker file
SELECT jsonb_typeof(e -> 0) AS cik_type, count(*) AS securities
FROM staging.tickers
CROSS JOIN LATERAL jsonb_array_elements(raw -> 'data') AS e
GROUP BY jsonb_typeof(e -> 0);

-- Date formats
SELECT
    count(*) FILTER (WHERE filed !~ '^\d{8}$')   AS filed_bad,
    count(*) FILTER (WHERE period !~ '^\d{8}$')  AS period_bad
FROM staging.sub;

SELECT count(*) FILTER (WHERE ddate !~ '^\d{8}$') AS ddate_bad
FROM staging.num;

-- Amendment flag, all filings and in-scope filings
SELECT prevrpt, count(*) AS filings
FROM staging.sub
GROUP BY prevrpt
ORDER BY count(*) DESC;

SELECT prevrpt, count(*) AS filings
FROM staging.sub
WHERE form IN ('10-K', '10-Q', '10-K/A', '10-Q/A')
GROUP BY prevrpt
ORDER BY count(*) DESC;


-- Tags

-- Most-used tags
SELECT tag, count(*) AS facts
FROM staging.num
GROUP BY tag
ORDER BY count(*) DESC
LIMIT 20;

-- Custom-tag share by distinct tags
SELECT
    count(*)                                                            AS tags,
    count(*) FILTER (WHERE custom = '1')                                AS custom_tags,
    round(100.0 * count(*) FILTER (WHERE custom = '1') / count(*), 1)  AS custom_pct
FROM (SELECT DISTINCT tag, version, custom FROM staging.tag) AS t;

-- Custom-tag share by facts
SELECT count(*) AS facts, count(*) FILTER (WHERE t.custom = '1') AS custom_facts
FROM staging.num AS n
JOIN (SELECT DISTINCT tag, version, custom FROM staging.tag) AS t
    ON t.tag = n.tag AND t.version = n.version;

-- Missing definitions by tag type
SELECT custom, count(*) AS tags, count(*) - count(doc) AS doc_missing
FROM (SELECT DISTINCT tag, version, custom, doc FROM staging.tag) AS t
GROUP BY custom
ORDER BY custom;


-- Tag definitions and coverage of the 20 candidate tags

-- Definitions in the 2024 taxonomy
SELECT tag, tlabel, iord, crdr, datatype, left(doc, 120) AS doc_start
FROM (SELECT DISTINCT tag, version, tlabel, iord, crdr, datatype, doc FROM staging.tag) AS t
WHERE tag IN (
        'Revenues', 'RevenueFromContractWithCustomerExcludingAssessedTax', 'SalesRevenueNet',
        'CostOfRevenue', 'CostOfGoodsAndServicesSold', 'GrossProfit', 'OperatingIncomeLoss',
        'NetIncomeLoss', 'ProfitLoss', 'EarningsPerShareDiluted', 'Assets', 'AssetsCurrent',
        'Liabilities', 'LiabilitiesCurrent', 'StockholdersEquity',
        'StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest',
        'LiabilitiesAndStockholdersEquity', 'CashAndCashEquivalentsAtCarryingValue',
        'NetCashProvidedByUsedInOperatingActivities', 'PaymentsToAcquirePropertyPlantAndEquipment'
    )
  AND version = 'us-gaap/2024'
ORDER BY tag;

-- Consistency of the definitions across taxonomy versions
SELECT
    tag,
    count(DISTINCT version)     AS versions,
    count(DISTINCT iord)        AS iord_values,
    count(DISTINCT crdr)        AS crdr_values,
    count(DISTINCT datatype)    AS datatype_values
FROM (SELECT DISTINCT tag, version, iord, crdr, datatype FROM staging.tag) AS t
WHERE tag IN (
        'Revenues', 'RevenueFromContractWithCustomerExcludingAssessedTax', 'SalesRevenueNet',
        'CostOfRevenue', 'CostOfGoodsAndServicesSold', 'GrossProfit', 'OperatingIncomeLoss',
        'NetIncomeLoss', 'ProfitLoss', 'EarningsPerShareDiluted', 'Assets', 'AssetsCurrent',
        'Liabilities', 'LiabilitiesCurrent', 'StockholdersEquity',
        'StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest',
        'LiabilitiesAndStockholdersEquity', 'CashAndCashEquivalentsAtCarryingValue',
        'NetCashProvidedByUsedInOperatingActivities', 'PaymentsToAcquirePropertyPlantAndEquipment'
    )
  AND version LIKE 'us-gaap/%'
GROUP BY tag
ORDER BY tag;

-- Coverage: in-scope filers reporting each tag as a consolidated fact
SELECT n.tag, count(DISTINCT s.cik) AS filers, count(*) AS facts
FROM staging.num AS n
JOIN staging.sub AS s ON s.adsh = n.adsh
WHERE n.tag IN (
        'Revenues', 'RevenueFromContractWithCustomerExcludingAssessedTax', 'SalesRevenueNet',
        'CostOfRevenue', 'CostOfGoodsAndServicesSold', 'GrossProfit', 'OperatingIncomeLoss',
        'NetIncomeLoss', 'ProfitLoss', 'EarningsPerShareDiluted', 'Assets', 'AssetsCurrent',
        'Liabilities', 'LiabilitiesCurrent', 'StockholdersEquity',
        'StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest',
        'LiabilitiesAndStockholdersEquity', 'CashAndCashEquivalentsAtCarryingValue',
        'NetCashProvidedByUsedInOperatingActivities', 'PaymentsToAcquirePropertyPlantAndEquipment'
    )
  AND n.version LIKE 'us-gaap/%'
  AND s.form IN ('10-K', '10-Q', '10-K/A', '10-Q/A')
  AND n.segments IS NULL
  AND n.coreg IS NULL
GROUP BY n.tag
ORDER BY filers DESC;

-- Coverage denominator: in-scope filers
SELECT count(DISTINCT cik) AS filers
FROM staging.sub
WHERE form IN ('10-K', '10-Q', '10-K/A', '10-Q/A');


-- Prices

-- Missing values
SELECT
    count(*)                        AS total_rows,
    count(*) - count(ticker)        AS ticker_missing,
    count(*) - count(per)           AS per_missing,
    count(*) - count(date)          AS date_missing,
    count(*) - count(time)          AS time_missing,
    count(*) - count(open)          AS open_missing,
    count(*) - count(high)          AS high_missing,
    count(*) - count(low)           AS low_missing,
    count(*) - count(close)         AS close_missing,
    count(*) - count(vol)           AS vol_missing,
    count(*) - count(openint)       AS openint_missing
FROM staging.prices;

-- Date range and bad values
SELECT
    min(date)                                       AS first_date,
    max(date)                                       AS last_date,
    count(DISTINCT ticker)                          AS tickers,
    count(*) FILTER (WHERE date !~ '^\d{8}$')       AS date_bad,
    count(*) FILTER (WHERE close !~ '^[0-9.]+$')    AS close_not_number,
    count(*) FILTER (WHERE close::numeric <= 0)     AS close_zero_or_negative
FROM staging.prices;

-- SPY coverage
SELECT
    min(date)                                                           AS first_date,
    max(date)                                                           AS last_date,
    count(*)                                                            AS trading_days,
    count(*) FILTER (WHERE date BETWEEN '20230101' AND '20250331')     AS days_in_window
FROM staging.prices
WHERE ticker = 'SPY.US';

-- Duplicate (ticker, date) rows
SELECT count(*) AS duplicate_pairs
FROM (
    SELECT ticker, date
    FROM staging.prices
    GROUP BY ticker, date
    HAVING count(*) > 1
) AS d;

-- Rows outside the analysis window
SELECT
    count(*)                                                            AS total_rows,
    count(*) FILTER (WHERE date < '20220101')                           AS before_window,
    count(*) FILTER (WHERE date BETWEEN '20220101' AND '20251231')     AS in_window,
    count(*) FILTER (WHERE date > '20251231')                           AS after_window
FROM staging.prices;


-- Ticker bridge and industry codes

-- In-scope filers with a ticker in the SEC file
SELECT
    count(DISTINCT s.cik)                                       AS filers,
    count(DISTINCT s.cik) FILTER (WHERE t.cik IS NOT NULL)      AS with_ticker
FROM staging.sub AS s
LEFT JOIN (
    SELECT DISTINCT e ->> 0 AS cik
    FROM staging.tickers
    CROSS JOIN LATERAL jsonb_array_elements(raw -> 'data') AS e
) AS t ON t.cik = s.cik
WHERE s.form IN ('10-K', '10-Q', '10-K/A', '10-Q/A');

-- SEC tickers with Stooq prices, after removing .US
SELECT count(*) AS sec_tickers, count(p.ticker) AS with_prices
FROM (
    SELECT DISTINCT e ->> 2 AS ticker
    FROM staging.tickers
    CROSS JOIN LATERAL jsonb_array_elements(raw -> 'data') AS e
) AS t
LEFT JOIN (
    SELECT DISTINCT regexp_replace(ticker, '\.US$', '') AS ticker
    FROM staging.prices
) AS p ON p.ticker = t.ticker;

-- SIC codes: filers without one, and SPACs
SELECT
    count(DISTINCT cik)                                     AS filers,
    count(DISTINCT cik) FILTER (WHERE sic IS NULL)          AS no_sic,
    count(DISTINCT cik) FILTER (WHERE sic = '6770')         AS spacs
FROM staging.sub
WHERE form IN ('10-K', '10-Q', '10-K/A', '10-Q/A');
