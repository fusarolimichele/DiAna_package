# Where the DiAna data comes from

DiAna does not analyze the raw FDA Adverse Event Reporting System
(FAERS) files. It works on a cleaned version of FAERS that is rebuilt at
every quarterly update and shared on the Open Science Framework (OSF),
where
[`setup_DiAna()`](https://pvverse.github.io/DiAna/reference/setup_DiAna.md)
downloads it from. This article summarizes how that data is built and
what to keep in mind when analyzing it.

The code of every step is in the
[`data-raw/cleaning`](https://github.com/PVverse/DiAna/tree/main/data-raw/cleaning)
folder of the DiAna repository. The reasons behind the main choices are
in [Why it is cleaned this way](#why-it-is-cleaned-this-way). To cite
the cleaned data: Fusaroli M, Giunchi V. DiAna: Repository for FAERS
cleaning and analysis. 2023.
[doi:10.17605/OSF.IO/ZQU89](https://doi.org/10.17605/OSF.IO/ZQU89).

## The cleaning in brief

Raw FAERS cannot be analyzed as it is: it is split into separate files
for every quarter since 2004, its format changed over time, many fields
are free text, and the same case can appear several times. The DiAna
cleaning turns it into a single, consistent database:

- **One database for all quarters.** All quarters since 2004, from both
  the legacy system (LAERS) and the current one (FAERS), are merged into
  one set of tables with the same variable names and coding throughout.
- **Standard terms.** Drug names are translated into active ingredients,
  events and indications into current MedDRA Preferred Terms, and
  countries, routes, dose forms and other free-text fields into standard
  values.
- **Comparable measures.** Ages are in days, weights in kilograms and
  durations in days; implausible values are set to missing rather than
  kept.
- **Dates kept as recorded.** Invalid dates are removed and incomplete
  ones are not completed, and the time to onset is computed for each
  drug.
- **One report per case.** Nullified reports, older versions of the same
  case and duplicated identifiers are removed, as are reports without
  any drug or any event.
- **Flags for selection.** Probable duplicates, premarketing (clinical
  trial) reports and literature reports are kept but flagged, so each
  study can decide whether to exclude them.
- **Ready-to-use tables.** The result is split into the tables listed
  below, which
  [`import()`](https://pvverse.github.io/DiAna/reference/import.md)
  loads for each quarter.

The rest of this article describes these steps in more detail.

## The source: FAERS quarterly data

The FDA publishes FAERS as [quarterly data
extracts](https://fis.fda.gov/extensions/FPD-QDE-FAERS/FPD-QDE-FAERS.html).
DiAna uses the ASCII files, in which fields are separated by `$`. A few
things about these files shape everything that follows:

- **Quarters refer to when the FDA received a report**, not to when the
  event happened. The first quarter is January-March 2004, but reports
  can describe events that occurred earlier.
- **Each quarter is split into seven files**: DEMO (demographic and
  administrative information), DRUG (medicinal products), REAC (adverse
  events), OUTC (outcomes), RPSR (report sources), THER (therapy dates)
  and INDI (indications). From 19Q1 a DELETED file lists reports to be
  removed.
- **The system changed in 2012.** Until 12Q2 the data come from the
  Legacy AERS (LAERS), based on individual safety reports; from 12Q3
  from FAERS, based on cases with numbered versions. Variable names and
  coding differ between the two, and also between FAERS quarters.
- **`primaryid` identifies one version of a case** (`caseid`). It links
  the tables: DEMO has one row per `primaryid`; DRUG, REAC, OUTC and
  RPSR can have several. THER and INDI link to DRUG through `primaryid`
  and `drug_seq`.

## How the data is cleaned

The cleaning runs in this order:

1.  **Download and storage.** All quarterly ASCII files are downloaded
    and stored in a compact format (Parquet). Known formatting errors
    are corrected (for example missing line breaks in three DRUG files
    of 2011).
2.  **Merging the quarters.** For each table, all LAERS and FAERS
    quarters are merged into one. Variable names are standardized,
    columns never filled (mostly for privacy) are removed, duplicated
    columns are combined, empty strings become missing values, and each
    report records its quarter.
3.  **Standardization** of the fields that FAERS does not code
    consistently:
    - **Events and indications** (`pt`, `indi_pt`, `drug_rec_act`):
      terms that are not current MedDRA Preferred Terms (older MedDRA
      versions, Low Level Terms, misspellings) are translated where
      possible.
    - **Drugs**: free-text drug names (brand names, active ingredients,
      abbreviations, misspellings) are translated into active
      ingredients with the [DiAna
      dictionary](https://doi.org/10.1007/s40264-023-01391-4). Products
      with several ingredients become one row per ingredient.
    - **Sex**: only `F` and `M` are kept; other values become missing.
    - **Age and weight**: converted to days and kilograms. Implausible
      values (over 122 years, over 635 kg) become missing. Age groups
      are recomputed from the age.
    - **Country**: country codes are translated into country names.
    - **Reporter occupation**: only the standard codes are kept.
    - **Dates**: dates before 1985 or after the end of the latest
      quarter become missing. Incomplete dates (year only, or year and
      month) are kept as they are rather than completed, to avoid
      inventing precision.
    - **Therapy**: durations are converted to days, and missing start or
      end dates are imputed from the duration where possible. Route,
      dose form, dose frequency, dechallenge and rechallenge are
      standardized.
4.  **Time to onset** is computed for each drug as the days from its
    start date to the event date (day 1 being the first day of therapy).
5.  **Removing reports:**
    - nullified reports listed in the DELETED files;
    - duplicated `primaryid`, keeping the most recent quarter;
    - earlier versions of the same case, keeping the most recent;
    - duplicated manufacturer report numbers, keeping the most recent;
    - reports without any drug or any event.
6.  **Flagging reports**, which are kept but marked:
    - `premarketing`: reports from clinical trials, identified from the
      drug names (e.g. pre-registration codes, placebo);
    - `literature`: reports from the scientific literature;
    - `RB_duplicates` and `RB_duplicates_only_susp`: probable duplicates
      found by a rule-based algorithm (identical event date, sex,
      reporter country, age, weight, events and drugs; the second
      considers only suspected drugs). In each group of duplicates, the
      most recent report is not flagged.
7.  **Splitting into the DiAna tables** listed below.

## Why it is cleaned this way

Many cleaning choices have no single right answer. These are the reasons
behind the main ones, so that you can judge whether they suit your
study. The counts refer to the data up to 25Q4 or 26Q1.

### Reading and merging the files

- **Quotes and `#` are read as plain text.** They appear inside drug
  names and other free text, and treating them as special characters
  breaks rows.
- **Three DRUG files (11Q2, 11Q3 and 11Q4) are repaired.** In each, a
  missing line break joins two records into one.
- **Images, confidentiality flags and dates of death are left out.**
  They exist only in LAERS, and FAERS dropped them, mainly for privacy.
- **Rows without an event, indication or outcome are removed** from
  REAC, INDI and OUTC, because they carry no information.

### Events and indications

FAERS should contain only MedDRA Preferred Terms, but reports keep the
terms of the MedDRA version in use when they were coded, and some
contain Low Level Terms or misspellings. Terms are looked up in this
order: current PTs, Low Level Terms (current ones first), then a list of
manual corrections. A few corrections come before MedDRA, where its link
is wrong for FAERS: “aplasia” is linked to “congenital aplasia”, but is
mostly reported for bone marrow aplasia after chemotherapy. Terms that
are still not found are kept as reported.

### Drugs

Drug names are free text: brand names, ingredients, abbreviations and
misspellings of the same drug would otherwise count as different drugs.
The [DiAna dictionary](https://doi.org/10.1007/s40264-023-01391-4) makes
the translation open, so that it can be checked, corrected and
reproduced.

- **Combinations are split into ingredients**, so that each ingredient
  can be studied whichever product it was taken in.
- **Names that are not translated are kept**, with “drug translation not
  found” as `substance`, so that their reports still count in the totals
  and the names can be translated later. “Unspecified” drugs are kept
  too.
- **Names with a `?` are tried with a hyphen, a space, an apostrophe or
  nothing in its place**, because the FDA writes `?` for characters it
  cannot store (e.g. “co?careldopa”).

### Sex, age and weight

- **Sex.** The FDA documentation allows F, M and UNK. Other codes also
  appear: NS (about 109,000 reports until 14Q2), and P, I and T (340
  reports, all from 2019 and all sent by FDA-CTU). Their meaning is not
  documented, so they become missing rather than being guessed.
- **Missing units.** An age without a unit is read as years, and a
  weight without a unit as kilograms, the most common units.
- **Negative ages and weights are made positive**, as the minus sign is
  most likely a typing error (e.g. “-08”).
- **Limits.** 122 years is the oldest documented human age and 635 kg
  the heaviest documented weight, so higher values must be errors. This
  includes ages such as “60 decades”: probably 60 years, but it cannot
  be known.
- **Age groups are recomputed** because the reported group does not
  always agree with the reported age: neonate (under 28 days), infant
  (up to 1 year), child (2-11), teenager (12-17), adult (18-64) and
  elderly (65 or more).

### Dates, durations and time to onset

- **Incomplete dates are not completed.** Turning “2015” into 1 January
  2015 would create false precision, and false peaks on the first day of
  months and years. They still give the year, but durations and times to
  onset are computed only from complete dates.
- **The duration comes from the start and end dates when both are
  complete**, and otherwise from the reported duration. The two mostly
  differ by rounding, since the FDA sometimes counts the first day as 0
  and DiAna counts it as 1. Reported durations over 50 years become
  missing.
- **Time to onset has one event date per report.** FAERS records a
  single date even when there are several events, so the time to onset
  describes the report, not each event.
- **Null or negative times to onset are removed only for events before
  2013**, when incomplete dates were completed automatically and are
  unreliable. Later ones are kept, because they may be true: the drug
  may have been started after the event, for example to treat it. They
  are about 19% of the recorded times to onset, so consider a
  sensitivity analysis without them.

### Route, dose form and frequency

These fields are free text and are translated with manually reviewed
lists. When the route is missing, it is inferred from the dose form
where possible. Amounts are left as reported: their unit is often the
dose form (e.g. “1 tablet”), so they can only be standardized drug by
drug.

### Which reports are removed, and which are only flagged

DiAna **removes** a report when it is clearly superseded or unusable,
and only **flags** it when that is a matter of judgment.

- **Nullified reports** are removed because the FDA or the manufacturer
  withdrew them, for example after merging two cases. This also keeps
  the data closer to the FDA public dashboard.
- **Earlier versions of a case** are removed because each version
  replaces the previous one.
- **Reports with the same manufacturer number and the same
  manufacturer** are treated as the same case, and the most recent is
  kept. They can differ more than two versions of a case do, but most
  likely describe the same one.
- **Reports without a drug or an event** are removed because the FDA
  requires both for a valid report. “No medication” does not count as a
  drug, nor “no adverse event” as an event, while drugs that are not
  translated or are “unspecified” do count.
- **Premarketing and literature reports are flagged**, because whether
  they belong in an analysis depends on the question. Premarketing
  reports are recognized from the drug name (e.g. a development code or
  a placebo), so some may be missed.
- **Probable duplicates are flagged**, because different patients can
  share all the compared fields, especially when many are missing.
  `RB_duplicates` compares all the drugs and is the more cautious (18%
  of reports up to 25Q4); `RB_duplicates_only_susp` compares only the
  suspected drugs and flags more (21%). Drugs that are not translated or
  are “unspecified” are not compared, because they do not say which drug
  was taken: reports are matched on the rest. Both flags need identical
  values, so duplicates with a typing error or a missing field in one
  copy are not found.

## The tables you work with

[`import()`](https://pvverse.github.io/DiAna/reference/import.md) loads
these tables for a quarter (the sample datasets shipped with DiAna, such
as `sample_Demo`, have the same structure):

| Table | One row per | Contents |
|----|----|----|
| `DEMO` | report | sex, age, weight, countries, dates, reporter, flags |
| `DEMO_SUPP` | report | case identifiers, version, manufacturer, quarter, report source |
| `DRUG` | report and drug | active ingredient (`substance`) and role (`role_cod`: PS, SS, I, C) |
| `DRUG_NAME` | report and drug | the drug name as reported |
| `DRUG_SUPP` | report and drug | route, dose form, dechallenge, rechallenge, lot |
| `DOSES` | report and drug | dose, unit, frequency, cumulative dose |
| `REAC` | report and event | event (MedDRA PT) and rechallenged event |
| `INDI` | report, drug and indication | indication (MedDRA PT) |
| `OUTC` | report and outcome | seriousness outcome |
| `THER` | report and drug | start and end dates, duration, time to onset |

## What to keep in mind when analyzing

- **Missing is not negative.** A report without a recorded outcome is
  not known to be non-serious; a missing sex or age is unknown. This is
  why
  [`descriptive()`](https://pvverse.github.io/DiAna/reference/descriptive.md)
  computes outcome percentages only among reports that record an
  outcome.
- **Duplicates are flagged, not removed.** To exclude probable
  duplicates, restrict the analysis, for example
  `restriction = Demo[RB_duplicates == FALSE]$primaryid` in
  [`disproportionality_analysis()`](https://pvverse.github.io/DiAna/reference/disproportionality_analysis.md).
- **Premarketing and literature reports are kept.** Exclude them with
  the `premarketing` and `literature` flags if your study requires it.
- **Not every drug name is translated.** Untranslated names have “drug
  translation not found” as `substance`, and still count in the total
  number of reports. This label and “unspecified” are not drugs: leave
  them out when you count or list substances. To see the names behind
  the label, use `get_drugnames("drug translation not found")`. Check
  how your drug of interest is reported with
  [`get_drugnames()`](https://pvverse.github.io/DiAna/reference/get_drugnames.md),
  and correct the translation locally with
  [`Fix_DiAna_dictionary_locally()`](https://pvverse.github.io/DiAna/reference/Fix_DiAna_dictionary_locally.md)
  if needed.
- **Dates before 2013 are less reliable.** Until 2012, incomplete dates
  were completed automatically when stored, which affects time trends
  and time to onset. Null or negative times to onset are set to missing
  when the event occurred before 2013; later ones are kept, and you may
  want a sensitivity analysis excluding drugs with a null or negative
  time to onset.
- **Each quarter is a new release.** Analyses are reproducible only on
  the same quarter: record it (`FAERS_version`) and report it with
  [`FAERS_quarter_specifics()`](https://pvverse.github.io/DiAna/reference/FAERS_quarter_specifics.md).

## MedDRA

The events and indications are coded with MedDRA Preferred Terms, but
the MedDRA hierarchy (HLT, HLGT, SOC) cannot be distributed with DiAna:
it requires a subscription, free for academics, from
[MedDRA](https://www.meddra.org/). To analyze at levels above the PT:

1.  Download the English MedDRA release and unzip it with the password
    from the MedDRA self-service application.

2.  Build `meddra.csv` with the script used for the DiAna cleaning. From
    your DiAna project, run the following, with the path of the
    `MedAscii` folder of your release:

    ``` r

    script <- file.path(tempdir(), "meddra_from_msso.R")
    download.file("https://raw.githubusercontent.com/PVverse/DiAna/main/data-raw/cleaning/MedDRA_setup/meddra_from_msso.R", script)
    system2(
      file.path(R.home("bin"), "Rscript"),
      shQuote(c(script, "path/to/MedAscii", "external_sources/meddra.csv"))
    )
    ```

3.  Load it with
    [`import_MedDRA()`](https://pvverse.github.io/DiAna/reference/import_MedDRA.md).
    MedDRA is licensed: do not share this file.

``` r

MedDRA <- import_MedDRA()
disproportionality_analysis(
  drug_selected = "paracetamol",
  reac_selected = "hepatobiliary disorders",
  meddra_level = "soc"
)
```

A PT can belong to several SOCs, one of which is its primary SOC. By
default,
[`import_MedDRA()`](https://pvverse.github.io/DiAna/reference/import_MedDRA.md)
keeps only the primary one, so that each event counts once. To find
every PT related to a SOC, including those for which it is secondary,
use all of them:

``` r

all_paths <- new.env()
import_MedDRA(primary = FALSE, env = all_paths)
pregnancy_pts <- unique(all_paths$MedDRA[soc == "pregnancy, puerperium and perinatal conditions"]$pt)
```

Here it is loaded in a separate environment, so that it does not replace
the `MedDRA` used by the analyses. If you already have a
`meddra_primary.csv` made for an earlier version of DiAna,
[`import_MedDRA()`](https://pvverse.github.io/DiAna/reference/import_MedDRA.md)
still reads it.
