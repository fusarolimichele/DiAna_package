# Extract Standardised MedDRA Queries (SMQs)

This function extracts and organizes Standardised MedDRA Queries (SMQs)
from an external CSV file. The function categorizes SMQs into different
levels and provides either a "Narrow" scope or all available terms.

## Usage

``` r
extractSMQ(Narrow = TRUE)
```

## Arguments

- Narrow:

  Logical, default is `TRUE`. If `TRUE`, only the "Narrow" scope SMQs
  are returned. If `FALSE`, all SMQs are included.

## Value

A named list where each element corresponds to an SMQ group. The names
represent the SMQ category, and the values are character vectors of
Preferred Terms (PTs) associated with that SMQ.

## Details

The function reads the SMQ dictionary from
`external_sources/smq_dictionary.csv`. SMQs are part of MedDRA, which
requires a subscription from MedDRA MSSO, so DiAna cannot distribute
this file. Prepare it from your MedDRA release as a semicolon-separated
file with the columns:

- `SMQ_1` to `SMQ_5`: the SMQ the term belongs to, at each level of the
  SMQ hierarchy (level 1 being the broadest);

- `pt`: the Preferred Term, in lowercase as in DiAna's `Reac`;

- `NB`: the scope of the term in the SMQ, `"Narrow"` or `"Broad"`.

The function processes five hierarchical levels (`SMQ_1` to `SMQ_5`) and
assigns Preferred Terms (PTs) accordingly, filtering by "Narrow" scope
if requested.

## Note

If the required SMQ dictionary file is missing, the function stops
execution and returns an error message.

## Examples

``` r
# Requires an SMQ dictionary prepared from a MedDRA subscription
if (file.exists(file.path(here::here(), "external_sources", "smq_dictionary.csv"))) {
  smq_list <- extractSMQ(Narrow = TRUE)
  smq_list <- extractSMQ(Narrow = FALSE)
}
```
