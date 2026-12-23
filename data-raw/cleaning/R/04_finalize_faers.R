# ------------------------------------------------------------------------------
# Script: 04_finalize_faers.R
# Purpose:
#   Build a canonical cross-quarter FAERS master layer from cleaned quarter-level
#   parquet files.
#
# Inputs:
#   - data_clean/<TABLE>/<TABLE>_<YYQ#>.parquet
#
# Outputs:
#   - data_master/<TABLE>/<TABLE>_<YYQ#>.parquet
#   - data_master/finalize_manifest.csv
#   - data_master/finalize_counts.csv
#
# What this script does:
#   1. Loads all cleaned DEMO rows across quarters
#   2. Removes nullified cases using cleaned DELETED
#   3. Resolves repeated reports across quarters:
#        - latest row per primaryid
#        - latest caseversion per caseid
#        - latest row per (mfr_num, mfr_sndr) when both are present
#   4. Identifies canonical surviving report keys: (primaryid, quarter)
#   5. Filters out reports with no valid drug or no valid reaction, i.e. nothing
#      other than "no medication" or "no adverse event". Untranslated and
#      "unspecified" drugs are valid; a missing substance is replaced by
#      "drug translation not found" (or "unspecified" if there is no name)
#   6. Adds report-level flags:
#        - premarketing
#        - literature
#   7. Streams all other cleaned tables and writes master parquet outputs
#
# Notes:
#   - This is the canonical structural finalize layer, not the rule-based
#     duplicate flagging stage (RB_duplicates / RB_duplicates_only_susp).
#   - Non-DEMO tables are filtered by canonical (primaryid, quarter), not
#     by primaryid alone, to avoid reintroducing cross-quarter rows.
#   - The script is restart-friendly:
#       * manifest rows are upserted by (table, quarter)
#       * key assertions fail fast on schema problems
# ------------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(data.table)
  library(arrow)
})

options(timeout = 1200)

# ------------------------------- configuration ------------------------------- #

# Run from the root of the DiAna package. Settings are in config.yaml, paths in
# R/helpers/config.R.
source(file.path("data-raw", "cleaning", "R", "helpers", "config.R"))
source(file.path(HELPERS_DIR, "utils.R"))
source(file.path(HELPERS_DIR, "04_finalize_faers_helpers.R"))

MANIFEST_CSV <- file.path(MASTER_ROOT, "finalize_manifest.csv")
COUNTS_CSV   <- file.path(MASTER_ROOT, "finalize_counts.csv")

apply_mfr_dedup <- TRUE

# canonical filters carried over from earlier logic
INVALID_DRUGS     <- c("no medication")
INVALID_REACTIONS <- c("no adverse event")

PRIMARYID_TABLES <- c("DRUG", "DRUG_INFO", "REAC", "INDI", "OUTC", "THER", "RPSR")

# ------------------------------- main ---------------------------------------- #

dir_create_safe(MASTER_ROOT)
manifest <- load_manifest(MANIFEST_CSV, MASTER_MANIFEST_SPEC)
counts_list <- list()

clean_index <- list_quarter_files(CLEAN_ROOT)

demo_qtrs <- clean_index[table_name == "DEMO", unique(quarter)]
for (req_tbl in c("DRUG", "REAC")) {
  missing_qtrs <- setdiff(demo_qtrs, clean_index[table_name == req_tbl, quarter])
  if (length(missing_qtrs)) {
    fail(
      "Clean %s is missing for quarter(s) present in DEMO: %s. Check %s and rerun 03.",
      req_tbl, paste(missing_qtrs, collapse = ", "),
      STANDARDIZE_MANIFEST_CSV
    )
  }
}

if (overwrite_results) {
  for (tbl in c("DEMO", "DELETED", PRIMARYID_TABLES)) {
    out_dir <- file.path(MASTER_ROOT, tbl)
    if (dir.exists(out_dir)) unlink(out_dir, recursive = TRUE, force = TRUE)
  }
}

# 1) Load and finalize DEMO globally
message("Loading cleaned DEMO across quarters...")
demo_all <- load_all_demo(clean_index)

message("Loading cleaned DELETED caseids...")
deleted_caseids <- load_all_deleted_caseids(clean_index)

message("Finalizing DEMO globally...")
demo_final_obj <- finalize_demo_global(
  demo_dt = demo_all,
  deleted_caseids = deleted_caseids,
  apply_mfr_dedup = apply_mfr_dedup
)

demo_final <- demo_final_obj$demo
counts_list[[length(counts_list) + 1L]] <- copy(demo_final_obj$counts)

rm(demo_all, demo_final_obj)
gc()

