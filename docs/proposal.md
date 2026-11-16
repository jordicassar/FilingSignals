# BIS 379 Semester Project Proposal

Jordi Cassar · BIS 379-01 Data Wrangling · November 2, 2026

Text version of [proposal.pdf](proposal.pdf). The PDF is the submitted original; this file exists so the plan is searchable and diffable. Corrections made after review are listed in [plan.md](plan.md#corrections-to-the-proposal).

## Contents

1. [Summary](#summary)
2. [Objective](#objective)
3. [Datasets](#datasets)
4. [Methodologies](#methodologies)
5. [Obstacles](#obstacles)
6. [Deliverables](#deliverables)
7. [Sources](#sources)

## Summary

| Item | Detail |
|---|---|
| Question | Do reported financials and filing quality explain stock returns after an SEC filing? |
| Data | SEC Financial Statement Data Sets, SEC company tickers, Stooq daily prices |
| Scope | 2023 Q1 – 2024 Q4, 15 financial metrics, 20- and 60-trading-day return windows |
| Stack | PostgreSQL; Python only for downloading |
| Outputs | `company_financials`, `filing_returns` and `data_quality_report`, plus a written analysis of four research questions |

---

## Objective

**Title:** Do SEC Filings Move Stocks? Linking Reported Financials, Filing Quality, and Stock Returns

This project asks whether the financial results companies report to the SEC explain how their stocks perform after the report is filed, and whether the quality of a filing tells investors anything. It combines raw SEC financial filings with daily stock prices for 2023–2024, covering thousands of U.S. public companies across every major industry.

**Why it matters:** investors, analysts, and regulators rely on these filings, but the raw data is inconsistent enough that most users buy cleaned versions from commercial vendors. Building a clean, documented version from public sources makes the data usable, and linking it to stock prices tests whether reported results and filing quality carry information the market reacts to. The filing-quality question is the novel part: data problems are usually treated as noise to remove, while here they become something to measure.

**Research questions:**

1. How do profit margins differ across industries, and how did they change from 2023 to 2024?
2. Do companies whose margins improve outperform other companies in the 60 trading days after their filing?
3. Do companies whose filings fail validation checks, are later amended, or rely heavily on custom tags show different stock returns after filing?
4. Which industries rely most on custom tags instead of the US-GAAP standard, and what are those tags used for?

The project is built primarily in SQL on PostgreSQL, with every transformation written as a table expression (derived tables, CTEs, views, and SQL functions that return tables). Python is used only to download and unzip the source files.

---

## Datasets

The project uses three datasets from two sources. SEC filings identify companies by CIK, while price data uses ticker symbols, so the SEC ticker file is the bridge that links the other two.

| Dataset | Source | Contents | Size | How it is used |
|---|---|---|---|---|
| Financial Statement Data Sets | U.S. Securities and Exchange Commission | Numeric facts from every 10-K and 10-Q, in four linked tables: sub (filings), num (facts), pre (statement placement), tag (tag definitions) | 45–54 MB zipped per quarter; millions of fact rows per quarter | All financial metrics, plus filing dates and filing-quality signals. Eight quarters, 2023 Q1 to 2024 Q4 |
| Company tickers and exchanges | U.S. Securities and Exchange Commission | One row per listed security: CIK, company name, ticker, exchange | Thousands of rows | Bridge from CIK to ticker symbol |
| Daily stock prices | Stooq | Open, high, low, close, and volume per trading day for U.S. stocks and ETFs; close is adjusted for splits | Over 1 GB unzipped; tens of millions of rows | Stock returns after each filing, and a market benchmark (an S&P 500 ETF) for excess returns |

---

## Methodologies

### Discovery

Each dataset is profiled with SQL before any cleaning: row counts, null counts per column, distinct values for categorical fields (form type, fiscal period, unit), the most frequent tags, and the share of tags that are custom. For prices, discovery checks date coverage per ticker, gaps in trading days, and zero or negative prices. For the bridge, it measures how many SEC filers have a ticker and how many of those tickers exist in the price data.

Discovery also includes researching the tagging standard. The SEC tag table documents every tag: its data type (for example, monetary or shares), whether it is an instant (a balance on a date) or a duration (a total over a period), its natural balance (credit or debit), its label, and its definition. Standard tags come from the US-GAAP taxonomy, the reporting standard all filers share. Custom tags are ones a company defines for itself, flagged with custom = 1. Tag definitions are read before any tag is mapped to a metric.

### Structuring

Raw files are bulk-loaded into staging tables, kept separate from clean tables. Stooq's integer dates are converted to DATE, and its ".US" ticker suffix is removed so tickers match the SEC file.

The target structure is defined first, as a metric dictionary stored in the database. Each metric has a definition, a period type, an expected sign, and the US-GAAP tags that map to it:

| Metric | What it measures | Period | Allowed sign | Example source tags |
|---|---|---|---|---|
| Revenue | Sales from normal operations | D | ≥ 0 | Revenues; RevenueFromContractWithCustomerExcludingAssessedTax; SalesRevenueNet |
| Cost of revenue | Direct cost of goods and services sold | D | ≥ 0 | CostOfRevenue; CostOfGoodsAndServicesSold |
| Gross profit | Revenue minus cost of revenue | D | Any | GrossProfit |
| Operating income | Profit from core operations | D | Any | OperatingIncomeLoss |
| Net income | Bottom-line profit or loss | D | Any | NetIncomeLoss; ProfitLoss |
| Diluted EPS | Net income per diluted share (USD per share) | D | Any | EarningsPerShareDiluted |
| Total assets | Everything the company owns | I | > 0 | Assets |
| Current assets | Assets expected to turn into cash within a year | I | ≥ 0 | AssetsCurrent |
| Total liabilities | Everything the company owes | I | ≥ 0 | Liabilities |
| Current liabilities | Obligations due within a year | I | ≥ 0 | LiabilitiesCurrent |
| Stockholders' equity | Assets minus liabilities, owned by shareholders | I | Any | StockholdersEquity; StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest |
| Liabilities and equity | Balance-sheet total that must equal total assets | I | > 0 | LiabilitiesAndStockholdersEquity |
| Cash | Cash and cash equivalents | I | ≥ 0 | CashAndCashEquivalentsAtCarryingValue |
| Operating cash flow | Cash generated by operations | D | Any | NetCashProvidedByUsedInOperatingActivities |
| Capital expenditures | Cash spent on property and equipment | D | ≥ 0 | PaymentsToAcquirePropertyPlantAndEquipment |

Period: I = instant, D = duration. The SEC facts are then pivoted from one row per fact to one row per company per period (company_financials). Daily prices are restructured into returns per filing: the return from the first trading day after the filing date to 20 and 60 trading days later, computed with window functions (LEAD) over each ticker's prices.

### Data cleaning

| Problem | Example | Planned SQL fix |
|---|---|---|
| Inconsistent labels | Revenue appears as Revenues, SalesRevenueNet, or RevenueFromContractWithCustomerExcludingAssessedTax | A tag_map lookup table, joined to the facts so many tags map to one standard metric |
| Duplicates and restatements | The same company-period value appears in several filings with different numbers | A CTE with ROW_NUMBER() OVER (PARTITION BY company, period, metric ORDER BY filed DESC) |
| Mixed periods and units | Values cover 0, 1, or 4 quarters; USD, shares, and other currencies share one column | WHERE filters driven by the expected period and unit stored per metric in the dictionary |
| Missing values | Not every company reports every metric; banks have no gross profit or current assets | COUNT and SUM(CASE WHEN ... IS NULL) per metric and industry; COALESCE where a fallback tag exists |
| Inconsistent fiscal calendars | Fiscal years end in different months | Use the period-end date and fiscal year fields instead of the file's quarter label |
| Bad prices | Zero or negative closes, missing trading days | Excluded with WHERE filters; gaps counted per ticker |
| Outliers | One-day price moves over 50%, margins beyond ±1,000% | Flagged with PERCENT_RANK() and reviewed, not deleted automatically |

### Improving

The SEC financials are strengthened with data from the other two datasets:

- **Stock returns:** each filing is linked to its company's prices through the CIK-to-ticker bridge, adding 20- and 60-day returns and excess returns over the market benchmark.
- **Industry groups:** each company's 4-digit SIC code is rolled up into SIC divisions (manufacturing, finance, services, and so on), so results can be reported for individual companies (CIK), industries (SIC code), and divisions.
- **Derived metrics:** margins, year-over-year changes (LAG), and balance-sheet ratios.
- **Filing-quality flags:** each filing gets flags for failed validation checks, later amendment, and its share of custom tags. These flags become analysis variables for research question 3.

**Company groups and individual companies:** each company is identified by its CIK, a 10-digit number the SEC assigns that stays the same even when the company changes its name or ticker. Companies are grouped into industries by their 4-digit SIC code, and industries roll up into SIC divisions:

| SIC range | Division |
|---|---|
| 0100–0999 | Agriculture, forestry, fishing |
| 1000–1499 | Mining |
| 1500–1799 | Construction |
| 2000–3999 | Manufacturing |
| 4000–4999 | Transportation, communications, utilities |
| 5000–5199 | Wholesale trade |
| 5200–5999 | Retail trade |
| 6000–6799 | Finance, insurance, real estate |
| 7000–8999 | Services |
| 9100–9999 | Public administration and nonclassifiable |

The division table is stored in the database and joined to every company, so results are reported at three levels: individual company, industry, and division.

### Validating

Every value must pass these checks before it reaches a published table. Rows that fail go to a rejects table with the reason instead of being silently dropped.

| Check | Rule | How it is enforced in SQL |
|---|---|---|
| Identifier format | CIK is a 10-digit number; accession number (adsh) matches nnnnnnnnnn-nn-nnnnnn. SEC identifiers have no check digit, so format is validated instead | CHECK constraints using regular expressions, for example `adsh ~ '^\d{10}-\d{2}-\d{6}$'` |
| Identifier present with every value | Every fact has a filing ID, tag, and value; every fact's filing exists in the submissions table | NOT NULL constraints; FOREIGN KEY from num to sub on adsh |
| Allowed values | Form in 10-K, 10-Q, 10-K/A, 10-Q/A; fiscal period in FY, Q1–Q4; unit matches the metric | CHECK constraints and dictionary joins; other values sent to rejects |
| Mapped tags only | Every tag used exists in the tag table and maps to a dictionary metric | FOREIGN KEY from tag_map to the tag table and the metric dictionary |
| Sign and range | Each metric respects its allowed sign (for example, total assets > 0) | CHECK constraint driven by the dictionary |
| Formula checks | Total assets = liabilities and equity; gross profit = revenue − cost of revenue (within 1%) | Validation query over a derived table; failures flagged, not deleted |
| Join coverage | Share of filers matched to a ticker, and of tickers matched to prices | Match-rate queries with LEFT JOIN and COUNT |
| No look-ahead | Every return window starts after the filing date | CHECK that the window start date is later than sub.filed |
| Row-count reconciliation | Rows in = rows kept + rows rejected at every stage | An audit table logging counts after each step |
| Safe loading | A failed load never leaves half-loaded data | Each load wrapped in a transaction |

### Publishing

Final tables are published as views in a separate reporting schema of the database: company_financials, filing_returns, and data_quality_report. Analysts get read-only access through a database role (GRANT SELECT), and cannot see or change staging tables. Each published view is described in a data dictionary table, and the final tables are copied to a hosted Supabase database (cloud PostgreSQL) so others can query them without access to the working database. They are also exported to CSV.

### SQL approach

| Table expression | Where it is used |
|---|---|
| Derived table | Validation checks, match rates, and missing-value counts |
| Common table expression (CTE) | Deduplication, the long-to-wide pivot, and return windows; chained CTEs for multi-step logic |
| View | Filtered facts and every published table |
| Table-returning SQL function | Financials and returns for a given industry and fiscal year, used by the analysis queries |

---

## Obstacles

### Time obstacles

The scope is fixed at eight quarters, 15 metrics, and two return windows. Mapping tags to metrics is the biggest time risk, so mapping stops at the tags that cover most companies, and the rest are reported as unmapped. Work follows the methodology order, and extra years or metrics are added only after the core pipeline is finished and validated.

### Data leaking in machine learning

The main risk is look-ahead bias. A quarter's results are not public until the filing date, often 40 to 90 days after the period ends, so returns are always measured from the filing date (sub.filed), never the period end. Amended values were not known when the original report came out, so the return analysis uses the originally filed values while company_financials uses the latest ones. If a predictive model is added, training and test data are split by time, not at random.

### Scaling of data queries

The facts table and the price table each run to tens of millions of rows. Queries filter as early as possible, load one quarter at a time, and use indexes on the join keys (adsh, tag, and ticker plus date). Execution plans (EXPLAIN ANALYZE) are checked for the heaviest queries, and SELECT * is never run against raw tables.

### Data quality evaluations

Data quality is measured, not assumed. The data_quality_report records completeness (share of companies with each metric), validity (share passing allowed-value rules), consistency (share passing formula checks), and match rate (share of filers linked to prices), by industry and quarter.

### Reproducibility and documentation

Numbered SQL scripts rebuild everything from the raw files when run in order. Download dates and file versions are recorded, every stage writes to the audit table, and the scripts, data dictionary, and a README live in a Git repository.

### Avoiding selection bias

The SEC ticker file lists currently listed securities, so companies acquired, delisted, or bankrupt during 2023–2024 may have no ticker. Dropping them would leave only survivors and inflate average returns. The project reports how many filers drop out at each join and compares their financials with matched companies, so the size of this bias is visible. Results are also compared within industries, because banks and insurers lack some metrics by design.

### Data combining and integration challenges

The datasets share no common key: CIK links to ticker, and ticker links to the Stooq symbol. One company can have several tickers (share classes such as GOOGL and GOOG), so one primary ticker per company is chosen by trading volume. Tickers also change and get reused over time. Filing dates do not line up with trading days, so a filing made on a weekend or holiday is matched to the next trading day.

---

## Deliverables

- Numbered SQL scripts for every stage (load, discover, structure, clean, improve, validate, publish, analyze), commented and run in order
- Published views company_financials, filing_returns, and data_quality_report, also exported as CSV
- The metric dictionary, tag map, and validation rules stored as database tables
- A short written analysis answering the four research questions, with the queries behind each result

---

## Sources

- [SEC Financial Statement Data Sets](https://www.sec.gov/data-research/sec-markets-data/financial-statement-data-sets)
- [SEC Financial Statement Data Sets documentation](https://www.sec.gov/files/aqfsn_1.pdf)
- [SEC company tickers and exchanges file](https://www.sec.gov/files/company_tickers_exchange.json)
- [Stooq historical data downloads](https://stooq.com/db/h/)
- [QuantStart: An Introduction to Stooq Pricing Data](https://www.quantstart.com/articles/an-introduction-to-stooq-pricing-data/)
