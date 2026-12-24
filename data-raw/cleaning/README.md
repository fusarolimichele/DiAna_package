# FAERS cleaning pipeline

These scripts turn the raw quarterly FAERS files published by the FDA into the
cleaned data that `setup_DiAna()` downloads. They are kept here so that the
cleaning is transparent and reproducible. **You do not need them to use DiAna**,
and they are not installed with the package.

The cleaned data and the drug dictionaries are published on
[OSF](https://osf.io/zqu89/).

## Set up (once per computer)

1. **Get the code.** Clone the DiAna repository. Every command below is run from a
   terminal, in the root of the package (the folder with `DiAna.Rproj`).

2. **Choose a data folder outside this repository**, with about 50 GB free. (Data
   inside the package would be copied every time the package is built.) Add its
   path to `~/.Renviron` (`usethis::edit_r_environ()` opens it):

   ```
   DIANA_CLEANING_DATA=/path/to/DiAna_data
   ```

3. **Install the packages**, in R:

   ```r
   install.packages(c("data.table", "arrow", "lubridate", "openssl", "purrr",
                      "rvest", "writexl", "xml2", "yaml"))
   ```

4. **Get the drug dictionary.** Download `drugnames_standardized.csv` from the
   *DiAna Dictionary* folder on [OSF](https://osf.io/zqu89/) and save it in
   `external/DiAna_dictionary/` inside the data folder.

5. **Get MedDRA.** It requires a subscription, so it cannot be shared here. Put
   your release (the folder that contains `MedAscii`) in `external/MedDRA/` inside
   the data folder, then run

   ```
   Rscript data-raw/cleaning/MedDRA_setup/meddra_from_msso.R
   ```

   Keep only one release there, or add the path of the `MedAscii` to use at the
   end of the command. If you access MedDRA through OHDSI Athena instead,
   `MedDRA_setup/meddra_from_athena.sql` extracts the same hierarchy; save the
   result as `external/MedDRA/meddra.csv`. This file does not mark the primary
   SOCs, so it works for the cleaning but not for `import_MedDRA()`.

   The same `meddra.csv` serves the DiAna package: copy it to the
   `external_sources/` folder of your DiAna project for `import_MedDRA()`.

The data folder now looks like this. The scripts create everything else:

```
DiAna_data/
└── external/
    ├── DiAna_dictionary/drugnames_standardized.csv
    └── MedDRA/
        ├── MedDRA_29_1_English/MedAscii/...
        └── meddra.csv
```

**To reuse quarters you already have**, also copy these folders, including the
`.csv` files in them:

- `data_raw/`: `01` does not download them again. The extracted files in
  `faers_ascii/` are enough; the zips in `faers_zip/` are optional.
- `data_stage/`: `02` does not read them again. Without `data_raw/`, start with
  `--from 03`.

## Run

1. **Review the settings** in `config.yaml`; each one is explained there. By
   default, the run includes every quarter the FDA has published. To stop earlier,
   set for example `last_quarter: 25Q4`.

2. **Check what would run:**

   ```
   Rscript data-raw/cleaning/orchestrator.R --plan
   ```

3. **Run it.** The first time takes hours, so plug the computer in:

   ```
   Rscript data-raw/cleaning/orchestrator.R
   ```

4. **Look at the results**, in the data folder: the final tables are in
   `data_legacy/<latest quarter>/`, the terms that could not be standardized in
   `data_clean/reports/`, and the comparison with the previous production in
   `comparison_productions/`.

If a step fails, the error is shown with the option to resume from there. Options:

```
--from 04       start from this step
--to 03b        stop after this step
--meddra        first rebuild the MedDRA table, for a new version
--plan          only show what would run
```

To change settings without editing the file in git, copy `config.yaml` elsewhere
and give its path:

```
CONFIG_PATH=/path/to/my_config.yaml Rscript data-raw/cleaning/orchestrator.R
```

`orchestrator.R` runs the scripts below in order, each in its own R session.
The terminal shows one line per step; the messages of each script are in
`logs/<date>/`, in the data folder, with the settings used.

Each script also runs on its own, e.g.
`Rscript data-raw/cleaning/R/01_download_faers.R`.

| Script | What it does | Writes to |
|---|---|---|
| `MedDRA_setup/meddra_from_msso.R` | Builds the MedDRA table. Only for a new MedDRA version | `external/MedDRA/` |
| `R/01_download_faers.R` | Downloads and extracts the FDA files, and fixes known broken lines | `data_raw/` |
| `R/02_ingest_faers.R` | Reads the text files, harmonizes the columns, and checks the result | `data_stage/` |
| `R/03_standardize_faers.R` | Standardizes drugs, reactions, countries, routes, doses, dates and ages | `data_clean/` |
| `R/03b_sync_drug_dictionary.R` | Updates the drug dictionary (see below) | `external/DiAna_dictionary/` |
| `R/04_finalize_faers.R` | Keeps the latest version of each report and removes deleted cases | `data_master/` |
| `R/05_deduplication.R` | Flags probable duplicates (rule-based) | `data_master/` |
| `R/06_merge_quarters.R` | Merges the quarters into one file per table | `data_rds/` |
| `R/06b_legacy_tables.R` | Reshapes them into the tables DiAna reads | `data_legacy/<quarter>/` |
| `R/07_compare_productions.R` | Compares the new production with the previous one | `comparison_productions/` |

## Add a new quarter

1. If the MedDRA version changed, replace the release in `external/MedDRA/` with the
   new one.
2. Update `last_quarter` in `config.yaml`, if you set it.
3. Run `orchestrator.R`, with `--meddra` if the MedDRA version changed.
4. Look at `data_clean/reports/` for terms that could not be standardized, and
   at the comparison with the previous production.

Only what is needed is processed again:

- `01` and `02` keep the quarters they already have, because the FDA does not
  change them. To redo one, e.g. after a damaged download, list it in
  `redo_quarters`.
- `03` skips quarters whose data, dictionaries and cleaning functions have not
  changed. A new quarter still redoes all of DEMO and THER, because it moves the
  latest acceptable date.
- `04` to `06b` always run on everything: a new quarter can replace or delete
  reports of older ones.

Each production is kept in its own folder, named after its latest quarter (e.g.
`data_legacy/26Q1/`). Building a new one does not touch the earlier ones; running
`06b` again for the same quarter replaces it.

## Check a production before releasing it

`07_compare_productions.R` compares the two latest productions, or the two you
name:

```
Rscript data-raw/cleaning/R/07_compare_productions.R 25Q4 26Q1
```

To compare two versions of the same quarter, rename the folder of the older one
before building the new one (e.g. `data_legacy/25Q4_old/`), and name both, the
older version first:

```
Rscript data-raw/cleaning/R/07_compare_productions.R 25Q4_old 25Q4
```

Start from `report.txt` in `comparison_productions/25Q4_vs_26Q1/`:

- **PROBLEM:** fix it before releasing. Examples: a missing quarter, table or
  column.
- **CHECK:** unusual, but it can be right. Examples: an older quarter gained
  reports, reports disappeared without a known reason, or many values changed on
  reports that are in both productions. A dictionary update explains the last one:
  the report lists which dictionaries changed, and `value_changes.csv` shows which
  values did.

The limits that turn a difference into a CHECK are at the top of the script. With
only one production, this step is skipped.

After changing the ingestion code, also set `check_scope: all` in `config.yaml`:
by default, `02` compares only newly ingested quarters with the FDA files.

## Correct the dictionaries

**Reactions, countries, routes and doses:** edit the tables in
`data-raw/cleaning/external/manual_fix/`, commit the change, and run the
orchestrator with `--from 03`.

**Drug names:** `drugnames_standardized.csv` is the source; the other dictionary
files are exported from it by `03b`. To correct it, create
`external/manual_fix/drug_fixed.csv` in the data folder, separated by semicolons:

```
drugname;substance;override;checked
examplebrand;examplesubstance;;TRUE
```

`03b` applies the rows with `checked` set to `TRUE` and removes them from the
list. If the dictionary already has a different substance, the row is reported
as a conflict and kept, unless `override` is `TRUE`.

The orchestrator runs `03b` twice: before `03`, to apply your corrections, and
after it, to update the counts and add new names. After adding corrections, run
it with `--from 03`.

Without a `drug_fixed.csv`, `03b` skips this step. It still refreshes the counts,
adds the drug names that are new in FAERS, and exports the dictionary.

## Dictionary versions

`data-raw/cleaning/external/dictionary_versions.csv` lists the version of each dictionary. Update
it when one changes, and commit it; `meddra_from_msso.R` fills in the MedDRA
version, and `git` means that the commit identifies the version. `03` records the versions and checksums it
actually used, and `06` and `06b` copy that record next to the final data.

## What is not in this folder

The data, MedDRA, the drug dictionaries and `drug_fixed.csv` stay in the data
folder. MedDRA is licensed: never add it to the repository.
