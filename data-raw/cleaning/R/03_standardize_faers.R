# ------------------------------------------------------------------------------
# Script: 03_standardize_faers.R
# Purpose:
#   Standardize quarter-level staged FAERS parquet files and write quarter-level
#   cleaned parquet files.
#
# Inputs:
#   - data_stage/<TABLE>/<TABLE>_<YYQ#>.parquet
#   - external/MedDRA/meddra.csv
#   - external/manual_fix/pt_fixed.csv
#   - external/DiAna_dictionary/drugnames_standardized.csv
#   - external/manual_fix/countries.csv
#   - external/manual_fix/route_st.csv
#   - external/manual_fix/dose_form_st.csv
#   - external/manual_fix/dose_freq_st.csv
#   - external/manual_fix/route_form_st.csv
#   - external/dictionary_versions.csv
#
# Outputs:
#   - data_clean/<TABLE>/<TABLE>_<YYQ#>.parquet
#   - data_clean/reports/*.csv
#   - data_clean/faers_standardize_manifest.csv
#   - data_clean/dictionary_versions_used.csv
#   - data_clean/status/<TABLE>_<YYQ#>.rds   (what each quarter was made from)
#
# Notes:
#   - Quarters already standardized are skipped when nothing they depend on has
#     changed (staged data, dictionaries, cleaning functions). Adding a quarter
#     still redoes all of DEMO and THER, because the latest quarter sets the
#     latest acceptable date.
#   - Standardization happens quarter-by-quarter for memory stability.
#   - DRUG stage is read once per quarter and split into cleaned DRUG/DRUG_INFO.
#   - This script does not perform final exclusions, deduplication, or release
#     packaging yet.
# ------------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(data.table)
  library(arrow)
  library(lubridate)
})
options(timeout = 1200)

# ------------------------------- configuration ------------------------------- #

# Run from the root of the DiAna package. Settings are in config.yaml, paths in
# R/helpers/config.R.
source(file.path("data-raw", "cleaning", "R", "helpers", "config.R"))
source(file.path(HELPERS_DIR, "utils.R"))
source(file.path(HELPERS_DIR, "03_standardize_faers_helpers.R"))

MANIFEST_CSV <- STANDARDIZE_MANIFEST_CSV
UNRESOLVED_SUMMARY_CSV <- file.path(REPORT_ROOT, "unresolved_summary.csv")

# If TRUE, stop the script at the end when unresolved items remain.
fail_on_unresolved <- FALSE

# ------------------------------- main ---------------------------------------- #

dir_create_safe(CLEAN_ROOT)
dir_create_safe(REPORT_ROOT)

stage_index <- list_quarter_files(STAGE_ROOT)

max_faers_date <- infer_global_max_date(stage_index)
max_exp_date   <- 20500101L

# Record versions and checksums of every dictionary this run uses.
dict_record <- record_dictionary_versions(c(
  MEDDRA_CSV, PT_FIX_PATH, DIANA_PATH, COUNTRIES_PATH,
  ROUTE_ST_PATH, DOSE_FORM_ST_PATH, DOSE_FREQ_ST_PATH, ROUTE_FORM_PATH
))

pt_obj <- build_pt_dictionary(MEDDRA_CSV, PT_FIX_PATH)
pt_dict <- pt_obj$dict

drug_dict      <- build_drug_dictionary(DIANA_PATH)
country_map    <- load_country_map(COUNTRIES_PATH)
route_map      <- load_simple_map(ROUTE_ST_PATH, "route", "route_st")
dose_form_map  <- load_simple_map(DOSE_FORM_ST_PATH, "dose_form", "dose_form_st")
dose_freq_map  <- load_simple_map(DOSE_FREQ_ST_PATH, "dose_freq", "dose_freq_st")
route_form_map <- load_route_form_map(ROUTE_FORM_PATH)

# ------------------------------- standardize --------------------------------- #

# For each table: how to standardize one quarter, and the dictionaries and
# settings that the result depends on. Everything a function uses besides the
# staged data must be listed in depends_on, or a change to it goes unnoticed.
reports <- list()

