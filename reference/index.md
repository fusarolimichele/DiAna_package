# Package index

## Setup

Functions to download cleaned FAERS data from the internet and snippet
to automatically structure a script.

- [`setup_DiAna()`](https://pvverse.github.io/DiAna/reference/setup_DiAna.md)
  : Set Up DiAna Environment
- [`snippets_install_github()`](https://pvverse.github.io/DiAna/reference/snippets_install_github.md)
  : Install RStudio Snippets from GitHub Repository

## Datasets

Datasets made available with the DiAna package.

### Sample datasets with documentation

- [`sample_Demo`](https://pvverse.github.io/DiAna/reference/sample_Demo.md)
  : Sample Demographic Data
- [`sample_Demo_Supp`](https://pvverse.github.io/DiAna/reference/sample_Demo_Supp.md)
  : Sample Supplementary Demographic Data
- [`sample_Doses`](https://pvverse.github.io/DiAna/reference/sample_Doses.md)
  : Sample Data on Drug Doses
- [`sample_Drug`](https://pvverse.github.io/DiAna/reference/sample_Drug.md)
  : Sample Data on Drug Administration
- [`sample_Drug_Name`](https://pvverse.github.io/DiAna/reference/sample_Drug_Name.md)
  : Sample Data on Drug Names before standardization
- [`sample_Drug_Supp`](https://pvverse.github.io/DiAna/reference/sample_Drug_Supp.md)
  : Sample Supplementary Drug Information
- [`sample_Indi`](https://pvverse.github.io/DiAna/reference/sample_Indi.md)
  : Sample dataset containing indications for using reported drugs.
- [`sample_Outc`](https://pvverse.github.io/DiAna/reference/sample_Outc.md)
  : Sample Data on Individual Outcomes
- [`sample_Reac`](https://pvverse.github.io/DiAna/reference/sample_Reac.md)
  : Sample dataset containing events (suspected adverse drug reactions)
  and related information.
- [`sample_Ther`](https://pvverse.github.io/DiAna/reference/sample_Ther.md)
  : Sample Data on Therapy Details

### Importing fuctions for the full downloaded FAERS data

- [`import()`](https://pvverse.github.io/DiAna/reference/import.md) :
  import
- [`import_ATC()`](https://pvverse.github.io/DiAna/reference/import_ATC.md)
  : Import ATC classification
- [`import_MedDRA()`](https://pvverse.github.io/DiAna/reference/import_MedDRA.md)
  : Import MedDRA Data
- [`extractSMQ()`](https://pvverse.github.io/DiAna/reference/extractSMQ.md)
  : Extract Standardised MedDRA Queries (SMQs)

### Additional datasets provided for internal use by functions

- [`country_dictionary`](https://pvverse.github.io/DiAna/reference/country_dictionary.md)
  : Country Dictionary Dataset

## Case retrieval

Functions to retrieve cases or specific subpopulations.

### Retrieve cases for manual inspection

- [`retrieve()`](https://pvverse.github.io/DiAna/reference/retrieve.md)
  : Retrieve data for specific primaryids

### Tailor drug definition

- [`get_drugnames()`](https://pvverse.github.io/DiAna/reference/get_drugnames.md)
  : Retrieve Drug Names from FAERS Database
- [`Fix_DiAna_dictionary_locally()`](https://pvverse.github.io/DiAna/reference/Fix_DiAna_dictionary_locally.md)
  : Fix DiAna Dictionary Locally

## Descriptive functions

Functions to perform descriptive analyses.

- [`descriptive()`](https://pvverse.github.io/DiAna/reference/descriptive.md)
  : Generate Descriptive Statistics for a Sample
- [`hierarchical_rates()`](https://pvverse.github.io/DiAna/reference/hierarchical_rates.md)
  : Generate Hierarchy of events or substances
- [`reporting_rates()`](https://pvverse.github.io/DiAna/reference/reporting_rates.md)
  : Reporting rates of events or substances
- [`render_tto()`](https://pvverse.github.io/DiAna/reference/render_tto.md)
  : TTO Render Forest Plot

## Disproportionality functions

Functions to perform disproportionality analyses.

- [`disproportionality_analysis()`](https://pvverse.github.io/DiAna/reference/disproportionality_analysis.md)
  : Perform Disproportionality Analysis
- [`disproportionality_comparison()`](https://pvverse.github.io/DiAna/reference/disproportionality_comparison.md)
  : Disproportionality Analysis for Drug-Event Combinations
- [`disproportionality_trend()`](https://pvverse.github.io/DiAna/reference/disproportionality_trend.md)
  : Disproportionality Time Trend for a Drug-Event Combination
- [`format_input_disproportionality()`](https://pvverse.github.io/DiAna/reference/format_input_disproportionality.md)
  : Format Input for Disproportionality Analysis
- [`tailor_disproportionality_threshold()`](https://pvverse.github.io/DiAna/reference/tailor_disproportionality_threshold.md)
  : Tailor Disproportionality Threshold
- [`plot_disproportionality_trend()`](https://pvverse.github.io/DiAna/reference/plot_disproportionality_trend.md)
  : Plot Disproportionality Trend
- [`render_forest()`](https://pvverse.github.io/DiAna/reference/render_forest.md)
  : Render Forest Plot
- [`render_forest_table()`](https://pvverse.github.io/DiAna/reference/render_forest_table.md)
  : Render a Forest Plot Table from Disproportionality Data

## Drug-drug interaction analysis

Functions to identify potential drug-drug interactions.

- [`omega_analysis()`](https://pvverse.github.io/DiAna/reference/omega_analysis.md)
  : Omega drug-drug interaction analysis on DiAna CDM

## Advanced analyses

Functions to perform advanced analyses, including time to onset analysis
and network analysis.

### Time to onset analyses

- [`time_to_onset_analysis()`](https://pvverse.github.io/DiAna/reference/time_to_onset_analysis.md)
  : Perform time-to-onset analysis for drug-event associations
- [`plot_KS()`](https://pvverse.github.io/DiAna/reference/plot_KS.md) :
  Plot Kolmogorov-Smirnov (KS) plot

### Network Analysis

- [`network_analysis()`](https://pvverse.github.io/DiAna/reference/network_analysis.md)
  : Perform Network Analysis and Visualization

## Deprecated

Functions that still work but will be removed in a future release.
retrieve_pregnancy_pids() is replaced by the PVgravID package.

- [`retrieve_pregnancy_pids()`](https://pvverse.github.io/DiAna/reference/retrieve_pregnancy_pids.md)
  : Retrieve Pregnancy-Related Report Identifiers from FAERS
  (deprecated)
- [`hierarchycal_rates()`](https://pvverse.github.io/DiAna/reference/DiAna-deprecated.md)
  [`new_descriptive()`](https://pvverse.github.io/DiAna/reference/DiAna-deprecated.md)
  : Deprecated functions in DiAna

## DiAna specifics

Functions to retrieve DiAna reference and information about the used
quarter.

- [`DiAna_reference()`](https://pvverse.github.io/DiAna/reference/DiAna_reference.md)
  : Get DiAna reference
- [`FAERS_quarter_specifics()`](https://pvverse.github.io/DiAna/reference/FAERS_quarter_specifics.md)
  : Get specifics of dictionaries used in database version
