-- 02_discover.sql: profile the staging table before any cleaning.
-- Read-only: SELECT queries only; nothing is created or changed.
-- Findings and the decisions they lead to are recorded in docs/discovery.md
-- Run from the repo root: psql -d filing_signals -f sql/02_discover.sql

\set ON_ERROR_STOP on

-- Row counts and missing values

-- staging.num
SELECT count(*)                         AS total_rows,
       count(*) - count(adsh)           AS adsh_missing,
       count(*) - count(tag)            AS tag_missing,
       count(*) - count(version)        AS version_missing,
       count(*) - count(ddate)          AS ddate_missing,
       count(*) - count(qtrs)           AS qtrs_missing,
       count(*) - count(uom)            AS uom_missing,
       count(*) - count(segments)       AS segments_missing,
       count(*) - count(coreg)          AS coreg_missing,
       count(*) - count(value)          AS value_missing,
       count(*) - count(footnote)       AS footnote_missing

FROM staging.num;

-- staging.sub
SELECT count(*)                         AS total_rows,
       count(*) - count(adsh)           AS adsh_missing,
       count(*) - count(cik)            AS cik_missing,
       count(*) - count(name)           AS name_missing,
       count(*) - count(sic)            AS sic_missing,
       count(*) - count(countryba)      AS countryba_missing,
       count(*) - count(stprba)         AS stprba_missing,
       count(*) - count(cityba)         AS cityba_missing,
       count(*) - count(zipba)          AS zipba_missing,
       count(*) - count(bas1)           AS bas1_missing,
       count(*) - count(bas2)           AS bas2_missing,
       count(*) - count(baph)           AS baph_missing,
       count(*) - count(countryma)      AS countryma_missing,
       count(*) - count(stprma)         AS stprma_missing,
       count(*) - count(cityma)         AS cityma_missing,
       count(*) - count(zipma)          AS zipma_missing,
       count(*) - count(mas1)           AS mas1_missing,
       count(*) - count(mas2)           AS mas2_missing,
       count(*) - count(countryinc)     AS countryinc_missing,
       count(*) - count(stprinc)        AS stprinc_missing,
       count(*) - count(ein)            AS ein_missing,
       count(*) - count(former)         AS former_missing,
       count(*) - count(changed)        AS changed_missing,
       count(*) - count(afs)            AS afs_missing,
       count(*) - count(wksi)           AS wksi_missing,
       count(*) - count(fye)            AS fye_missing,
       count(*) - count(form)           AS form_missing,
       count(*) - count(period)         AS period_missing,
       count(*) - count(fy)             AS fy_missing,
       count(*) - count(fp)             AS fp_missing,
       count(*) - count(filed)          AS filed_missing,
       count(*) - count(accepted)       AS accepted_missing,
       count(*) - count(prevrpt)        AS prevrpt_missing,
       count(*) - count(detail)         AS detail_missing,
       count(*) - count(instance)       AS instance_missing,
       count(*) - count(nciks)          AS nciks_missing,
       count(*) - count(aciks)          AS aciks_missing

FROM staging.sub;

-- staging.pre
SELECT count(*)                         AS total_rows,
       count(*) - count(adsh)           AS adsh_missing,
       count(*) - count(report)         AS report_missing,
       count(*) - count(line)           AS line_missing,
       count(*) - count(stmt)           AS stmt_missing,
       count(*) - count(inpth)          AS inpth_missing,
       count(*) - count(rfile)          AS rfile_missing,
       count(*) - count(tag)            AS tag_missing,
       count(*) - count(version)        AS version_missing,
       count(*) - count(plabel)         AS plabel_missing,
       count(*) - count(negating)       AS negating_missing

FROM staging.pre;

-- staging.tag
SELECT count(*)                         AS total_rows,
       count(*) - count(tag)            AS tag_missing,
       count(*) - count(version)        AS version_missing,
       count(*) - count(custom)         AS custom_missing,
       count(*) - count(abstract)       AS abstract_missing,
       count(*) - count(datatype)       AS datatype_missing,
       count(*) - count(iord)           AS iord_missing,
       count(*) - count(crdr)           AS crdr_missing,
       count(*) - count(tlabel)         AS tlabel_missing,
       count(*) - count(doc)            AS doc_missing

FROM staging.tag;

-- Distinct values of form, fp, qtrs, and uom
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
ORDER BY count(*) DESC LIMIT 20;

SELECT count(DISTINCT uom) AS distinct_units
FROM staging.num;