# 2) Determine valid report membership from DRUG and REAC using canonical keys
demo_keys <- key_unique(demo_final[, .(primaryid, quarter)])  # unique (primaryid, quarter) report keys

message("Collecting valid DRUG membership...")
drug_membership <- collect_valid_drug_membership(clean_index, keep_keys = demo_keys)

message("Collecting valid REAC membership...")
reac_valid_keys <- collect_valid_reac_membership(clean_index, keep_keys = demo_keys)

# keys present in DEMO and with a valid drug and a valid reaction
valid_complete_keys <- key_intersect(
  demo_keys,
  drug_membership$valid,
  reac_valid_keys
)

counts_list[[length(counts_list) + 1L]] <- data.table(
  step = c(
    "demo_before_complete_case_filter",
    "valid_drug_report_keys",
    "valid_reac_report_keys",
    "final_complete_report_keys"
  ),
  n_rows = c(
    nrow(demo_keys),
    nrow(unique(drug_membership$valid)),
    nrow(unique(reac_valid_keys)),
    nrow(unique(valid_complete_keys))
  )
)

# 3) Apply complete-case filter and final DEMO flags
message("Applying complete-case filter and final DEMO flags...")

setkey(valid_complete_keys, primaryid, quarter)
setkey(demo_final, primaryid, quarter)
demo_quarters_before <- unique(demo_final$quarter)
demo_final <- demo_final[valid_complete_keys, nomatch = 0L]

emptied_qtrs <- setdiff(demo_quarters_before, unique(demo_final$quarter))
if (length(emptied_qtrs)) {
  fail(
    "Complete-case filter removed every report of quarter(s): %s. Check DRUG/REAC for these quarters.",
    paste(emptied_qtrs, collapse = ", ")
  )
}

trial_keys <- unique(copy(drug_membership$trial))
if (nrow(trial_keys)) {
  trial_keys[, premarketing := TRUE]
  setkey(trial_keys, primaryid, quarter)
  demo_final <- trial_keys[demo_final]
  demo_final[is.na(premarketing), premarketing := FALSE]
} else {
  demo_final[, premarketing := FALSE]
}

if ("lit_ref" %in% names(demo_final)) {
  demo_final[, literature := !is.na(lit_ref)]
} else {
  demo_final[, literature := FALSE]
}

demo_final <- unique(demo_final)

validate_demo_final(demo_final, deleted_caseids = deleted_caseids)

counts_list[[length(counts_list) + 1L]] <- data.table(
  step = c("final_demo_rows", "final_demo_primaryids", "final_demo_caseids"),
  n_rows = c(nrow(demo_final), uniqueN(demo_final$primaryid), uniqueN(demo_final$caseid))
)

# 4) Write canonical DEMO
message("Writing master DEMO...")
demo_manifest <- write_quarter_partitions(
  demo_final, file.path(MASTER_ROOT, "DEMO"), "DEMO",
  overwrite = overwrite_results, compression = parquet_compression
)

manifest <- upsert_manifest(manifest, demo_manifest, MASTER_MANIFEST_SPEC)
save_manifest(manifest, MANIFEST_CSV)

surviving_keys <- unique(demo_final[, .(primaryid, quarter)])

# 5) Write canonical DELETED for auditability
message("Writing master DELETED...")
deleted_manifest <- stream_filter_write_deleted(clean_index)
if (nrow(deleted_manifest)) {
  manifest <- upsert_manifest(manifest, deleted_manifest, MASTER_MANIFEST_SPEC)
  save_manifest(manifest, MANIFEST_CSV)
}

# 6) Stream all primaryid-based tables using canonical (primaryid, quarter) membership
for (tbl_name in PRIMARYID_TABLES) {
  message("Writing master ", tbl_name, "...")
  tbl_manifest <- stream_filter_write_primaryid_table(clean_index, tbl_name, surviving_keys)

  if (nrow(tbl_manifest)) {
    manifest <- upsert_manifest(manifest, tbl_manifest, MASTER_MANIFEST_SPEC)
    save_manifest(manifest, MANIFEST_CSV)

    counts_list[[length(counts_list) + 1L]] <- tbl_manifest[, .(
      step = paste0("master_", tbl_name, "_written"),
      n_rows = sum(fifelse(is.na(written_rows), 0L, written_rows))
    )]
  }
}

# 7) Write finalize counts
counts_dt <- rbindlist(counts_list, fill = TRUE, use.names = TRUE)
write_counts(counts_dt, COUNTS_CSV)

message("")
message("Done.")
message("Master root: ", MASTER_ROOT)
message("Manifest:    ", MANIFEST_CSV)
message("Counts:      ", COUNTS_CSV)
