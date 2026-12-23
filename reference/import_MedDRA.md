# Import MedDRA Data

This function imports MedDRA (Medical Dictionary for Regulatory
Activities) data from a CSV file and assigns it as `MedDRA` in `env`.

## Usage

``` r
import_MedDRA(env = parent.frame(), primary = TRUE)
```

## Arguments

- env:

  The environment where the table is assigned. Defaults to the
  environment
  [`import()`](https://pvverse.github.io/DiAna/reference/import.md) is
  called from: your workspace when called from the console or a script,
  or the calling function's own environment when called inside a
  function.

- primary:

  Logical: keep only the primary SOC of each PT? Default `TRUE`, so that
  each event counts once. `FALSE` returns every SOC a PT belongs to,
  e.g. to find all the PTs under a SOC. Do not use it to count or to
  perform disproportionality analyses by SOC, HLGT or HLT: a PT would
  count several times.

## Value

A data.table with columns soc, hlgt, hlt and pt, in lowercase. With
`primary = FALSE`, also `primary_soc`, if the file has it.

## Details

The function reads `here()/external_sources/meddra.csv`, which has every
SOC of each PT and a column `primary_soc` that marks the primary one. If
that file is missing or has no `primary_soc`, `primary = TRUE` reads
`meddra_primary.csv`, the file used by earlier versions of DiAna, which
has only the primary SOCs (and the additional column `def`). If neither
can be used, it stops and explains how to obtain the MedDRA data.

## See also

The article "Where the DiAna data comes from" explains how to prepare
this file from your MedDRA release:
<https://pvverse.github.io/DiAna/articles/DiAna_data.html#meddra>.

## Examples

``` r
# This example requires a specific file that can only be available with a MedDRA subscription.
if (file.exists(file.path(here::here(), "external_sources", "meddra.csv"))) {
  import_MedDRA()
}
```
