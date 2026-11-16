# Discovery

Findings from profiling the raw data before any cleaning. Every number comes from `sql/02_discover.sql`, run against the staging tables loaded by `sql/01_load.sql`, unless marked as found during loading. Each section ends with the decisions it leads to in later phases.

## Contents

1. [Summary](#summary)
2. [0. Source file formats](#0-source-file-formats)
3. [1. Row counts and missing values](#1-row-counts-and-missing-values)
4. [2. Distinct values](#2-distinct-values)
5. [3. Corrections to the proposal](#3-corrections-to-the-proposal)
6. [4. Tags](#4-tags)

## Summary

- Every identifier is complete in all four SEC tables. Rejects in Phase 3 will come from bad formats and values, not missing keys.
- 49,084 of 55,635 filings (88.2%) are in scope (10-K, 10-Q and their amendments).
- More than half of all facts (53.8%) are segment breakdowns, which the consolidated filter removes.
- 1,243,800 facts (4.4%) have no value. They are treated as missing, never zero.
- Diluted EPS is stored in `USD`, not `USD/shares`, so the metric dictionary expects `USD` for every monetary metric.
- 10-Qs report Q1–Q3 only; there is no Q4 filing, so Q4 must be derived from the annual report.
- CIK is a plain number (4–7 digits, no leading zeros) in both the filings and the ticker file.
- 954 in-scope filings (1.9%) were later amended, falling from 3.4% of 2023q1 filings to 0.25% of 2024q4 filings, so the amendment flag must be compared within filing quarters.
- 97.3% of distinct tags are custom, but they carry only 8.8% of facts; nearly all missing tag definitions belong to custom tags.

---

## 0. Source file formats

Found while building `sql/01_load.sql`, and verified across all eight quarters.

| Source | Format | Notes |
|---|---|---|
| SEC `sub`, `num`, `pre`, `tag` | Tab-delimited, header row, CSV quoting | Fields containing a tab or `"` are wrapped in `"…"`, with inner quotes doubled. 110 `num.segments` values contain embedded tabs. `tag.doc` contains backslashes. `sub` contains no quotes |
| SEC tickers | One JSON document on a single line | 10,419 securities as `[cik, name, ticker, exchange]` arrays. CIKs are integers |
| Stooq prices | One comma-separated file per ticker, with its own header | 13,367 files, of which 23 are empty. Windows (CRLF) line endings. History runs from 1962; SPY covers 2005-02-25 to 2026-11-06 |

**Decisions:**
- Load SEC files with `FORMAT csv, DELIMITER E'\t', QUOTE '"'`. CSV format treats backslashes as plain text.
- Load the ticker file into a single `JSONB` column, with control characters as delimiter and quote so the whole line lands in one field.
- Strip each Stooq file's header before loading, and count expected rows as total lines minus one header per non-empty file.

---

## 1. Row counts and missing values

**Question:** how many rows does each staging table hold, and how many values are missing in each column?

I counted missing values in every column of the four SEC staging tables:

| Table | Columns | Rows |
|---|---|---|
| `sub` | 36 | 55,635 |
| `num` | 10 | 28,176,038 |
| `pre` | 10 | 6,260,136 |
| `tag` | 9 | 739,205 |

**Overall:** every identifier is complete in all four tables. No fact or filing needs rejecting for a missing key.

### `staging.sub`

| Finding | Count |
|---|---|
| Complete: `adsh`, `cik`, `name`, `form`, `filed`, `accepted`, `prevrpt` | 0 missing |
| Missing `fy` / `fp` | 3,032 / 3,034 |
| …of which in-scope filings | 1 (a 10-K) |
| Missing `period` | 6, all out of scope |
| Missing `sic` | 1,160 filings; 172 in-scope companies |

- **Fiscal year and period:** almost all filings without `fy` are out-of-scope forms that don't report a fiscal period: mainly registration statements for new securities (S-1, S-4, F-1, POS AM and their amendments, 2,675 filings) and current reports (8-K, 6-K, 248).
- **Expected gaps:** state fields are blank for foreign filers (`stprba` 6,129, `stprinc` 10,502). Second address lines (`bas2`, `mas2`) are blank on about 30,700 filings. `former` and `changed` are both blank on 23,629 filings, for companies that never changed their name. `aciks` is blank on 54,784 (98.5%), because it only applies to filings with several registrants.

**Decisions:**
- The in-scope 10-K without `fy`/`fp` goes to `rejects` with reason `missing_fy`.
- Companies without a SIC code are grouped as "Unclassified".
- Out-of-scope forms are filtered and counted in `audit_log`, not rejected.

### `staging.num`

| Finding | Rows | Share |
|---|---|---|
| Complete: `adsh`, `tag`, `version`, `ddate`, `qtrs`, `uom` | 0 missing | 0% |
| No segment (company-wide totals) | 13,031,109 | 46.2% |
| Segment breakdowns (business line, region, …) | 15,144,929 | 53.8% |
| Co-registrant facts | 327,162 | 1.2% |
| No `value` | 1,243,800 | 4.4% |
| With a footnote | 56,875 | 0.2% |

- **Segments:** a blank `segments` value is good here: it marks a company-wide total.
- **Co-registrants:** facts reported for a subsidiary filing together with its parent. A blank `coreg` means the fact belongs to the parent company.
- **Missing values:** confirms that some facts exist with no number attached.

**Decisions:**
- The consolidated filter (`segments IS NULL AND coreg IS NULL`) removes at least 53.8% of `num` before any tag mapping. These rows are counted as filtered, not rejected.
- Facts with no `value` are treated as missing, never zero, and counted separately in `audit_log`.
- Footnotes are not used in the analysis.

### `staging.pre`

| Finding | Rows |
|---|---|
| Complete: `adsh`, `report`, `line`, `inpth`, `rfile`, `tag`, `version`, `negating` | 0 missing |
| Missing `stmt` (statement type) | 916 |
| Missing `plabel` (company's label) | 1,089 |

**Decision:** no action needed. `pre` shows which statement a fact appears on, and isn't an input to the metrics.

### `staging.tag`

| Finding | Rows | Share |
|---|---|---|
| Complete: `tag`, `version`, `custom`, `abstract`, `datatype`, `iord` | 0 missing | 0% |
| Missing `crdr` (debit or credit) | 77,614 | 10.5% |
| Missing `doc` (definition) | 93,021 | 12.6% |
| Missing `tlabel` | 5 | ~0% |

- **Complete classification fields:** every tag can be classed as standard or custom, and as instant or duration, which the metric dictionary and RQ4 need.
- **`crdr`:** likely expected, since debit and credit only apply to monetary amounts, not to share counts or ratios. *To confirm by `datatype` in section 5.*
- **`doc`:** almost entirely custom tags: 93,019 of the 93,021 missing definitions (see section 4).

**Decision:** no action for Phase 3. The `crdr` and `doc` gaps are followed up in sections 4 and 5.

---

## 2. Distinct values

**Question:** which values do the categorical columns `form`, `fp`, `qtrs` and `uom` take, and how often?

### Form type (`sub.form`)

| Group | Forms | Filings |
|---|---|---|
| In scope | 10-Q 35,687 · 10-K 11,985 · 10-Q/A 762 · 10-K/A 650 | 49,084 (88.2%) |
| Foreign private issuers | 20-F, 20-F/A, 40-F, 40-F/A, 6-K, 6-K/A | 3,473 |
| Registration statements | S-1, S-4, F-1, F-4, S-11, F-3 and their amendments, POS AM | 2,877 |
| Transition reports | 10-KT, 10-QT and their amendments | 39 |
| Other | 8-K, prospectuses (424B), proxy statements, fund reports, … | 162 |

- 48 distinct forms appear in total; 44 of them are out of scope.
- Amendments are 1,412 of the in-scope filings (2.9%).
- Transition reports (10-KT, 10-QT) cover an irregular period after a change of fiscal year, so they stay out of scope with the other forms.

### Fiscal period (`sub.fp`)

| `fp` | All filings | In-scope filings |
|---|---|---|
| FY | 15,155 | 12,633 |
| Q1 | 12,411 | 12,312 |
| Q2 | 12,875 | 12,122 |
| Q3 | 12,160 | 12,016 |
| (blank) | 3,034 | 1 |

There is no `Q4`: companies file 10-Qs for the first three quarters only, and the fourth quarter is part of the annual 10-K (`FY`).

### Period length (`num.qtrs`)

| `qtrs` | Meaning | Facts | Share |
|---|---|---|---|
| 0 | Instant (a balance on a date) | 12,907,306 | 45.8% |
| 1 | One quarter | 5,818,024 | 20.6% |
| 4 | Full year | 5,111,534 | 18.1% |
| 2 | Six months, year to date | 2,206,311 | 7.8% |
| 3 | Nine months, year to date | 2,127,975 | 7.6% |
| 5 or more | Multi-year or cumulative | 4,888 | 0.02% |

- 107 distinct values appear. Everything above 4 is rare, and some values are implausible (up to 3,604 quarters), most likely cumulative "since inception" figures or tagging errors.
- Nine-month values (`qtrs = 3`) are plentiful, so Q4 can be derived as full year minus nine months.

### Unit (`num.uom`)

| Unit | Facts | Share |
|---|---|---|
| USD | 23,648,052 | 83.9% |
| shares | 2,062,461 | 7.3% |
| pure (ratios and percentages) | 1,272,621 | 4.5% |
| Foreign currencies (CAD, CNY, EUR, GBP, BRL, JPY, …) | the next largest, each under 1% | |

- 180 distinct units appear in total.
- **Diluted EPS is stored in `USD`**, not `USD/shares`: `EarningsPerShareDiluted` has 180,653 `USD` facts, and the unit `USD/shares` does not occur anywhere in `num`.

**Decisions:**
- Keep the four in-scope forms (49,084 filings); count every other form in `audit_log` as filtered, including 10-KT and 10-QT.
- In `v_facts`, use `qtrs = 0` for instant metrics, `qtrs = 1` for quarterly duration metrics and `qtrs = 4` for annual ones, and keep `qtrs = 3` only to derive Q4. Filter `qtrs = 2` and everything above 4.
- The metric dictionary expects `USD` for every monetary metric, including diluted EPS. Facts in other currencies are counted, not converted.

---

## 3. Corrections to the proposal

**Question:** do the assumptions corrected after review hold in the data: CIK format, date formats and the amendment flag?

### CIK format

| Source | Check | Result |
|---|---|---|
| `sub.cik` | Values starting with `0` | 0 |
| `sub.cik` | Length range | 4 to 7 digits |
| Ticker file | JSON type of the CIK | `number` for all 10,419 securities |

CIKs are stored as plain numbers without zero-padding on both sides, although the SEC's official format is 10 digits.

### Date formats

| Column | Values that aren't 8 digits |
|---|---|
| `sub.filed` | 0 |
| `sub.period` | 0 (plus the 6 missing values from section 1) |
| `num.ddate` | 0 |

Matching 8 digits doesn't prove a date is valid (for example `20230231`); the conversion to `DATE` in Phase 3 is the final check.

### Amendment flag (`sub.prevrpt`)

`prevrpt = 1` marks a filing that was **later amended**. It is set on the original filing, not on the amendment.

| | `prevrpt = 0` | `prevrpt = 1` |
|---|---|---|
| All filings | 53,127 | 2,508 |
| In-scope filings | 48,130 | 954 (1.9%) |

Of the 954 in-scope filings later amended, 841 are originals (424 10-Ks, 417 10-Qs) and 113 are amendments that were amended again (77 10-K/As, 36 10-Q/As).

The share later amended falls steadily with filing date, because later filings had less time to be amended before the data was captured:

| Quarter | In-scope filings | Later amended | Share |
|---|---|---|---|
| 2023q1 | 5,902 | 201 | 3.41% |
| 2023q2 | 6,928 | 196 | 2.83% |
| 2023q3 | 6,297 | 134 | 2.13% |
| 2023q4 | 6,280 | 105 | 1.67% |
| 2024q1 | 5,162 | 114 | 2.21% |
| 2024q2 | 6,635 | 141 | 2.13% |
| 2024q3 | 5,974 | 48 | 0.80% |
| 2024q4 | 5,906 | 15 | 0.25% |

**Decisions:**
- Store CIK as `BIGINT` with a range check, not as 10-digit text. A 10-digit format check would reject every row. The CIK-to-ticker bridge joins on the numeric value.
- Convert `filed`, `period` and `ddate` with `to_date(x, 'YYYYMMDD')` in Phase 3; any value that fails goes to `rejects`.
- The RQ3 amendment flag is `prevrpt = 1`, not the `/A` form types. Because the flag depends on how much time a filing had to be amended, RQ3 compares amended and non-amended filings within the same filing quarter, or limits the comparison to quarters with enough follow-up time.

---

## 4. Tags

**Question:** which tags are used most, and how much of the data relies on custom tags instead of the US-GAAP standard?

`staging.tag` holds 739,205 rows but only 694,320 distinct `(tag, version)` pairs, because each quarter's file repeats definitions. Every query below counts the distinct pairs, through a derived table. No pair changes its `custom` flag or definition between quarters.

### Most-used tags

| Tag | Facts |
|---|---|
| StockholdersEquity | 1,093,631 |
| RevenueFromContractWithCustomerExcludingAssessedTax | 790,200 |
| InvestmentOwnedAtFairValue | 724,661 |
| InvestmentOwnedAtCost | 620,443 |
| StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest | 611,948 |
| NetIncomeLoss | 561,978 |
| InvestmentOwnedBalancePrincipalAmount | 449,163 |
| InvestmentOwnedPercentOfNetAssets | 376,910 |
| InvestmentBasisSpreadVariableRate | 368,345 |
| Revenues | 364,610 |

The top 20 also include `ProfitLoss`, `Assets`, `OperatingIncomeLoss`, `EarningsPerShareBasic` and `EarningsPerShareDiluted`. Most of the metric dictionary's candidate tags are among the most-used tags in the data.

- **Investment-schedule tags:** six of the top 11 (`InvestmentOwned…`, `InvestmentBasisSpreadVariableRate`, `InvestmentInterestRate`) come from 319 investment funds that report every holding in their portfolio as a separate fact. Together they account for 2,980,792 facts (10.6% of `num`), and 99.7% of those are segment rows.

### Custom-tag share

| Measure | Custom | Total | Share |
|---|---|---|---|
| Distinct tags | 675,247 | 694,320 | 97.3% |
| Facts | 2,489,350 | 28,176,038 | 8.8% |

Almost every distinct tag is custom, but custom tags carry less than a tenth of the data. Each company's custom tags count as separate tags, while a standard tag is shared by thousands of filers.

### Missing definitions

| Tag type | Tags | No definition (`doc`) | Share |
|---|---|---|---|
| Standard | 19,073 | 2 | ~0% |
| Custom | 675,247 | 93,019 | 13.8% |

This closes the follow-up from section 1: the missing definitions are almost entirely custom tags.

**Decisions:**
- Always deduplicate `staging.tag` on `(tag, version)` before joining or counting; in Phase 3, `clean.tag` holds one row per pair.
- Investment-schedule facts need no special handling: the consolidated filter removes 99.7% of them, and none of their tags map to a dictionary metric.
- RQ4 measures custom-tag use by share of facts, not share of distinct tags, which would overstate it.
- For the 13.8% of custom tags with no definition, RQ4 relies on the tag name and label (`tlabel`) to describe what they're used for.