reports$DEMO <- standardize_table(
  "DEMO",
  function(dt, qtr) {
    res <- standardize_demo(dt, country_map, max_faers_date, qtr)
    list(tables = list(DEMO = res$data), reports = list(country = res$country_unresolved))
  },
  depends_on = list(country_map, max_faers_date)
)

reports$REAC <- standardize_table(
  "REAC",
  function(dt, qtr) {
    res <- standardize_reac(dt, pt_dict, qtr)
    list(tables = list(REAC = res$data), reports = list(pt = res$pt_unresolved))
  },
  depends_on = list(pt_dict)
)

reports$INDI <- standardize_table(
  "INDI",
  function(dt, qtr) {
    res <- standardize_indi(dt, pt_dict, qtr)
    list(tables = list(INDI = res$data), reports = list(pt = res$pt_unresolved))
  },
  depends_on = list(pt_dict)
)

reports$OUTC <- standardize_table(
  "OUTC", function(dt, qtr) list(tables = list(OUTC = standardize_outc(dt)))
)

reports$RPSR <- standardize_table(
  "RPSR", function(dt, qtr) list(tables = list(RPSR = standardize_rpsr(dt)))
)

reports$DELETED <- standardize_table(
  "DELETED", function(dt, qtr) list(tables = list(DELETED = standardize_deleted(dt)))
)

reports$DRUG <- standardize_table(
  "DRUG",
  function(dt, qtr) {
    res <- standardize_drug_and_info(
      dt = dt,
      drug_dict = drug_dict,
      route_map = route_map,
      dose_form_map = dose_form_map,
      dose_freq_map = dose_freq_map,
      route_form_map = route_form_map,
      max_exp_date = max_exp_date,
      qtr_id = qtr
    )
    list(
      tables = list(DRUG = res$drug, DRUG_INFO = res$drug_info),
      reports = list(drug = res$drug_unresolved, drug_counts = res$drugname_counts,
                     route = res$route_unresolved, dose_form = res$dose_form_unresolved,
                     dose_freq = res$dose_freq_unresolved)
    )
  },
  # Names without a substance do not change the result: 03b adds the new ones of
  # every quarter, which must not redo all the others
  depends_on = list(drug_dict[!is.na(substance)], route_map, dose_form_map, dose_freq_map,
                    route_form_map, max_exp_date),
  outputs = c("DRUG", "DRUG_INFO")
)

# THER also uses event_dt of the cleaned DEMO
reports$THER <- standardize_table(
  "THER",
  function(dt, qtr) {
    demo_dt <- as.data.table(read_parquet(clean_file("DEMO", qtr)))
    list(tables = list(THER = standardize_ther(dt, demo_dt, max_faers_date)))
  },
  depends_on = list(max_faers_date),
  other_input = function(qtr) clean_file("DEMO", qtr)
)

# Reports of one kind, over all tables and quarters
collect_reports <- function(kind) {
  safe_rbind_reports(lapply(unlist(unname(reports), recursive = FALSE), `[[`, kind))
}
reports_pt        <- collect_reports("pt")
reports_drug      <- collect_reports("drug")
reports_route     <- collect_reports("route")
reports_dose_form <- collect_reports("dose_form")
reports_dose_freq <- collect_reports("dose_freq")
reports_country   <- collect_reports("country")
drug_counts       <- collect_reports("drug_counts")
rm(reports)
invisible(gc())

# ------------------------------- reports ------------------------------------- #

write_report(reports_pt,         file.path(REPORT_ROOT, "pt_unresolved.csv"))
write_report(reports_drug,       file.path(REPORT_ROOT, "drug_unresolved.csv"))
write_report(reports_route,      file.path(REPORT_ROOT, "route_unresolved.csv"))
write_report(reports_dose_form,  file.path(REPORT_ROOT, "dose_form_unresolved.csv"))
write_report(reports_dose_freq,  file.path(REPORT_ROOT, "dose_freq_unresolved.csv"))
write_report(reports_country,    file.path(REPORT_ROOT, "country_unresolved.csv"))

