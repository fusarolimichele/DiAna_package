# Format Input for Disproportionality Analysis

This function formats the input of drug and reac selected for
disproportionality analysis. It ensures the input is in the correct list
format and processes it to meet specific structural requirements,
allowing the researcher for a greater freedom in calling the function.

## Usage

``` r
format_input_disproportionality(input)
```

## Arguments

- input:

  A list or an object that can be converted to a list (specifically,
  drug_selected and reac_selected).

## Value

A formatted list of drugs or events suitable for disproportionality
analysis

## Details

Terms can be collapsed in named groups with
`list("TGA" = list("aripiprazole", "brexpiprazole"))` or with
`c("TGA" = list("aripiprazole", "brexpiprazole"))`. With
[`c()`](https://rdrr.io/r/base/c.html), R itself renames the terms
"TGA1", "TGA2", and so on. Names numbered in this way (from 1,
consecutive) are therefore put back in one group, with a message. If
they are instead separate groups, such as "vitamin b1" and "vitamin b2",
give each as a list:
`list("vitamin b1" = list("thiamine"), "vitamin b2" = list("riboflavin"))`.

## Examples

``` r
input <- format_input_disproportionality(c("TGA" = list(
  "aripiprazole",
  "brexpiprazole",
  "cariprazine"
)))
#> Terms named "TGA1" to "TGA3" are analyzed together as "TGA". To keep them separate, see the details in ?format_input_disproportionality.
```
