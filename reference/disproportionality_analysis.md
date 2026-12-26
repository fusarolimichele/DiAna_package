# Perform Disproportionality Analysis

performs disproportionality analysis and returns the results, which can
be plotted using
[`render_forest()`](https://pvverse.github.io/DiAna/reference/render_forest.md).
Look at the DiAna website fore extensive tutorials to practically use
the function
(`vignette("Disproportionality Analysis", package = "DiAna")`) and to
design and run disproportionality analysis based on expected biases
(`vignette("Causal Inference", package = "DiAna")`) Contrary to
[`disproportionality_comparison()`](https://pvverse.github.io/DiAna/reference/disproportionality_comparison.md),
it calculates the association based on the Drug and Reac database, and
not based on number of reports. See
[`disproportionality_trend()`](https://pvverse.github.io/DiAna/reference/disproportionality_trend.md)
for investigating how disproportionality changed through time.

## Usage

``` r
disproportionality_analysis(
  drug_selected,
  reac_selected,
  temp_drug = Drug,
  temp_reac = Reac,
  meddra_level = "pt",
  drug_level = "substance",
  restriction = "none",
  minimum_cases = 3,
  frequentist_threshold = 1,
  log2_threshold = 0,
  multiple_comparison = TRUE,
  store_pids = FALSE,
  save_in_excel = FALSE,
  file_name = "disproportionality_results"
)
```

## Arguments

- drug_selected:

  A list of drugs for analysis. Can be a list of lists (to collapse
  terms together).

- reac_selected:

  A list of adverse events for analysis. Can be a list of lists (to
  collapse terms together).

- temp_drug:

  Drug dataset. Can be set to sample_Drug for testing

- temp_reac:

  Reac dataset. Can be set to sample_Reac for testing

- meddra_level:

  The desired MedDRA level for analysis (default is "pt").

- drug_level:

  The desired drug level for analysis (default is "substance"). If set
  to "custom" allows a list of lists for reac_selected (collapsing
  multiple terms).

- restriction:

  Primary IDs to consider for analysis (default is "none", which
  includes the entire population). If set to
  Demo\[!RB_duplicates_only_susp\]\$primaryid, for example, allows to
  exclude duplicates according to one of the deduplication algorithms.
  An empty vector (e.g. from a filter that matched no reports) gives an
  error.

- minimum_cases:

  Threshold of minimum cases for identifying a signal (default is 3).

- frequentist_threshold:

  Threshold for defining the significance of the lower limit of the
  Reporting Odds Ratio (default is 1).

- log2_threshold:

  Threshold for defining the significance of the lower limit of the
  Information Component (default is 0).

- multiple_comparison:

  Logical specifying whether to perform Bonferroni correction for
  multiple testing on the ROR. Default to TRUE. Particularly important
  when running the disproportionality on many combinations.

- store_pids:

  Logical specifying whether to store primaryids recording the drug and
  primaryids recording the event as lists. Default to FALSE.

- save_in_excel:

  Whether to also save the results in an Excel file, `file_name`.
  Default `FALSE`.

- file_name:

  Name of the Excel file, used if `save_in_excel = TRUE`. The extension
  `.xlsx` is added if missing. The lists of primaryids
  (`store_pids = TRUE`) are not saved.

## Value

A data.table containing disproportionality analysis results.

## Reporting odds ratio (ROR)

DiAna's ROR is the conditional maximum-likelihood estimate of the odds
ratio from Fisher's exact test
([`stats::fisher.test()`](https://rdrr.io/r/stats/fisher.test.html)),
with its exact 95% confidence interval; the p-value used for the
Bonferroni correction comes from the same test. Estimates and limits are
returned, and compared with the thresholds, in full precision; only the
labels are rounded, to two decimals.

This is not the classic ROR, `(a * d) / (b * c)`, with Woolf's
log-normal confidence interval, used by many studies and tools. The
point estimates are nearly identical, but with few cases the exact
interval is wider, and the two can disagree on whether the lower limit
exceeds 1. For example, with 1 case, 10 other reports of the event, 50
other reports of the drug and 5,000 other reports, the exact interval is
0.22-72.59 and Woolf's is 1.26-79.60. Results can therefore differ from
tools using Woolf's ROR, mostly below about 5 cases; `minimum_cases`
(default 3) already excludes the sparsest combinations from signal
detection.

## See also

Other disproportionality functions:
[`disproportionality_comparison()`](https://pvverse.github.io/DiAna/reference/disproportionality_comparison.md),
[`disproportionality_trend()`](https://pvverse.github.io/DiAna/reference/disproportionality_trend.md)

## Examples

``` r
disproportionality_analysis(
  drug_selected = "paracetamol",
  reac_selected = "overdose",
  temp_drug = sample_Drug,
  temp_reac = sample_Reac
)
#>      substance    event   D_E  D_nE     D  nD_E     E nD_nE ROR_median
#>         <fctr>    <ord> <num> <num> <num> <num> <num> <num>      <num>
#> 1: paracetamol overdose     5    46    51    10    15   939   10.14465
#>    ROR_lower ROR_upper IC_median  IC_lower IC_upper              label_ROR
#>        <num>     <num>     <num>     <num>    <num>                 <char>
#> 1:  2.611834  34.22017  2.120294 0.5581144 3.104894 10.14 (2.61-34.22) [5]
#>               label_IC Bonferroni ROR_signal IC_signal
#>                 <char>     <lgcl>      <ord>     <ord>
#> 1: 2.12 (0.56-3.1) [5]       TRUE        SDR       SDR
```
