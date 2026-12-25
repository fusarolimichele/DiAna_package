# DiAna 2.2.0

First release on CRAN.

## Deprecated
* `retrieve_pregnancy_pids()` is deprecated and will be removed in the next release: use the PVgravID package (`remotes::install_github("Uppsala-Monitoring-Centre/PVgravID")`), as shown in the article "Pregnancy analyses with PVgravID".
* `hierarchycal_rates()` is renamed `hierarchical_rates()`; the old name still works, with a warning.
* `new_descriptive()` is merged into `descriptive()`; the old name still works, with a warning. Pass the tables with the `temp_*` arguments instead of `database`.

## Changes that may affect your scripts
* `descriptive()` describes seriousness outcomes differently. A report without any recorded outcome is not known to be non-serious, so it is no longer counted as "Non Serious". A new row, "Seriousness recorded", gives the reports that record at least one outcome, and the outcome percentages use only those reports as denominator. By default (`outcome = "each"`) there is one row per outcome type, and a report with several outcomes counts in each; `outcome = "most_severe"` gives one row per report with its most severe outcome. Reporter codes outside the standard list now appear as their own category instead of Unknown, and `num_Substances` (1, 2, 3-5, >5 substances) is included by default.
* Functions no longer write files unless asked: `descriptive()`, `new_descriptive()`, `retrieve()`, `hierarchycal_rates()` (`save_in_excel`) and `network_analysis()` (`save_plot`) save only when you pass a `file_name` or set the argument to `TRUE`. Calls that relied on the default file name now only return the results. `hierarchycal_rates()` now also returns the hierarchy as a data.table.
* `import()`, `import_MedDRA()` and `import_ATC()` assign the table in the environment they are called from (`env = parent.frame()`), instead of always in the global environment. From the console or a script nothing changes. Inside your own functions, the table is now created in the function: pass it on explicitly (e.g. `temp_drug = Drug`).
* `import_MedDRA()` now reads `external_sources/meddra.csv`, which has every SOC of each PT and marks the primary one. By default it keeps only the primary SOCs, as before; the new `primary = FALSE` returns all of them. The column `def` (short SOC name) is no longer returned from this file. An existing `meddra_primary.csv` still works.
* ggplot2 is no longer attached by `library(DiAna)`. Call `library(ggplot2)` to customize plots, e.g. `render_forest(...) + theme(...)`. data.table is still attached.
* DiAna now requires R 4.1.0 or later (it already used the `\(x)` syntax).

