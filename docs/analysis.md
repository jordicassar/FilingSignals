# Analysis

Answers to the project's four research questions. Every number comes from the views in the `analysis` schema, built by `sql/08_analyze.sql` from the published views in `reporting` through the functions `reporting.financials_for` and `reporting.returns_for`. The exceptions are the list of custom tags in RQ4, which needs tag names and labels that aren't published, and the event study in [Robustness](#robustness), which needs daily prices; both read the clean tables. Excess returns are a stock's return minus SPY's over the same trading days, measured from the first trading day after the filing date.

## Contents

1. [Summary](#summary)
2. [Method](#method)
3. [RQ1: Margins by industry, 2023 and 2024](#rq1-margins-by-industry-2023-and-2024)
4. [RQ2: Returns after margins improve](#rq2-returns-after-margins-improve)
5. [RQ3: Filing quality and returns](#rq3-filing-quality-and-returns)
6. [RQ4: Custom tags by industry](#rq4-custom-tags-by-industry)
7. [Robustness](#robustness)
8. [Limitations](#limitations)

## Summary

| Question | Answer |
|---|---|
| **RQ1:** How do margins differ across industries, and how did they change from 2023 to 2024? | Median net margins range from 11% in mining to −24% in agriculture. Most industries improved in 2024: services by 4.1 points and manufacturing by 2.7 points. Mining fell 3.7 points. |
| **RQ2:** Do companies whose margins improve outperform in the next 60 trading days? | Yes, slightly, but mostly before the filing: filings with a higher net margin than a year earlier trail SPY by 2.3% over the next 60 days, against 3.7% for the rest. The 1.4-point gap holds with clustered errors and within similar companies, but a larger gap, 1.7 points, opens in the 20 days before the filing, when earnings are usually announced. |
| **RQ3:** Do filings that fail validation, are later amended or use many custom tags show different returns? | Filings in the highest quarter of custom-tag use trail those in the lowest by 2.8 points, and by 4.0 points within the same industry, size and quarter, the most robust result in the project. Tested on 2024 with quarters fixed on 2023 data, the gap within similar companies halves to 2.8 points but stays significant. Failed and amended filings trail by 3.5 and 4.6 points overall, but within similar companies the gaps shrink to about 1–2 points and are not statistically reliable. |
| **RQ4:** Which industries rely most on custom tags, and for what? | Investment vehicles without an industry code (15.0% of facts), SPACs (13.7%) and finance (10.6%) use the most; construction (4.5%) the fewest. The most common custom tags cover leases, warrants, SPAC trust accounts and offering costs, and combined basic-and-diluted share counts and EPS. |

The return results describe exchange-listed companies with prices, which are larger and more profitable than the filers left out (see [Limitations](#limitations)).

---

## Method

| Item | Choice |
|---|---|
| Filings | 49,083 10-K, 10-Q and amended filings from 2023 Q1 to 2024 Q4 |
| Financials | `company_financials` (latest values) for RQ1; each filing's own quarter as originally filed for RQ2 and RQ3 |
| Returns | 20 and 60 trading days from the first trading day after `filed`, from dividend- and split-adjusted closes; NULL when the window can't be filled exactly or contains a flagged price move |
| Sample for returns | Filings with a 60-day return, SPACs excluded: 27,224 in RQ3, of which 17,722 have a year-over-year margin change for RQ2 |
| Averages | Medians for margins, which have extreme values; means and medians for returns |
| Significance | Difference in means divided by its standard error, √(sd₁²/n₁ + sd₂²/n₂). About 2 or more is unlikely to be chance; see the caveat in [Limitations](#limitations) |

---

## RQ1: Margins by industry, 2023 and 2024

**Answer:** margins differ widely by industry. Gross margins run from 18% in construction to 56–61% in services, and median net margins from 11% in mining to −24% in agriculture. From 2023 to 2024 most industries improved, led by services and manufacturing, whose medians are negative because many small listed companies in them lose money. Mining's net margin fell by 3.7 points.

Medians over company-quarters ending in calendar Q1 to Q3 of each year, SPACs excluded:

| Industry | Company-quarters (2023 / 2024) | Gross margin 2023 → 2024 | Operating margin 2023 → 2024 | Net margin 2023 → 2024 | Net margin change |
|---|---|---|---|---|---|
| Finance, insurance, real estate | 1,884 / 1,773 | 43.4% → 43.3% | 5.0% → 9.0% | 6.3% → 7.9% | +1.6 pts |
| Mining | 492 / 432 | 19.1% → 19.7% | 14.6% → 10.5% | 11.3% → 7.6% | −3.7 pts |
| Construction | 157 / 150 | 17.6% → 15.9% | 5.0% → 4.8% | 5.0% → 5.1% | 0.0 pts |
| Transportation, communications, utilities | 865 / 773 | 25.3% → 32.4% | 8.8% → 9.4% | 4.7% → 4.3% | −0.3 pts |
| Retail trade | 703 / 638 | 34.0% → 35.9% | 2.6% → 2.9% | 1.5% → 1.9% | +0.3 pts |
| Wholesale trade | 320 / 290 | 25.5% → 26.9% | 3.3% → 2.4% | 1.7% → 1.5% | −0.3 pts |
| Manufacturing | 4,925 / 4,423 | 36.6% → 38.3% | −6.7% → −3.1% | −4.9% → −2.2% | +2.7 pts |
| Services | 2,798 / 2,453 | 55.9% → 60.7% | −6.1% → −1.4% | −6.5% → −2.3% | +4.1 pts |
| Agriculture, forestry, fishing | 100 / 96 | 21.0% → 21.4% | −25.6% → −18.6% | −24.3% → −22.9% | +1.4 pts |

```mermaid
xychart-beta
    title "Change in median net margin, 2023 to 2024 (Q1 to Q3)"
    x-axis ["Services", "Manufacturing", "Finance", "Agriculture", "Retail", "Construction", "Wholesale", "Transport, utilities", "Mining"]
    y-axis "Percentage points" -4 --> 5
    bar [4.1, 2.7, 1.6, 1.4, 0.3, 0.0, -0.3, -0.3, -3.7]
```

Finance's gross margin covers few company-quarters, because banks and insurers don't report gross profit. Filers without an industry code report no revenue, so they have no margins.

**Query:** `analysis.rq1_margins`, which calls `reporting.financials_for(NULL, year)` for 2023 and 2024 with `CROSS JOIN LATERAL`, keeps quarters ending in calendar Q1 to Q3, and takes `percentile_cont(0.5)` per industry and year. Q4 is left out because most 2024 fourth quarters are reported in 10-Ks filed in 2025, after the data ends: 287 company-quarters end in 2024 Q4, against 5,987 in 2023 Q4.

---

## RQ2: Returns after margins improve

**Answer:** yes, by a small margin. Filings whose net margin rose from the same quarter a year earlier underperform SPY less over the following 60 trading days than filings whose margin fell.

| Net margin against a year earlier | Filings | Mean 60-day excess | Median 60-day excess | Beat SPY | Mean 20-day excess |
|---|---|---|---|---|---|
| Improved | 9,101 | −2.3% | −3.8% | 40.6% | −0.2% |
| Declined or flat | 8,621 | −3.7% | −4.8% | 38.0% | −1.1% |

The difference in 60-day means is 1.4 points. With standard deviations of 26.1% and 26.4%, its standard error is 0.39 points, so the difference is about 3.5 standard errors. The gap is already visible after 20 days (0.9 points). Both groups trail SPY on average, as expected for a sample dominated by small companies, so the comparison between the groups is the result, not either group's level.

**Query:** `analysis.rq2_margin_returns`, over `reporting.returns_for()` with `reason_60 = 'ok'`, SPACs excluded and a non-NULL `net_margin_change`. The margin change uses the originally filed values, because restated figures weren't known on the filing date.

---

## RQ3: Filing quality and returns

**Answer:** custom-tag use goes with weaker returns, and clearly so. Filings that fail validation or are later amended also trail, by more, but there are too few of them for the gap to be reliable.

| Flag | Group | Filings | Mean 60-day excess | Median 60-day excess | Beat SPY |
|---|---|---|---|---|---|
| Custom-tag share | Lowest quarter | 6,806 | −2.8% | −4.1% | 38.9% |
| | Second | 6,806 | −2.7% | −4.4% | 39.2% |
| | Third | 6,806 | −3.9% | −5.4% | 38.2% |
| | Highest quarter | 6,799 | −5.6% | −5.4% | 37.1% |
| Failed validation | No | 26,815 | −3.7% | −4.7% | 38.4% |
| | Yes | 363 | −7.2% | −9.3% | 31.7% |
| Amended later | No | 26,971 | −3.7% | −4.8% | 38.4% |
| | Yes | 253 | −8.3% | −12.1% | 30.4% |

| Comparison | Difference in means | Standard error | Standard errors |
|---|---|---|---|
| Highest against lowest custom-tag quarter | −2.8 pts | 0.46 pts | 6.1 |
| Failed against passed validation | −3.5 pts | 2.0 pts | 1.7 |
| Amended against not, all filings | −4.6 pts | 2.1 pts | 2.2 |
| Amended against not, within filing quarter | −3.5 pts | about 2.1 pts | about 1.7 |

**Amendments within filing quarters.** Later filings had less time to be amended (67 amended filings from 2023q1, one from 2024q4), so the fair comparison is within each filing quarter. Averaging the quarters' differences, weighted by their amended filings, gives −3.5 points, smaller than the −4.6 points across all filings. Seven of eight quarters show amended filings doing worse, but the differences range from +6.4 to −14 points, and the single amended filing from 2024q4 alone shows −41 points.

| Filing quarter | Amended | Other | Amended mean | Other mean | Difference |
|---|---|---|---|---|---|
| 2023q1 | 67 | 3,175 | −8.8% | −8.6% | −0.2 pts |
| 2023q2 | 41 | 3,344 | −4.0% | −0.3% | −3.7 pts |
| 2023q3 | 30 | 3,331 | −12.9% | −9.0% | −3.9 pts |
| 2023q4 | 27 | 3,352 | +7.4% | +1.0% | +6.4 pts |
| 2024q1 | 44 | 3,166 | −11.0% | −4.5% | −6.5 pts |
| 2024q2 | 32 | 3,580 | −19.3% | −5.4% | −13.9 pts |
| 2024q3 | 11 | 3,495 | −1.8% | −0.6% | −1.2 pts |
| 2024q4 | 1 | 3,528 | −43.5% | −2.6% | −40.9 pts |
| All, weighted | 253 | 26,971 | | | −3.5 pts |

The custom-tag result is the strongest in the project, but it isn't evidence that custom tags cause weaker returns. Heavy custom-tag users are concentrated in finance, which makes up 43% of the highest quarter against 7% of the lowest, so the industry mix may explain part of the gap. Company size doesn't: median total assets are about the same, $1.5–1.7 billion, in every quarter.

```mermaid
xychart-beta
    title "60-day excess return by custom-tag quarter"
    x-axis "Custom-tag share of the filing's facts" ["Lowest quarter", "Second", "Third", "Highest quarter"]
    y-axis "Mean excess return over SPY (%)" -6 --> 0
    bar [-2.83, -2.69, -3.90, -5.62]
```

**Queries:** `analysis.rq3_quality_returns`, which groups `reporting.returns_for()` by each flag, with `NTILE(4)` over `custom_tag_share` for the quarters, and `analysis.rq3_amended_by_quarter`.

---

## RQ4: Custom tags by industry

**Answer:** investment vehicles, SPACs and finance companies rely most on custom tags; construction, wholesale and manufacturing the least. The most common custom tags fill gaps around leases, warrants and SPAC structures, or present standard items, such as a single basic-and-diluted EPS line, in the company's own way.

Share of each filing's consolidated facts that use a custom tag:

| Industry | Filings | Median share | Mean share | Filings above 20% |
|---|---|---|---|---|
| No industry code (investment vehicles) | 1,128 | 15.0% | 17.3% | 30.5% |
| SPACs | 2,352 | 13.7% | 14.3% | 22.3% |
| Finance, insurance, real estate | 9,609 | 10.6% | 12.0% | 12.2% |
| Agriculture, forestry, fishing | 336 | 8.8% | 10.1% | 11.0% |
| Mining | 2,108 | 8.6% | 10.3% | 10.5% |
| Transportation, communications, utilities | 2,819 | 7.9% | 9.1% | 5.2% |
| Services | 8,739 | 7.3% | 8.5% | 5.7% |
| Retail trade | 2,131 | 6.3% | 7.5% | 4.4% |
| Manufacturing | 18,339 | 6.0% | 7.3% | 3.6% |
| Wholesale trade | 1,009 | 5.1% | 6.8% | 4.9% |
| Construction | 488 | 4.5% | 6.4% | 4.1% |

The 25 custom tags used by the most filers fall into a few groups:

| Purpose | Examples (filers) |
|---|---|
| Leases | `IncreaseDecreaseInOperatingLeaseLiabilities` (278), `NonCashLeaseExpense` (165) and `NoncashLeaseExpense` (138), right-of-use asset changes (90 and 86) |
| Warrants and share issuance | `StockIssuedDuringPeriodValueWarrantsExercised` (237), `StockIssuedDuringPeriodValueExerciseOfWarrants` (95), `WarrantLiability` (74), reverse recapitalizations and reverse stock splits (100 and 91) |
| SPAC structure | `DeferredUnderwritingFeePayable` (156), `PaymentsForInvestmentOfCashInTrustAccount` (100), `AccruedOfferingCosts` (90), `DeferredOfferingCostsNoncurrent` (70) |
| Combined basic and diluted lines | `WeightedAverageNumberOfSharesOutstandingBasicAndDiluted` (150), `EarningPerShareBasicAndDiluted` (108) and several spelling variants |
| Accruals and related parties | `AccruedExpensesAndOtherCurrentLiabilities` (90), `DueToRelatedPartyCurrent` (105) |

The same idea often appears under several spellings (`NonCashLeaseExpense` and `NoncashLeaseExpense`, or tags ending in `1`), because each company names its own tags.

**Queries:** `analysis.rq4_custom_share`, over `reporting.returns_for()`, and `analysis.rq4_top_custom_tags`, which counts filers per custom tag in the consolidated facts of `clean.num` joined to `clean.tag` and takes each tag's most common label with `mode()`.

---

## Robustness

Three checks test whether the return results hold up: when the gap between groups opens, whether filings in the same week count as independent evidence, and whether the gap survives comparisons between similar companies.

### When the margin gap opens

Mean excess return from the start day (day 0, the first trading day after filing) to each day around it. A value before day 0 is the move from that day to day 0, so +5.6% at day −20 means the stock fell 5.6% relative to SPY over the 20 days before the start.

| Day | Margin declined or flat | Margin improved | Gap |
|---|---|---|---|
| −20 | +5.6% | +1.5% | 4.1 pts |
| −10 | +3.9% | +0.7% | 3.2 pts |
| −2 | +2.4% | +0.2% | 2.2 pts |
| −1 | +1.3% | +0.3% | 0.9 pts |
| 0 | 0 | 0 | 0 |
| +5 | −0.3% | −0.1% | 0.2 pts |
| +20 | −1.1% | −0.1% | 0.9 pts |
| +40 | −2.7% | −1.4% | 1.3 pts |
| +60 | −3.7% | −2.3% | 1.4 pts |

```mermaid
---
config:
  themeVariables:
    xyChart:
      plotColorPalette: "#c0392b, #2e86c1"
---
xychart-beta
    title "Price around the filing, relative to day 0 and SPY"
    x-axis "Trading days from the first trading day after filing" -20 --> 60
    y-axis "Excess return relative to day 0 (%)" -4 --> 6
    line [5.58, 5.46, 5.29, 5.20, 5.00, 4.69, 4.47, 4.39, 4.22, 4.10, 3.88, 3.74, 3.56, 3.41, 3.17, 3.06, 2.83, 2.67, 2.36, 1.25, 0.00, -0.19, -0.22, -0.28, -0.32, -0.34, -0.32, -0.38, -0.43, -0.50, -0.56, -0.59, -0.66, -0.69, -0.74, -0.67, -0.75, -0.83, -0.92, -0.92, -1.09, -1.27, -1.41, -1.60, -1.74, -1.88, -1.95, -2.02, -2.06, -2.14, -2.23, -2.21, -2.24, -2.22, -2.23, -2.33, -2.42, -2.61, -2.64, -2.60, -2.70, -2.75, -2.80, -2.86, -2.91, -2.92, -2.79, -2.78, -2.80, -2.80, -2.82, -2.85, -2.85, -2.94, -2.99, -3.02, -3.22, -3.38, -3.46, -3.56, -3.70]
    line [1.46, 1.38, 1.28, 1.20, 1.00, 0.93, 0.92, 0.87, 0.70, 0.67, 0.66, 0.48, 0.44, 0.36, 0.26, 0.23, 0.18, 0.12, 0.18, 0.31, 0.00, -0.05, -0.02, -0.04, -0.02, -0.10, -0.05, -0.02, -0.06, -0.13, -0.07, -0.09, -0.09, -0.10, -0.04, -0.01, -0.01, -0.12, -0.22, -0.15, -0.15, -0.29, -0.35, -0.40, -0.54, -0.63, -0.72, -0.77, -0.79, -0.82, -0.92, -0.92, -0.90, -0.90, -0.88, -0.98, -1.12, -1.27, -1.30, -1.38, -1.43, -1.53, -1.62, -1.70, -1.66, -1.70, -1.66, -1.72, -1.65, -1.67, -1.63, -1.63, -1.64, -1.76, -1.79, -1.85, -2.01, -2.15, -2.22, -2.29, -2.31]
```

Red: net margin declined or flat (8,621 filings). Blue: net margin improved (9,101 filings). Each point is the stock's price on that day relative to day 0, minus SPY's; both lines pass through 0 at day 0.

Companies whose margins fell were already falling well before the 10-K or 10-Q was filed, and fell further around the filing day itself. Companies announce earnings in a press release days or weeks before the full report, so most of the information reaches prices before the filing. After the filing, the gap keeps widening slowly, by 1.4 points over 60 days.

### Comparisons, with clustered errors and within similar companies

Each comparison is a regression of the excess return on a 0/1 group indicator. "Raw" is the difference in means. "Within" compares filings only inside the same industry, total-assets quartile and filing quarter. Standard errors are clustered by filing week (105 weeks), because filings in the same week share the same market moves. The placebo applies the margin comparison to the 20 trading days ending two days before the start, before the filing day.

| Comparison | Raw difference | t, clustered | Within difference | t, clustered |
|---|---|---|---|---|
| Margin improved, 60 days after filing | +1.40 pts | 2.4 | +1.34 pts | 2.7 |
| Margin improved, 20 days before filing (placebo) | +1.68 pts | 6.3 | +1.69 pts | 6.7 |
| Highest against lowest custom-tag quarter | −2.80 pts | −3.2 | −3.96 pts | −5.6 |
| Failed validation | −3.49 pts | −1.3 | −1.23 pts | −0.6 |
| Amended later | −4.61 pts | −2.7 | −1.84 pts | −1.3 |

- **Margins:** the post-filing gap survives both checks, at about 2.5 clustered standard errors, but the placebo shows a larger gap before the filing. Margin changes are mostly priced before the filing; the filing is followed by a smaller continuation.
- **Custom tags:** clustering roughly halves the raw t-value, but within the same industry, size and quarter the gap grows to 4.0 points and is the strongest result in the project. Neither the finance mix nor company size explains it.
- **Failed validation and amendments:** most of the raw gap comes from the kinds of companies involved. Within similar companies neither difference is distinguishable from zero.

### Out of sample

The custom-tag quarters above are cut from all filings at once. To test the result on data the groups weren't formed on, the cut-offs are set on 2023 filings only, the lowest quarter at a custom-tag share of 3.7% or less and the highest above 10.8%, and 2024 filings are grouped with those same cut-offs.

| Year | Role | Highest / lowest quarter | Raw difference | t, clustered | Within difference | t, clustered |
|---|---|---|---|---|---|---|
| 2023 | Formation: cut-offs set here | 3,341 / 3,346 | −4.53 pts | −3.4 | −5.17 pts | −4.9 |
| 2024 | Test: 2023 cut-offs | 3,445 / 3,520 | −1.20 pts | −1.2 | −2.84 pts | −3.4 |

- **The effect survives, at about half the size.** Within the same industry, size and quarter, filings with heavy custom-tag use still trail by 2.8 points in 2024, at 3.4 clustered standard errors, with groups defined before 2024's returns were seen. Part of the 2023 effect was particular to that year; part persists.
- **The raw 2024 gap isn't significant on its own** (−1.2 points, t = −1.2), so the comparison within similar companies is what carries the result.
- **The cut-offs are stable:** 2024 filings split almost evenly between the two outer quarters (3,445 and 3,520), as they would if custom-tag use hadn't shifted between the years.
- **Out of sample in time, not in companies:** most companies file in both years and keep similar tagging habits, so the test shows the pattern persists over time, not that it holds for companies never seen.

**Query:** `analysis.out_of_sample`, which uses the same regression and week-clustered standard errors as `analysis.robust_differences`, run separately for each year with the 2023 cut-offs.

**Queries:** `analysis.event_study` and `analysis.pre_filing_returns`, materialized views over `analysis.trading_days`, which numbers each ticker's trading days so that "20 days earlier" is an index lookup, and `analysis.robust_differences`, which computes each estimate and both standard errors from the influence of each filing, summed within filing weeks for the clustered version. The event study's day-60 means reproduce RQ2's exactly, and `08_analyze.sql` logs that check.

---

## Limitations

- **Survivorship and coverage:** only 55.8% of filers have a ticker with prices. The SEC ticker file lists current securities, and Stooq has no OTC prices, so delisted, acquired and OTC companies have no returns. At the median, filers with no ticker have about a tenth of the revenue of those with priced tickers ($21.8M against $200.7M a quarter) and a net margin of −11.0% against +3.1%. The return results describe larger, listed, mostly profitable companies.
- **Independent observations:** the standard errors in the RQ sections treat filings as independent. Filings in the same week share market moves, so [Robustness](#robustness) recomputes them clustered by filing week; the clustered figures are the ones to rely on.
- **Confounding:** the RQ sections compare raw groups. [Robustness](#robustness) repeats each comparison within industry, size quartile and filing quarter, but other differences between companies remain, so a gap shows association, not cause.
- **Few amendments:** 954 filings were amended, 253 of them in the return sample, and later quarters had little time to be amended. The amendment result rests on small groups.
- **Missing 2024 Q4:** most fourth quarters of 2024 are reported in 2025, after the data ends, so RQ1 compares only Q1 to Q3.
- **Quarterly cash flow and gross profit:** cash-flow metrics exist mostly for Q1 and Q4, because 10-Qs report them year to date, and banks and insurers don't report gross profit, so some margins and ratios cover fewer companies.
- **Latest values mix filings:** `company_financials` takes each metric's newest value on its own, so a company-quarter can combine totals from different filings; 93 company-quarters fail the balance-sheet identity in the latest version, against 15 in the original.
- **SPACs:** blank-check companies have no revenue and distinctive returns around their mergers, so they're excluded from the margin and return comparisons and shown separately in RQ4.
- **Total returns:** returns come from dividend- and split-adjusted prices, so they include dividends, for SPY and companies alike.
