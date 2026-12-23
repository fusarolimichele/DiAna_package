# Sample Data on Drug Administration

A dataset containing information on drugs administered to individuals,
including substance names, and roles.

## Usage

``` r
sample_Drug
```

## Format

A data.table with 4 variables:

- primaryid:

  Unique identifier for each individual (`numeric`).

- drug_seq:

  Sequence number identifying the specific drug in the report
  (`integer`).

- substance:

  Name of the drug substance (active ingredient), as standardized using
  DiAna_Dictionary (`factor`).

- role_cod:

  Role code indicating the role of the drug (`ordered`), with levels
  `PS` for primary suspect, `SS` for secondary suspect, `C` for
  concomitant, `I` for interacting.

## Source

https://github.com/PVverse/DiAna/tree/main/data-raw/cleaning

## Details

This subset of Drug provides detailed information on drugs administered
to individuals, specifying their suspected roles in the context of
adverse drug reactions.

## Sampling

The sample datasets contain all the records of 1,000 reports
(`primaryid`) drawn at random from `Demo` in the DiAna data of quarter
23Q1, kept in every table. They show the structure of the data and are
used in examples and tests; they are not representative of FAERS for
analysis. See `data-raw/sample_data.R` in the package repository.
