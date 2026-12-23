# ------------------------------------------------------------------------------
# Script: 05_rule_based_dedup.R
# Purpose:
#   Add rule-based duplicate flags to the canonical FAERS master DEMO layer.
#
# Inputs:
#   - data_master/DEMO/DEMO_<YYQ#>.parquet
#   - data_master/DRUG/DRUG_<YYQ#>.parquet
#   - data_master/REAC/REAC_<YYQ#>.parquet
#   - optionally: external/MedDRA/meddra.csv (MEDDRA_CSV in helpers/config.R)
#
# Outputs:
#   - data_master/DEMO/DEMO_<YYQ#>.parquet   (updated in place with flags)
#   - data_master/rb_dedup_manifest.csv
#   - data_master/rb_dedup_counts.csv
#
# Flags added to DEMO:
#   - RB_duplicates
#   - RB_duplicates_only_susp
#
# Notes:
#   - This is a flagging step, not a filtering step.
#   - The audit asked to preserve the old duplicate-key construction:
#       * paste0(..., collapse = "; ")
#       * order(pt) / order(substance) before collapsing
#       * temp <- temp[order(fda_dt)] before grouping
#       * .GRP grouping semantics, including NA grouping
#   - This stage is global and memory-heavy by design.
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
source(file.path(HELPERS_DIR, "05_deduplication_helpers.R"))

DEMO_DIR <- file.path(MASTER_ROOT, "DEMO")
DRUG_DIR <- file.path(MASTER_ROOT, "DRUG")
REAC_DIR <- file.path(MASTER_ROOT, "REAC")

MANIFEST_CSV <- file.path(MASTER_ROOT, "rb_dedup_manifest.csv")
COUNTS_CSV   <- file.path(MASTER_ROOT, "rb_dedup_counts.csv")

# If REAC$pt is not already an ordered factor from parquet, restore the old
# ordering before `order(pt)` using the MedDRA primary PT list.
restore_pt_order_from_meddra <- TRUE

# ------------------------------- main ---------------------------------------- #

dir_create_safe(MASTER_ROOT)
manifest <- load_manifest(MANIFEST_CSV, MASTER_MANIFEST_SPEC)
counts_list <- list()

message("Loading master DEMO...")
Demo <- load_master_table("DEMO", cols = NULL, ensure_quarter = TRUE)
assert_has_cols(
  Demo,
  c("primaryid", "quarter", "fda_dt", "event_dt", "sex", "reporter_country", "age_in_days", "wt_in_kgs"),
  "master DEMO"
)

Demo[, primaryid := normalize_text(primaryid)]
Demo[, quarter := normalize_text(quarter)]

if (uniqueN(Demo$primaryid) != nrow(Demo)) {
  stop("Master DEMO is not unique by primaryid; run finalize before RB dedup.", call. = FALSE)
}

message("Loading master REAC...")
Reac <- load_master_table("REAC", cols = c("primaryid", "pt"))
assert_has_cols(Reac, c("primaryid", "pt"), "master REAC")
Reac[, primaryid := normalize_text(primaryid)]
Reac <- Reac[!is.na(primaryid)]
Reac <- restore_pt_order(Reac)  # pt as ordered factor in MedDRA order (PTs are sorted in this order when building duplicate keys)

message("Loading master DRUG...")
Drug <- load_master_table("DRUG", cols = c("primaryid", "role_cod", "substance"))
assert_has_cols(Drug, c("primaryid", "role_cod", "substance"), "master DRUG")
Drug[, primaryid := normalize_text(primaryid)]
Drug[, role_cod := as.character(role_cod)]
Drug[, substance := as.character(substance)]
Drug <- Drug[!is.na(primaryid)]

counts_list[[length(counts_list) + 1L]] <- data.table(
  step = c("demo_loaded", "reac_loaded", "drug_loaded"),
  n_rows = c(nrow(Demo), nrow(Reac), nrow(Drug))
)

# Smaller DEMO view for join construction; keep full DEMO for final writeback.
demo_view <- Demo[, .(
  primaryid,
  fda_dt,
  event_dt,
  sex,
  reporter_country,
  age_in_days,
  wt_in_kgs
)]

message("Building duplicate-signature table...")
temp_obj <- build_temp_table(
  demo_view = demo_view,
  reac_dt   = Reac,
  drug_dt   = Drug
)
temp <- temp_obj$temp
counts_list[[length(counts_list) + 1L]] <- temp_obj$counts

rm(temp_obj, demo_view, Reac, Drug)
gc()

# 1) Full conservative rule-based duplicates
message("Flagging RB_duplicates...")
complete_duplicates <- c(
  "event_dt", "sex", "reporter_country", "age_in_days", "wt_in_kgs",
  "pt", "PS", "SS", "IC"
)

rb1 <- flag_duplicates(
  temp = temp,
  key_cols = complete_duplicates,
  flag_name = "RB_duplicates"
)
counts_list[[length(counts_list) + 1L]] <- rb1$counts

setkey(Demo, primaryid)
setkey(rb1$flags, primaryid)
Demo[rb1$flags, RB_duplicates := i.RB_duplicates]
Demo[is.na(RB_duplicates), RB_duplicates := FALSE]

# 2) Suspect-drugs-only duplicate screen
message("Flagging RB_duplicates_only_susp...")
complete_duplicates <- c(
  "event_dt", "sex", "reporter_country", "age_in_days", "wt_in_kgs",
  "pt", "suspected"
)

rb2 <- flag_duplicates(
  temp = temp,
  key_cols = complete_duplicates,
  flag_name = "RB_duplicates_only_susp"
)
counts_list[[length(counts_list) + 1L]] <- rb2$counts

setkey(rb2$flags, primaryid)
Demo[rb2$flags, RB_duplicates_only_susp := i.RB_duplicates_only_susp]
Demo[is.na(RB_duplicates_only_susp), RB_duplicates_only_susp := FALSE]

rm(temp, rb1, rb2)
gc()

# Final checks
if (Demo[, any(is.na(RB_duplicates))]) {
  stop("RB_duplicates contains NA values after assignment", call. = FALSE)
}

if (Demo[, any(is.na(RB_duplicates_only_susp))]) {
  stop("RB_duplicates_only_susp contains NA values after assignment", call. = FALSE)
}

counts_list[[length(counts_list) + 1L]] <- data.table(
  step = c(
    "final_demo_rows",
    "RB_duplicates_true",
    "RB_duplicates_false",
    "RB_duplicates_only_susp_true",
    "RB_duplicates_only_susp_false"
  ),
  n_rows = c(
    nrow(Demo),
    Demo[RB_duplicates == TRUE, .N],
    Demo[RB_duplicates == FALSE, .N],
    Demo[RB_duplicates_only_susp == TRUE, .N],
    Demo[RB_duplicates_only_susp == FALSE, .N]
  )
)

# Write updated DEMO parquet files back by quarter
message("Writing updated DEMO parquet partitions...")
demo_manifest <- write_quarter_partitions(
  Demo, DEMO_DIR, "DEMO", overwrite = overwrite_results, compression = parquet_compression
)
manifest <- upsert_manifest(manifest, demo_manifest, MASTER_MANIFEST_SPEC)
save_manifest(manifest, MANIFEST_CSV)

# Write counts
counts_dt <- rbindlist(counts_list, fill = TRUE, use.names = TRUE)
write_counts(counts_dt, COUNTS_CSV)

message("")
message("Done.")
message("Updated DEMO dir: ", DEMO_DIR)
message("Manifest:        ", MANIFEST_CSV)
message("Counts:          ", COUNTS_CSV)
