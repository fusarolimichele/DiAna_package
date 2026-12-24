# ------------------------------------------------------------------------------
# Script: 07_compare_productions.R
# Purpose:
#   Compare two consecutive productions (e.g. up to 25Q4 and up to 26Q1) before
#   releasing the newer one. Adding a quarter should add its reports, replace
#   some older reports with their new version, and change little else; this
#   script reports whatever does not fit that picture.
#
# Usage:
#   source() it to compare the two latest productions in data_legacy/, or name
#   them: Rscript data-raw/cleaning/R/07_compare_productions.R 25Q4 26Q1
#   Two versions of one quarter can be compared too: add a suffix to the folder
#   of one of them (e.g. 25Q4_old) and name both, the older version first:
#   Rscript data-raw/cleaning/R/07_compare_productions.R 25Q4_old 25Q4
#
# Inputs:
#   - data_legacy/<YYQ#>/<TABLE>.parquet or .rds   (both productions, from 06b)
#   - data_rds/DELETED.parquet or .rds             (optional, from 06)
#
# Outputs (in comparison_productions/<previous>_vs_<current>/):
#   - report.txt                  all checks, readable
#   - checks.csv                  the same, one row per check
#   - quarters.csv                reports per quarter in both productions
#   - tables.csv                  rows and reports per table
#   - value_changes.csv           values whose frequency changed, on the reports
#                                 that are in both productions
#   - missing_values.csv          % missing per column, latest quarter of each
#   - reports_unexplained.csv     examples of reports gone without a known reason
#
# How to read it:
#   PROBLEM  fix before releasing (e.g. a quarter is missing)
#   CHECK    unusual; can be right (e.g. after a dictionary update)
#   OK/INFO  as expected / for information
# ------------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(data.table)
  library(arrow)
})

# Read text columns fully at once: by default arrow converts them again at every
# access, which is very slow on tens of millions of rows.
options(arrow.use_altrep = FALSE)

# ------------------------------- configuration ------------------------------- #

# Run from the root of the DiAna package. Settings are in config.yaml, paths in
# R/helpers/config.R.
source(file.path("data-raw", "cleaning", "R", "helpers", "config.R"))
source(file.path(HELPERS_DIR, "utils.R"))
source(file.path(HELPERS_DIR, "07_compare_productions_helpers.R"))

# When a difference becomes a CHECK (all in %)
max_quarter_loss     <- 10    # reports an older quarter loses to newer versions
max_quarter_gain     <- 0.1   # reports an older quarter gains
max_new_quarter_diff <- 50    # size of a new quarter vs the median of the last 4
max_unexplained      <- 0.1   # reports gone without a known reason
max_value_change     <- 1     # rows whose value changed, on common reports
max_missing_change   <- 10    # change in % missing (points), latest quarters

# Report numbers and free text, not standardized by the pipeline: only their
# completeness is compared, because comparing millions of texts is slow.
free_text_columns <- c("auth_num", "dose_vbm", "lit_ref", "lot_num", "mfr_num")

n_top_values <- 50L           # values listed per column in value_changes.csv

# ------------------------------- main ---------------------------------------- #

# Named on the command line, or else in config.yaml
args <- commandArgs(trailingOnly = TRUE)
if (length(args) == 2L) compare_productions <- args
chosen   <- choose_productions(compare_productions[1], compare_productions[2])
previous <- chosen[1]
current  <- chosen[2]
PREV_DIR <- file.path(LEGACY_ROOT, previous)
CURR_DIR <- file.path(LEGACY_ROOT, current)
OUT_DIR  <- file.path(COMPARE_DIR, sprintf("%s_vs_%s", previous, current))
dir_create_safe(OUT_DIR)

checks <- new_checks()
message(sprintf("Comparing production %s with %s", previous, current))

# 1. Dictionaries: context for the changes found below
compare_dictionaries(PREV_DIR, CURR_DIR)

# 2. Quarters and reports
reports <- load_report_keys(PREV_DIR, CURR_DIR)
for (side in c("prev", "curr")) {
  label  <- if (side == "prev") previous else current
  latest <- max(reports[[side]]$quarter)
  if (latest != production_quarter(label)) {
    fail("The latest quarter in %s is %s: the folder has the wrong name or the wrong files.",
         file.path(LEGACY_ROOT, label), latest)
  }
}
quarters <- compare_quarters(reports$prev, reports$curr, previous, current)
fwrite(quarters, file.path(OUT_DIR, "quarters.csv"))

unexplained <- compare_reports(reports$prev, reports$curr)
fwrite(head(unexplained, 2000L), file.path(OUT_DIR, "reports_unexplained.csv"))

# Every report, and which productions and latest quarters it belongs to
ids <- data.table(primaryid = union(reports$prev$primaryid, reports$curr$primaryid))
ids[, `:=`(
  in_prev     = primaryid %in% reports$prev$primaryid,
  in_curr     = primaryid %in% reports$curr$primaryid,
  prev_latest = primaryid %in% reports$prev[quarter == max(quarter), primaryid],
  curr_latest = primaryid %in% reports$curr[quarter == max(quarter), primaryid]
)]
rm(reports)
invisible(gc())

# 3. Tables, one column at a time
prev_tables <- list_production_tables(PREV_DIR)
curr_tables <- list_production_tables(CURR_DIR)
compare_sets("tables", "tables", prev_tables, curr_tables)

results <- lapply(intersect(prev_tables, curr_tables), compare_table)
fwrite(rbindlist(lapply(results, `[[`, "size")), file.path(OUT_DIR, "tables.csv"))
fwrite(rbindlist(lapply(results, `[[`, "values")), file.path(OUT_DIR, "value_changes.csv"))
fwrite(rbindlist(lapply(results, `[[`, "missing")), file.path(OUT_DIR, "missing_values.csv"))

# ------------------------------- report -------------------------------------- #

write_comparison_report(checks$rows, previous, current, OUT_DIR)