## Bug fixes
* `disproportionality_trend()` works with the other MedDRA levels (e.g. `meddra_level = "soc"`), using the `MedDRA` in your workspace. Previously it failed with "column not found".
* `disproportionality_analysis()` with `save_in_excel = TRUE` adds the extension `.xlsx` to the file name, and no longer fails with `store_pids = TRUE`: the lists of primaryids are left out of the file.
* `time_to_onset_analysis()` with `test = "AD"` gives `NA`, instead of a p-value of 1, when there are no other reports of the event or of the drug to compare the cases with.
* The ROR and IC are no longer rounded down to two decimals before looking for signals.
* Groups of drugs or events whose names end in digits are no longer merged: `list("interleukin 6" = "a", "interleukin 2" = "b")` was analyzed as a single group, "interleukin ". This affected `disproportionality_analysis()` and `time_to_onset_analysis()`. Names numbered 1, 2, ... in a row are still put in one group, because this is how R names the terms of `c("TGA" = list("a", "b"))`, but a message now says so. See `?format_input_disproportionality` to keep them separate.
* `time_to_onset_analysis()` with the default Anderson-Darling test (`test = "AD"`) now computes `D_drug` and `p_drug` by comparing the cases with the other reports of the drug. Previously it repeated the comparison with the other reports of the event, already given by `D_event` and `p_event`: **earlier results for `D_drug` and `p_drug`, and the colors of `render_tto()`, may differ**. `test = "KS"` was not affected.
* `disproportionality_analysis()`, `disproportionality_trend()` and `time_to_onset_analysis()` no longer ignore a `restriction` with a single report, or an empty one. Both silently ran on the entire database. A single report is now analyzed as requested, and an empty restriction (e.g. from a filter that matched no reports) gives an error. The default, `restriction = "none"`, still analyzes the entire database.
* `disproportionality_trend()` with `time_granularity = "quarter"` now applies `restriction` to the total number of reports, and counts each report once even when `Demo_supp` has several rows for it. Previously the totals were too high: **earlier quarterly trends may differ, mostly those with a `restriction`**. It also no longer adds a `period` column to the table passed as `temp_demo_supp`. Yearly and monthly trends were not affected.
* `descriptive()` now always shows the number of reports in the row "N". It was missing (`NA`) with 1,000 or more cases and no reference group, and with a reference group round numbers were in scientific notation (e.g. `1e+05` instead of 100000).
* The ROR and its 95% confidence interval are now computed precisely, so they are the same in every R version. They came from `stats::fisher.test()`, whose limits can be off by about 0.1% and differ between R versions, so after rounding a limit could change in the second decimal (e.g. 41.71 instead of 41.68). Large upper limits change most.
* `render_forest()` with `point_size` or `xcoord_lims` failed with "could not find function" since ggplot2 is no longer attached by `library(DiAna)`; it now calls these ggplot2 functions explicitly.
* `render_tto()` with `nested` drew every group in the same gray and failed when `nested_colors` was given; groups now get their colors and a legend.
* `DiAna_reference()` and `FAERS_quarter_specifics()` now honor `print`: by default they print the text and return it invisibly; `print = FALSE` only returns it.
* `extractSMQ()` no longer returns an empty element named `NA` for the unused levels of the SMQ hierarchy. When the dictionary is missing it says which file and columns it expects, instead of pointing to instructions that did not exist, and it checks the columns of the file.
* `hierarchical_rates()` (formerly `hierarchycal_rates()`) works again without first running `import_MedDRA()` or `import_ATC()`, and reads each dictionary at most once. It also accepts `temp_meddra`, `temp_atc`, and the case tables `temp_reac`, `temp_indi` and `temp_drug`.
* `reporting_rates()` reuses the MedDRA and ATC already loaded in your workspace instead of reading the files on every call, and gains `temp_meddra` and `temp_atc` arguments.
* `disproportionality_analysis()` accepts factors as `drug_selected` and `reac_selected` (e.g. a column of `Drug`), instead of failing with a join error.
* `snippets_install_github()` reports the reason when a download fails (e.g. "HTTP status was '404 Not Found'").
* `new_descriptive(database = <quarter>)` no longer replaces `Demo`, `Drug`, `Reac`, `Indi`, `Outc` and `Ther` in your workspace with the subset of analyzed cases.
* `retrieve_pregnancy_pids()` now uses its `quarter` argument (it always imported the quarter in `FAERS_version`), and no longer overwrites seven tables in your workspace.
* `disproportionality_trend()` no longer adds a `period` column to your `Demo` table.
* `Fix_DiAna_dictionary_locally()` now works: it no longer needs an undocumented `path` variable, and it replaces the records of the corrected drugs instead of adding the corrected records next to the old ones. It gains `temp_drug` and `temp_drug_name` arguments.
* When an argument defaults to a table that is not in your workspace (e.g. `temp_drug = Drug` without `Drug`), the error now says which table is missing and how to import it, instead of "object 'Drug' not found".
* `network_analysis()` now applies `min_frequency_term` for `entity = "reaction"` and `entity = "indication"`. Previously the filter was silently skipped, so every term entered the network: **results of earlier reaction and indication networks may differ**. Analyses are also much faster (the example went from about 140 s to 2 s).
* `network_analysis()` no longer draws an extra IsingFit plot or prints a progress bar.
* `retrieve()` no longer fails when a MedDRA table is passed as `temp_meddra`, and uses only the primary ATC code when `temp_atc` is given.
* `disproportionality_analysis()` and `time_to_onset_analysis()`: the check for misspelled drugs and events no longer crashes on Windows. In non-interactive sessions (scripts, R Markdown, batch jobs) it now gives a warning instead of a prompt; previously `time_to_onset_analysis()` stopped in that case.
* `snippets_install_github()` now keeps the user's existing RStudio snippets, replacing only those with the same name, and finds the snippets folder on Windows.
* `setup_DiAna()` checks the quarter before creating any folder, restores the `timeout` option when it ends, and handles a canceled dialog.

## Documentation
* The help pages of `disproportionality_analysis()`, `disproportionality_trend()` and `disproportionality_comparison()` explain that DiAna's ROR is Fisher's conditional maximum-likelihood odds ratio with an exact confidence interval, and how it differs from the classic ROR with Woolf's interval when there are few cases.

## Dependencies
* DiAna no longer depends on questionr, lubridate, httr and stringr, which reduces the packages installed with it from 158 to 130 (questionr alone brought in 22, including shiny). Results are unchanged: the reporting odds ratio is computed with `stats::fisher.test()`, which questionr was calling.
* `disproportionality_analysis()` and `disproportionality_trend()` compute the IC for all combinations at once, and are about a third faster on many combinations.
* 'PVomega' (formerly 'pvOmega', renamed upstream) moved from Imports to Suggests: it is needed only by `omega_analysis()`, which explains how to install it from CRAN when it is missing.

# DiAna 2.1.1
* Now interoperable with the pvOmega package for identifying potential drug-drug interactions (including a function applying it to the DiAna data model)
* Now interoperable with the PVgravID package for identifying pregnancy reports

# DiAna 2.1.0

## Breaking changes
* Download now faster because dependencies are reduced
* Included tests (coverage > 80%)
* Names of parameters are standardized across functions
* Requires the databases to be uploaded, to make clear to the user which databases are used in each function.
* Give the user the decision to whether save in excel or just keep results of descriptive and retrieve function in the environment. Necessary for testing.

## New features
* Included documented sample data and country dictionary in the package
* Added website
* Added articles/tutorials for setting up subproject and performing a disproportionality analysis on the website
* Improved documentation
* Included running examples

## Minor improvements and fixes
* `disproportionality_analysis()` and related functions are more robust: as they accept different formatting of drug_selected and event selected; they warn about unexpected drug or event terms in the input. meddra/pt_level == "custom" is deprecated as inferred from input.
* `render_forest()` function is more flexible: as it allows for changing the position of the legend. Fixed a bug in providing the colors to be shown.
*Updating descriptive to comply with the most recent version of gtsummary.
