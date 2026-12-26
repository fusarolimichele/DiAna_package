# Disproportionality Analysis for Drug-Event Combinations

This function performs a disproportionality analysis for drug-event
combinations in the FAERS dataset, calculating various metrics such as
the Reporting Odds Ratio (ROR), Proportional Reporting Ratio (PRR),
Relative Reporting Ratio (RRR), and Information Component (IC). Contrary
to
[`disproportionality_analysis()`](https://pvverse.github.io/DiAna/reference/disproportionality_analysis.md),
it calculates the association based on number of reports, and not based
on the Drug and Reac database. For a more flexible application of other
disproportionality measures, you can look at [this
vignette](https://CRAN.R-project.org/package=pvda) of the pvda R
package.

## Usage

``` r
disproportionality_comparison(
  drug_count = length(pids_drug),
  event_count = length(pids_event),
  drug_event_count = length(intersect(pids_drug, pids_event)),
  tot = nrow(Demo),
  print_results = TRUE
)
```

## Arguments

- drug_count:

  An integer representing the number of reports for the drug of
  interest. Default is the length of `pids_drug`.

- event_count:

  An integer representing the number of reports for the event of
  interest. Default is the length of `pids_event`.

- drug_event_count:

  An integer representing the number of reports for the drug-event
  combination. Default is the length of the intersection of `pids_drug`
  and `pids_event`.

- tot:

  An integer representing the total number of reports in the dataset.
  Default is the number of rows in the `Demo` table.

- print_results:

  A logical to control whether the results should also be printed,
  besides being stored in the results.

## Value

This function prints a contingency table and several disproportionality
metrics (which are also stored in a list):

- `ROR`: Reporting Odds Ratio with confidence intervals.

- `PRR`: Proportional Reporting Ratio with confidence intervals.

- `RRR`: Relative Reporting Ratio with confidence intervals.

- `IC`: Information Component with confidence intervals.

- `IC_gamma`: Gamma distribution-based Information Component with
  confidence intervals.

## Details

The function constructs a contingency table for the drug-event
combination and computes the following metrics:

- `ROR`:

  Reporting Odds Ratio: Fisher's conditional maximum-likelihood odds
  ratio with its exact confidence interval (see the section below).

- `PRR`:

  Proportional Reporting Ratio: The expected probability of the event is
  calculated on the population not having the drug of interest.

- `RRR`:

  Relative Reporting Ratio: The expected probability of the event is
  calculated on the entire population.

- `IC`:

  Information Component: A measure based on Bayesian confidence
  propagation neural network models. It is the log2 of the shrunk RRR.

- `IC_gamma`:

  Gamma distribution-based Information Component: An alternative IC
  calculation using the gamma distribution. It is more appropriate for
  small databases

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
[`disproportionality_analysis()`](https://pvverse.github.io/DiAna/reference/disproportionality_analysis.md),
[`disproportionality_trend()`](https://pvverse.github.io/DiAna/reference/disproportionality_trend.md)

## Examples

``` r
# Example usage
disproportionality_comparison(
  drug_count = 100, event_count = 50,
  drug_event_count = 10, tot = 10000
)
#>     E   nE
#> D  10   90
#> nD 40 9860
#> 
#> 
#> ROR = 27.34 (11.82-57.81)
#> PRR = 24.75 (12.74-48.1)
#> RRR = 20 (10.44-38.3)
#> IC = 3.39 (2.32-4.12)
#> IC_gamma = 3.35 (2.36-4.15)
```
