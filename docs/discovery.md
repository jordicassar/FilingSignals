# Discovery

Findings from profiling the raw data before any cleaning. Every number comes from `sql/02_discover.sql`, run against the staging tables loaded by `sql/01_load.sql`, unless marked as found during loading or as a supplementary check. Sections 8 to 10 are the exception: they report what `sql/04_clean.sql`, `sql/05_improve.sql` and `sql/06_validate.sql` measured on the cleaned data. Each section ends with the decisions it leads to in later phases.

## Contents

1. [Summary](#summary)
2. [0. Source file formats](#0-source-file-formats)
3. [1. Row counts and missing values](#1-row-counts-and-missing-values)
4. [2. Distinct values](#2-distinct-values)
5. [3. Assumptions checked against the data](#3-assumptions-checked-against-the-data)
6. [4. Tags](#4-tags)
7. [5. Tag definitions and coverage](#5-tag-definitions-and-coverage)
8. [6. Prices](#6-prices)
9. [7. Ticker bridge and industry codes](#7-ticker-bridge-and-industry-codes)
10. [8. Data quality after cleaning](#8-data-quality-after-cleaning)
11. [9. Returns and filing coverage](#9-returns-and-filing-coverage)
12. [10. Validation](#10-validation)

## Summary

- Every identifier is complete in all four SEC tables. Rejects in `03_structure.sql` will come from bad formats and values, not missing keys.
- 49,084 of 55,635 filings (88.2%) are in scope (10-K, 10-Q and their amendments).
- More than half of all facts (53.8%) are segment breakdowns, which the consolidated filter removes.
- 1,243,800 facts (4.4%) have no value. They are treated as missing, never zero.
- Diluted EPS is stored in `USD`, not `USD/shares`, so the metric dictionary expects `USD` for every monetary metric.
- 10-Qs report Q1–Q3 only; there is no Q4 filing, so Q4 must be derived from the annual report.
- CIK is a plain number (4–7 digits, no leading zeros) in both the filings and the ticker file.
- 954 in-scope filings (1.9%) were later amended, falling from 3.4% of 2023q1 filings to 0.25% of 2024q4 filings, so the amendment flag must be compared within filing quarters.
- 97.3% of distinct tags are custom, but they carry only 8.8% of facts; nearly all missing tag definitions belong to custom tags.
- 19 of the 20 candidate tags exist, with definitions unchanged from 2021 to 2024; `SalesRevenueNet` has been retired. Balance-sheet totals reach 90–100% of in-scope filers, but revenue reaches only 71.8% and cost of revenue 47.8%.
- Prices are complete and valid: 28.2M rows with no missing values, bad dates or non-positive closes. SPY has all 562 trading days from January 2023 to March 2025, and 30% of rows fall in the 2022–2025 window.
- 66.8% of in-scope filers have a ticker, and 56.2% have one with Stooq prices. The gap is coverage, not format: Stooq omits OTC securities, and ticker formats match once `.US` is stripped.
- 172 in-scope filers have no SIC code and 525 are SPACs (SIC 6770); 198 changed SIC during the window, most of them SPACs after a merger.
- After cleaning, gross profit is missing in 96.8% of finance company-quarters, and the filers with no SIC code (business development companies and credit funds) report no revenue at all: these gaps are structural. Quarterly operating cash flow and capex exist only for Q1 and Q4, because cash-flow statements are year to date.
- 3,667 of 11,114 tickers have gaps in their price history; 6,009 one-day moves beyond ±50% and 3,618 margins beyond ±1,000% are flagged, not removed.
- 28,174 of 49,083 filings (57.4%) get a 20-day return and 27,240 a 60-day return; 19,115 have no ticker, and the rest are NULL for a stated reason, mostly gaps in the ticker's prices and flagged price moves.
- Validation flags 1,097 filings (2.2%); amended filings fail almost three times as often (6.3%). Filers left out of the return analysis are far smaller and less profitable than those in it, so the results describe larger listed companies.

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
- **Fact key** (supplementary check): `adsh, tag, version, ddate, qtrs, uom, segments, coreg` identifies a fact uniquely except in 16 groups, all of them segment rows (derivative and investment details from two filers) with two different values each. Consolidated facts never repeat on this key.

**Decisions:**
- The consolidated filter (`segments IS NULL AND coreg IS NULL`) removes at least 53.8% of `num` before any tag mapping. These rows are counted as filtered, not rejected.
- Facts with no `value` are treated as missing, never zero, and counted separately in `audit_log`.
- Footnotes are not used in the analysis.
- `clean.num` enforces the fact key with a unique index limited to consolidated facts (`WHERE segments IS NULL AND coreg IS NULL`), the only rows the metrics use. The 16 conflicting segment groups are kept as they are.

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
- **`crdr`:** expected, since debit and credit only apply to balances. Section 5 confirms it for the candidate tags: only diluted EPS (a per-share amount) and operating cash flow (which can go either way) have no `crdr`.
- **`doc`:** almost entirely custom tags: 93,019 of the 93,021 missing definitions (see section 4).

**Decision:** no action in `03_structure.sql`. The `doc` gap is followed up in section 4 and the `crdr` gap in section 5.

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

## 3. Assumptions checked against the data

**Question:** do the expected formats hold in the data: CIK format, date formats and the amendment flag?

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

Matching 8 digits doesn't prove a date is valid (for example `20230231`); the conversion to `DATE` in `03_structure.sql` is the final check.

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
- In `03_structure.sql`, check `filed`, `period` and `ddate` with `pg_input_is_valid(x, 'date')`, then cast them with `x::date`; any value that fails the check goes to `rejects`. The check and the cast use the same date parser, so every value that passes converts; `to_date` is more lenient and would accept some invalid dates.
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
- Always deduplicate `staging.tag` on `(tag, version)` before joining or counting; in `03_structure.sql`, `clean.tag` holds one row per pair.
- Investment-schedule facts need no special handling: the consolidated filter removes 99.7% of them, and none of their tags map to a dictionary metric.
- RQ4 measures custom-tag use by share of facts, not share of distinct tags, which would overstate it.
- For the 13.8% of custom tags with no definition, RQ4 relies on the tag name and label (`tlabel`) to describe what they're used for.

---

## 5. Tag definitions and coverage

**Question:** does each candidate tag in the metric dictionary mean what its metric needs, and how many in-scope filers actually report it?

The candidate tags are the 20 US-GAAP tags first considered for the metric dictionary, with up to three per metric. Coverage is measured against the 6,867 companies with at least one in-scope filing, counting consolidated facts only (`segments IS NULL AND coreg IS NULL`).

### Definitions

From the 2024 taxonomy (`version = 'us-gaap/2024'`):

| Metric | Tag | `iord` | `crdr` | `datatype` |
|---|---|---|---|---|
| Revenue | `Revenues` | D | C | monetary |
| Revenue | `RevenueFromContractWithCustomerExcludingAssessedTax` | D | C | monetary |
| Revenue | `SalesRevenueNet` | not in any loaded taxonomy | | |
| Cost of revenue | `CostOfRevenue` | D | D | monetary |
| Cost of revenue | `CostOfGoodsAndServicesSold` | D | D | monetary |
| Gross profit | `GrossProfit` | D | C | monetary |
| Operating income | `OperatingIncomeLoss` | D | C | monetary |
| Net income | `NetIncomeLoss` | D | C | monetary |
| Net income | `ProfitLoss` | D | C | monetary |
| Diluted EPS | `EarningsPerShareDiluted` | D | (none) | perShare |
| Total assets | `Assets` | I | D | monetary |
| Current assets | `AssetsCurrent` | I | D | monetary |
| Total liabilities | `Liabilities` | I | C | monetary |
| Current liabilities | `LiabilitiesCurrent` | I | C | monetary |
| Stockholders' equity | `StockholdersEquity` | I | C | monetary |
| Stockholders' equity | `StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest` | I | C | monetary |
| Liabilities and equity | `LiabilitiesAndStockholdersEquity` | I | C | monetary |
| Cash | `CashAndCashEquivalentsAtCarryingValue` | I | D | monetary |
| Operating cash flow | `NetCashProvidedByUsedInOperatingActivities` | D | (none) | monetary |
| Capital expenditures | `PaymentsToAcquirePropertyPlantAndEquipment` | D | C | monetary |

- **Retired tag:** `SalesRevenueNet` was withdrawn with the 2018 revenue standard (ASC 606), and `RevenueFromContractWithCustomerExcludingAssessedTax` replaced it.
- **Period type:** every balance-sheet tag is an instant (`I`) and every income and cash-flow tag a duration (`D`), matching the `qtrs` rule from section 2.
- **Parent vs. consolidated:** `NetIncomeLoss` and `StockholdersEquity` are attributable to the parent company. `ProfitLoss` and the long equity tag include noncontrolling interests, so they measure a larger amount and are not exact substitutes.
- **Signs:** the definitions allow negative values for income, equity ("equity (deficit)") and operating cash flow. Capital expenditures are reported as a positive outflow.
- **Stable definitions:** all 19 tags appear in all four taxonomy versions (2021–2024), and none changes its `iord`, `crdr` or `datatype` between them.

### Coverage

| Tag | Filers | Coverage | Facts |
|---|---|---|---|
| `Assets` | 6,839 | 99.6% | 101,257 |
| `NetCashProvidedByUsedInOperatingActivities` | 6,790 | 98.9% | 103,703 |
| `LiabilitiesAndStockholdersEquity` | 6,758 | 98.4% | 97,887 |
| `NetIncomeLoss` | 6,567 | 95.6% | 176,397 |
| `StockholdersEquity` | 6,469 | 94.2% | 189,992 |
| `Liabilities` | 6,152 | 89.6% | 87,180 |
| `EarningsPerShareDiluted` | 5,661 | 82.4% | 126,812 |
| `CashAndCashEquivalentsAtCarryingValue` | 5,592 | 81.4% | 85,539 |
| `AssetsCurrent` | 5,491 | 80.0% | 78,610 |
| `LiabilitiesCurrent` | 5,468 | 79.6% | 78,288 |
| `OperatingIncomeLoss` | 5,383 | 78.4% | 120,372 |
| `PaymentsToAcquirePropertyPlantAndEquipment` | 4,282 | 62.4% | 63,095 |
| `ProfitLoss` | 3,799 | 55.3% | 76,052 |
| `RevenueFromContractWithCustomerExcludingAssessedTax` | 2,868 | 41.8% | 64,357 |
| `GrossProfit` | 2,588 | 37.7% | 58,734 |
| `Revenues` | 2,465 | 35.9% | 51,839 |
| `StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest` | 2,289 | 33.3% | 73,306 |
| `CostOfGoodsAndServicesSold` | 1,943 | 28.3% | 42,565 |
| `CostOfRevenue` | 1,492 | 21.7% | 29,710 |

Many companies report both tags of a pair, so the coverage of a metric with several tags isn't the sum of its rows. Counting filers with any of the metric's tags (supplementary check):

| Metric | Filers with any candidate tag | Coverage |
|---|---|---|
| Net income | 6,821 | 99.3% |
| Stockholders' equity | 6,674 | 97.2% |
| Revenue | 4,929 | 71.8% |
| Cost of revenue | 3,281 | 47.8% |

- **Strong coverage:** total assets, operating cash flow, liabilities and equity, net income and equity reach 94–100% of filers.
- **Revenue gap:** 28% of filers report none of the revenue candidates. Banks report interest income instead, and some companies use other revenue tags.
- **Structural gaps:** gross profit (37.7%) and cost of revenue (47.8%) are missing for most service companies, banks and insurers, which don't present them.
- **Total liabilities** (89.6%) trails liabilities and equity (98.4%): about 1 in 10 companies doesn't report the total directly.

**Decisions:**
- Remove `SalesRevenueNet` from the tag map. Revenue uses `RevenueFromContractWithCustomerExcludingAssessedTax`, then `Revenues`.
- Net income and equity use the parent-only tags first (`NetIncomeLoss`, `StockholdersEquity`). The consolidated tags are fallbacks only, and facts taken from them are flagged.
- The sign rule follows the definitions, not `crdr` alone: total assets and liabilities and equity must be positive; current assets, liabilities, cash, revenue, costs and capital expenditures must be zero or positive; net income, operating income, gross profit, equity, EPS and operating cash flow may take either sign.
- Metrics with no candidate tag for a filer stay missing and are counted per industry. They are not derived from other metrics (for example gross profit as revenue minus cost, or liabilities as liabilities and equity minus equity), which keeps every value as reported.

---

## 6. Prices

**Question:** is the Stooq price history complete and valid, does SPY cover the analysis window, and how much of the history is needed?

| Check | Result |
|---|---|
| Rows | 28,219,090 |
| Missing values, all 10 columns | 0 |
| Distinct tickers | 13,343 |
| Date range | 1962-01-02 to 2026-11-06 |
| Dates that aren't 8 digits | 0 |
| Closes that aren't numbers | 0 |
| Closes of zero or less | 0 |

### SPY coverage

| Ticker | First date | Last date | Trading days | Days from Jan 2023 to Mar 2025 |
|---|---|---|---|---|
| `SPY.US` | 2005-02-25 | 2026-11-06 | 5,459 | 562 |

562 is the full count of NYSE trading days in that span (250 in 2023, 252 in 2024, 60 in the first quarter of 2025), so the benchmark has no gaps. The symbol must match exactly: similar ETFs such as `SPYG.US` and `SPYV.US` also exist.

### Duplicates

4 `(ticker, date)` pairs occur twice, all for one ETF, `VTVX.US`, on 3–6 November 2026. Its file appears in two exchange folders of the download (`nysemkt etfs` and `nyse etfs`), and the duplicated rows are identical in every column.

### Rows by date

| Period | Rows | Share |
|---|---|---|
| Before 2022 | 17,325,518 | 61.4% |
| 2022–2025 | 8,454,506 | 30.0% |
| After 2025 | 2,439,066 | 8.6% |

### Adjusted prices

Found while building `clean.prices`. Stooq's history is adjusted for dividends and splits: past prices are scaled so that price changes include dividends. SPY's close on 3 January 2022 is 448.37 in the data, against a closing price of about 477.7 reported that day. The adjustment also explains the 5.6M volumes in the window that aren't whole numbers.

**Decisions:**
- `clean.prices` keeps 2022–2025 only, about 8.5M rows. Rows outside the window are filtered and counted in `audit_log`.
- `clean.prices` has primary key `(ticker, date)`. The window has no duplicate pairs (the only ones are in November 2026), so the key holds; a duplicate in a future load would fail it and roll back the prices load.
- `clean.prices` enforces `close > 0` with a CHECK, and the check view sends any such row to `rejects`. It currently matches no rows.
- `volume` is `NUMERIC`, not an integer type, because adjusted volumes have decimals.
- Returns are computed from the adjusted closes, so they are total returns including dividends, for SPY and companies alike.
- `SPY.US` is the benchmark for every return window; no fallback is needed.
- Gaps in individual tickers' histories are counted in `04_clean.sql`, and in `05_improve.sql` a window that runs past a ticker's last trading day produces a NULL return.

---

## 7. Ticker bridge and industry codes

**Question:** how many in-scope filers can be linked to a ticker with prices, and how are their industries coded?

### Bridge

| Step | Count | Share |
|---|---|---|
| In-scope filers | 6,867 | 100% |
| …with a ticker in the SEC file | 4,590 | 66.8% |
| …with a ticker that has Stooq prices (supplementary check) | 3,858 | 56.2% |

| Ticker file | Tickers | With prices | Share |
|---|---|---|---|
| All tickers | 10,419 | 7,080 | 68.0% |

Matching joins the SEC ticker to the Stooq symbol with `.US` removed. By exchange (supplementary check):

| Exchange | Tickers | With prices | Share |
|---|---|---|---|
| Nasdaq | 4,362 | 4,273 | 98.0% |
| NYSE | 3,263 | 2,754 | 84.4% |
| OTC | 2,572 | 14 | 0.5% |
| (none) | 166 | 1 | 0.6% |
| CBOE | 44 | 28 | 63.6% |
| TXSE | 12 | 10 | 83.3% |

- **Coverage, not format:** Stooq's U.S. file covers listed exchanges, not the OTC market, so almost no OTC ticker can match.
- **Share classes:** both sources write classes with a dash (`BRK-B`, `BF-B.US`). Of the 509 unmatched tickers containing a dash, replacing it with an underscore matches only 2, so no further normalization is needed. They include preferred shares and units such as `PCG-PA`, which Stooq doesn't carry.

### Industry codes (`sub.sic`)

| Check | Filers | Share |
|---|---|---|
| In-scope filers | 6,867 | 100% |
| No SIC code | 172 | 2.5% |
| SIC 6770 (SPACs) | 525 | 7.6% |
| SIC changed within the window (supplementary check) | 198 | 2.9% |
| …of which were SPACs at some point | 96 | |

Every SIC code present is a four-digit number. A SPAC that merges with an operating company takes on that company's code, which explains about half of the changes.

**Decisions:**
- The bridge joins on the numeric CIK and on the Stooq symbol with `.US` removed. Filers without a ticker or without prices are counted at each step and kept for the survivorship comparison in `06_validate.sql`.
- The return analysis covers exchange-listed companies only. This limitation is stated with the results in `analysis.md`.
- Industry comes from each filing's own `sub.sic`, not one code per company, so a SPAC's filings before its merger are classified as SPAC and its later filings by the new industry.
- SPAC filings are flagged and excluded from the division margins (RQ1), or reported separately; filings with no SIC are grouped as "Unclassified".

---

## 8. Data quality after cleaning

**Question:** once the facts are deduplicated and pivoted, which metrics are missing and where, how complete is each ticker's price history, and which values are extreme?

Measured by `clean.missing_values`, `clean.price_gaps` and `clean.outliers` in `sql/04_clean.sql`, over the 86,002 company-quarters in `clean.financials_latest` and the 2022–2025 prices.

### Missing values by metric

| Metric | Missing | Share of 86,002 |
|---|---|---|
| Capital expenditures | 67,523 | 78.5% |
| Gross profit | 60,909 | 70.8% |
| Cost of revenue | 54,974 | 63.9% |
| Operating cash flow | 54,912 | 63.8% |
| Current liabilities | 42,327 | 49.2% |
| Current assets | 42,260 | 49.1% |
| Diluted EPS | 40,106 | 46.6% |
| Revenue | 38,968 | 45.3% |
| Cash | 38,717 | 45.0% |
| Total liabilities | 37,297 | 43.4% |
| Operating income | 33,110 | 38.5% |
| Liabilities and equity | 31,562 | 36.7% |
| Total assets | 29,808 | 34.7% |
| Net income | 16,718 | 19.4% |
| Stockholders' equity | 3,963 | 4.6% |

Balance-sheet metrics are missing more often here than their filer coverage in section 5 suggests, because 38,114 of the company-quarters (44.3%) are not the period of any filing in the window. They come only from the prior-year columns of later filings, mostly 2022 quarters, and a 10-Q's prior-year columns repeat the income statement but not the balance sheet. Of the 29,808 company-quarters without total assets, 29,450 are such comparative-only quarters; among quarters that a filing reports as its own period, total assets is missing in 358 of 47,888 (0.7%).

### Structurally missing metrics

| Division | Company-quarters | Gross profit missing | Current assets missing | Revenue missing |
|---|---|---|---|---|
| Finance, insurance, real estate | 20,908 | 96.8% | 80.3% | 64.7% |
| Unclassified (no SIC) | 1,995 | 100% | 99.6% | 100% |
| Manufacturing | 31,981 | 56.0% | 36.4% | 40.8% |
| Services | 15,565 | 63.0% | 38.8% | 32.0% |

- **Finance:** banks and insurers don't present gross profit or a current/non-current split, as expected.
- **No SIC code:** all 172 such filers are business development companies, private credit funds and similar investment vehicles (166 have a word such as *BDC*, *lending*, *credit*, *capital* or *fund* in their name, and the other six are similar lenders). They report investment income, which none of the revenue tags covers, so revenue, gross profit and current assets are absent by design.

### Quarterly cash flows

Cash-flow statements in 10-Qs are year to date: the Q2 filing reports six months and the Q3 filing nine. The quarterly series keeps one-quarter values only, so operating cash flow and capex have a value for Q1 (where three months is the year to date) and for Q4 (derived as full year minus nine months), but rarely for Q2 and Q3.

| Metric | Reported one-quarter values | Derived Q4 values |
|---|---|---|
| Operating cash flow | 18,751 | 12,339 |
| Capital expenditures | 11,000 | 7,479 |

### Price gaps

| Check | Result |
|---|---|
| Tickers | 11,114 |
| Tickers with at least one missing day | 3,667 (33.0%) |
| Missing days in total | 166,756 of 8,621,262 expected (1.9%) |
| Median gap, tickers with gaps | 13 days |
| Largest gap | 766 days |
| SPY | 0 missing |

Expected days are SPY's trading days between each ticker's first and last price, so listings and delistings within the window don't count as gaps.

### Outliers

| Kind | Flagged | Entities | Range |
|---|---|---|---|
| One-day price move beyond ±50% | 6,009 (4,911 up, 1,098 down) | 1,545 tickers | −100.0% to +364,346% |
| Margin beyond ±1,000% | 3,618 (3,246 below, 372 above) | 885 companies | Net income from −4,177,940 to 117,762 times revenue |

- **Test symbol:** the largest moves belong to `ZVZZT`, Nasdaq's test symbol, which accounts for 287 of the flagged moves. It isn't in the SEC ticker file, so the bridge drops it.
- **Margins:** most extreme margins are losses over very small revenue. The median quarterly revenue behind a flagged negative margin is $81,175, against $110.8M for all company-quarters with revenue. The flagged negative margins rank in the bottom 7.3% of all 44,254 margins and the positive ones in the top 0.9%.

**Decisions:**
- Gross profit, current assets and revenue missing for finance and no-SIC filers are reported as structurally missing, not as data-quality failures.
- Missing-value shares are read against the quarters a filing reports as its own period; the prior-year comparative quarters are kept, because they supply the year-over-year comparisons in `05_improve.sql`.
- Quarterly operating cash flow and capex aren't derived for Q2 and Q3 from differences of year-to-date values: they stay missing, which keeps every value as reported.
- A return window that runs past a ticker's last price is NULL and counted, never computed over a shorter window.
- Return windows that contain a flagged price move are excluded from the return analysis. Outliers stay in the clean tables.

---

## 9. Returns and filing coverage

**Question:** once each company is linked to a ticker, how many filings get a return, why do the others not, and how complete are the per-filing flags and metrics?

Measured by `clean.ticker_bridge`, `clean.filing_returns`, `clean.filing_flags` and `clean.v_filings` in `sql/05_improve.sql`.

### Bridge

| Step | Filers | Share |
|---|---|---|
| In-scope filers | 6,867 | 100% |
| …with a ticker in the SEC file | 4,590 | 66.8% |
| …with a ticker that has prices in 2022–2025 | 3,831 | 55.8% |
| …with more than one priced ticker | 271 | |

Discovery counted 3,858 filers with priced tickers over the full price history; 27 of them have no prices in the 2022–2025 window. Many multi-ticker filers list preferred shares or notes beside their common stock (AGNC has seven listings, Southern Co. six), and the highest average volume picks the common stock. Berkshire Hathaway resolves to `BRK-B` and Alphabet to `GOOGL`. ProShares Trust II files for 16 ETFs under one CIK, so its single ticker is arbitrary.

### Return coverage

| Reason | 20-day | 60-day |
|---|---|---|
| Return computed | 28,174 (57.4%) | 27,240 (55.5%) |
| No ticker | 19,115 | 19,115 |
| No price on the market's next trading day | 761 | 761 |
| Gap: the ticker's 20th or 60th trading day isn't the market's | 731 | 1,110 |
| Flagged price move inside the window | 302 | 857 |
| Too little history | 0 | 0 |

- **Start day:** every start is one to four days after `filed`, never the filing day itself; four days covers holiday weekends.
- **No start:** the ticker has no price on the market's next trading day, for example because it began trading after the filing or was halted.
- **History:** prices run into 2025, so even December 2024 filings have a full 60-day window.

| Window | Average return | Average excess over SPY |
|---|---|---|
| 20 days | +1.0% | −1.5% |
| 60 days | +1.7% | −3.8% |

The average excess return is negative, as is common for a sample dominated by small companies; `08_analyze.sql` compares it across groups rather than reading it in isolation.

### Flags and metrics per filing

| Check | Result |
|---|---|
| Filings in `clean.v_filings` | 49,083, one per filing |
| Amended filings | 954 |
| Filings with a custom-tag share | 49,058; the other 25 have no consolidated facts |
| Custom-tag share | Average 9.2%, median 7.7% of consolidated facts |
| Filings matched to their own quarter's metrics | 48,973; 110 have no metrics for their period |
| Company-quarters where the original and latest net margin differ | 4,161 of 86,002 |

**Decisions:**
- Returns are computed only over exact 20- and 60-day market windows; filings that can't fill one keep a NULL return with its reason, so the analysis can count them and test whether they differ.
- The return analysis joins each filing to the original version of its own quarter's metrics, since restated values weren't known on the filing date.
- Filers without a ticker (2,277) stay in `clean.v_filings`, so `06_validate.sql` can compare their financials with matched filers to size the survivorship bias.

---

## 10. Validation

**Question:** how many values break the validation rules, what causes the failures, and how different are the filers the return analysis can't cover?

Measured by `sql/06_validate.sql`. Its 13 rules are listed in `clean.validation_rules`.

### Sign rule

| Version | Values checked | Rejected |
|---|---|---|
| Latest | 696,876 | 1,232 |
| Original | 696,876 | 1,210 |

| Cause (latest version) | Values |
|---|---|
| Total assets or liabilities and equity not positive | 619, all but one exactly zero |
| Negative value in a derived Q4 (full year minus nine months) | 500 |
| Negative value as reported | 113 |

By metric: liabilities and equity 325, capex 296, total assets 294, revenue 212, cost of revenue 101, current assets 3, cash 1. The zero totals are reported values, not missing ones. A negative derived Q4 means the full-year value is smaller than the nine-month value, which happens when the 10-K revises figures the Q3 10-Q reported, so the subtraction mixes two versions.

### Formula checks

| Rule | Version | Checked | Failures | Median gap among failures |
|---|---|---|---|---|
| R07 assets = liabilities and equity (1%) | Latest | 54,276 | 93 | 7.2% |
| R07 | Original | 54,276 | 15 | 20.0% |
| R08 gross profit = revenue − cost (1%) | Latest | 21,136 | 424 | 17.6% of revenue |
| R08 | Original | 21,136 | 414 | 18.2% of revenue |

- **Mixed filings:** 87 of the 93 latest-version balance-sheet failures take total assets and liabilities and equity from different filings. The latest version keeps each metric's newest value on its own, so a later filing that updates one total but not the other breaks the identity. The original version takes both from the first filing and fails only 15 times.
- **Gross profit:** failures are about as common in both versions, so restatements don't explain them. They more likely reflect companies whose reported gross profit uses a different cost line than the one mapped to cost of revenue.

### Filing results

| Group | Filings with a result | Failed validation | Share |
|---|---|---|---|
| All | 48,973 | 1,097 | 2.2% |
| Amended | 954 | 60 | 6.3% |
| Not amended | 48,019 | 1,037 | 2.2% |

110 filings have no metrics for their quarter and no result. No return window starts on or before its filing date.

### Coverage and survivorship

| Group | Filers | Median quarterly revenue | Median total assets | Median net margin | Median debt-to-assets | Filings failing validation |
|---|---|---|---|---|---|---|
| Priced ticker (in the return analysis) | 3,831 | $200.7M | $1,344M | +3.1% | 0.55 | 1.4% |
| No ticker | 2,277 | $21.8M | $177M | −11.0% | 0.62 | 3.0% |
| Ticker without prices (mostly OTC) | 759 | $0.5M | $5.3M | −41.2% | 0.91 | 4.9% |

Coverage: 66.8% of filers have a ticker and 55.8% a priced one; 57.4% of filings get a 20-day return and 55.5% a 60-day return.

**Decisions:**
- The published financials exclude sign-rule rejects, and the validation flag is an analysis variable in RQ3 rather than a reason to drop filings.
- The analysis compares amended and non-amended filings within the same filing quarter, as planned, because amended filings both fail validation more often and cluster in early quarters.
- `analysis.md` states that return results describe larger, listed, mostly profitable companies: the unmatched filers are an order of magnitude smaller and loss-making at the median.
- The latest version's balance-sheet mismatches are reported in the data quality report; company financials are published as the latest values per metric, as planned, with the R07 flag beside them.