# Cumulative versions (all quarters pooled).
write_report(cumulate_report(reports_pt),        file.path(REPORT_ROOT, "pt_unresolved_cumulative.csv"))
write_report(cumulate_report(reports_drug),      file.path(REPORT_ROOT, "drug_unresolved_cumulative.csv"))
write_report(cumulate_report(reports_route),     file.path(REPORT_ROOT, "route_unresolved_cumulative.csv"))
write_report(cumulate_report(reports_dose_form), file.path(REPORT_ROOT, "dose_form_unresolved_cumulative.csv"))
write_report(cumulate_report(reports_dose_freq), file.path(REPORT_ROOT, "dose_freq_unresolved_cumulative.csv"))
write_report(cumulate_report(reports_country),   file.path(REPORT_ROOT, "country_unresolved_cumulative.csv"))

# Every drugname with its count over all quarters, for
# 03b_sync_drug_dictionary.R. Written only when every DRUG quarter was
# standardized, so the dictionary's N is never refreshed from a partial run.
drug_quarters   <- get_quarters(stage_index, "DRUG")
drug_counts_qtr <- unique(drug_counts$quarter)
if (length(drug_quarters) > 0L && setequal(drug_counts_qtr, drug_quarters)) {
  write_report(cumulate_report(drug_counts), DRUG_COUNTS_CSV)
} else {
  if (file.exists(DRUG_COUNTS_CSV)) file.remove(DRUG_COUNTS_CSV)
  warning(sprintf(
    "Drugname counts not written: %d of %d DRUG quarters standardized.",
    length(drug_counts_qtr), length(drug_quarters)
  ), call. = FALSE)
}

message("")
message("Done.")
message("Clean root:   ", CLEAN_ROOT)
message("Reports root: ", REPORT_ROOT)
message("Manifest:     ", MANIFEST_CSV)

# ------------------------------- unresolved summary -------------------------- #

unresolved_summary <- rbindlist(list(
  summarize_unresolved_report(reports_pt,        "pt_unresolved",        "raw_term"),
  summarize_unresolved_report(reports_drug,      "drug_unresolved",      "raw_drugname"),
  summarize_unresolved_report(reports_route,     "route_unresolved",     "raw_value"),
  summarize_unresolved_report(reports_dose_form, "dose_form_unresolved", "raw_value"),
  summarize_unresolved_report(reports_dose_freq, "dose_freq_unresolved", "raw_value"),
  summarize_unresolved_report(reports_country,   "country_unresolved",   "raw_value")
), fill = TRUE, use.names = TRUE)

fwrite(unresolved_summary, UNRESOLVED_SUMMARY_CSV)
print_unresolved_summary(unresolved_summary)

total_unresolved_rows <- sum(unresolved_summary$n_rows, na.rm = TRUE)
total_unresolved_count <- sum(unresolved_summary$total_count, na.rm = TRUE)

message("")
message(sprintf("Unresolved summary CSV: %s", UNRESOLVED_SUMMARY_CSV))
message(sprintf("Total unresolved report rows: %d", total_unresolved_rows))
message(sprintf("Total unresolved item count: %d", total_unresolved_count))

if (fail_on_unresolved && total_unresolved_rows > 0L) {
  stop(
    sprintf(
      "Unresolved items remain (%d report rows; %d total counts). Review %s before treating the run as clean.",
      total_unresolved_rows, total_unresolved_count, UNRESOLVED_SUMMARY_CSV
    ),
    call. = FALSE
  )
}

# ------------------------------- error check --------------------------------- #
# Each table-quarter is wrapped in tryCatch so one failure does not stop the
# others, but a failed table-quarter must not pass silently: a missing DRUG
# quarter makes 04 drop every report of that quarter (complete-case filter).

failed <- load_manifest(MANIFEST_CSV, STANDARDIZE_MANIFEST_SPEC)[status == "error"]
if (nrow(failed)) {
  print(failed[, .(output_table, quarter, notes)])
  fail(
    "%d table-quarter(s) failed standardization (see above and %s). Fix them before running 04.",
    nrow(failed), MANIFEST_CSV
  )
}
pass("OK: no table-quarter failed standardization.")
