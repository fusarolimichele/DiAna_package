# ------------------------------------------------------------------------------
# Script: 03b_sync_drug_dictionary.R
# Purpose:
#   Keep the DiAna drug dictionary in step with manual review and with FAERS.
#   drugnames_standardized.csv is the curated source of truth; this script
#   1. applies reviewed rows of drug_fixed.csv (checked = TRUE) to it, setting
#      Substance and Checked = TRUE, and removes them from drug_fixed.csv
#      (skipped if there is no drug_fixed.csv);
#   2. when script 03 has written drugname_counts_cumulative.csv for every DRUG
#      quarter, refreshes N and freq and appends FAERS drugnames the
#      dictionary does not list yet (Substance NA: the review to-do list);
#   3. exports DiAna_dictionary.csv (drugname;Substance) from it, and Excel
#      copies of both files.
#
#   Typical cycle: review drug_fixed.csv -> run 03b -> rerun 03 (uses the new
#   mappings and writes fresh counts) -> run 03b again to refresh N/freq.
#
# Inputs:
#   - external/DiAna_dictionary/drugnames_standardized.csv
#   - external/manual_fix/drug_fixed.csv                  (optional)
#   - data_clean/reports/drugname_counts_cumulative.csv   (optional, from 03)
#   - data_clean/faers_standardize_manifest.csv           (optional, from 03)
#
# Outputs:
#   - external/DiAna_dictionary/drugnames_standardized.csv (updated in place)
#   - external/DiAna_dictionary/DiAna_dictionary.csv       (export, not read)
#   - external/DiAna_dictionary/drugnames_standardized.xlsx (export, not read)
#   - external/DiAna_dictionary/DiAna_dictionary.xlsx      (export, not read)
#   - external/manual_fix/drug_fixed.csv                   (applied rows removed)
#   - data_clean/reports/drug_fixed_applied_<timestamp>.csv
#   - data_clean/reports/drug_fixed_conflicts.csv
#
# Notes:
#   - A reviewed row never silently replaces a substance the dictionary
#     already has: it is reported as a conflict and stays in drug_fixed.csv,
#     unless its override column is TRUE.
#   - Rows are matched on the exact drugname, then on normalize_drugname(), the
#     key script 03 looks up.
#   - Set DRY_RUN <- TRUE to see what would change without writing anything.
# ------------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(data.table)
  library(writexl)
})

# ------------------------------- configuration ------------------------------- #

# Run from the root of the DiAna package. Settings are in config.yaml, paths in
# R/helpers/config.R.
source(file.path("data-raw", "cleaning", "R", "helpers", "config.R"))
source(file.path(HELPERS_DIR, "utils.R"))
source(file.path(HELPERS_DIR, "03_standardize_faers_helpers.R"))
source(file.path(HELPERS_DIR, "03b_sync_drug_dictionary_helpers.R"))

DRY_RUN        <- FALSE
REFRESH_COUNTS <- TRUE

COUNTS_CSV    <- DRUG_COUNTS_CSV
MANIFEST_CSV  <- STANDARDIZE_MANIFEST_CSV
CONFLICTS_CSV <- file.path(REPORT_ROOT, "drug_fixed_conflicts.csv")

# ------------------------------- load ---------------------------------------- #

dict <- read_dict_text(DIANA_PATH)
assert_has_cols(dict, c("V1", "drugname", "Substance", "Checked", "OpenRefine", "N", "freq"),
                "drugnames_standardized.csv")
n_dict_start <- nrow(dict)
key_norm <- normalize_drugname(dict$drugname)

# ------------------------------- 1. reviewed rows ---------------------------- #

has_fix <- file.exists(DRUG_FIX_PATH)
fix <- if (has_fix) {
  read_dict_text(DRUG_FIX_PATH)
} else {
  data.table(drugname = character(), substance = character(),
             override = character(), checked = character())
}
assert_has_cols(fix, c("drugname", "substance", "override", "checked"), "drug_fixed.csv")

todo_i <- which(is_true_flag(fix$checked))
todo <- fix[todo_i]
todo[, `:=`(
  sub_new  = canonical_substance(substance),
  ovr      = is_true_flag(override),
  key      = normalize_drugname(drugname)
)]

dup <- todo[, .(n_sub = uniqueN(sub_new)), by = key][n_sub > 1L]
if (nrow(dup)) {
  stop("drug_fixed.csv: these names are reviewed twice with different substances: ",
       paste(head(dup$key, 10), collapse = " | "), call. = FALSE)
}

todo[, idx := match(drugname, dict$drugname)]
todo[is.na(idx), idx := match(key, key_norm)]
todo[, sub_cur := canonical_substance(dict$Substance[idx])]
todo[, action := fcase(
  is.na(idx),                                   "append",
  is.na(sub_cur),                               "fill",
  !is.na(sub_new) & sub_cur == sub_new,         "confirm",
  ovr,                                          "override",
  default =                                     "conflict"
)]

apply_rows <- todo[action %chin% c("fill", "confirm", "override")]
if (nrow(apply_rows)) {
  set(dict, i = apply_rows$idx, j = "Substance",
      value = fifelse(is.na(apply_rows$sub_new), "NA", apply_rows$sub_new))
  set(dict, i = apply_rows$idx, j = "Checked", value = "TRUE")
}

new_rows <- unique(todo[action == "append"], by = "key")
if (nrow(new_rows)) {
  next_id <- suppressWarnings(max(as.integer(dict$V1), na.rm = TRUE))
  if (!is.finite(next_id)) next_id <- 0L
  dict <- rbindlist(list(dict, data.table(
    V1 = as.character(next_id + seq_len(nrow(new_rows))),
    drugname = new_rows$key,
    Substance = fifelse(is.na(new_rows$sub_new), "NA", new_rows$sub_new),
    Checked = "TRUE",
    OpenRefine = "NA",
    N = "NA",
    freq = "NA"
  )), use.names = TRUE)
  key_norm <- c(key_norm, new_rows$key)
}

conflicts <- todo[action == "conflict",
                  .(drugname, dictionary_substance = sub_cur, proposed_substance = sub_new)]
done_names <- todo[action != "conflict", drugname]
fix_left <- fix[!(drugname %chin% done_names)]

if (!has_fix) {
  message("No drug_fixed.csv at ", DRUG_FIX_PATH, ": no reviewed rows to apply.")
} else message(sprintf("drug_fixed.csv: %d reviewed rows -> %d filled, %d already equal, %d overridden, %d new rows, %d conflicts (kept).",
                nrow(todo), sum(todo$action == "fill"), sum(todo$action == "confirm"),
                sum(todo$action == "override"), nrow(new_rows), nrow(conflicts)))

# ------------------------------- 2. counts ----------------------------------- #

counts_refreshed <- FALSE
if (REFRESH_COUNTS && file.exists(COUNTS_CSV) && file.size(COUNTS_CSV) > 0) {
  counts_ok <- TRUE
  if (file.exists(MANIFEST_CSV)) {
    mf <- fread(MANIFEST_CSV)
    bad <- mf[output_table == "DRUG" & !(status %chin% c("written", "skipped_existing"))]
    if (nrow(bad)) {
      counts_ok <- FALSE
      warning(sprintf("N/freq not refreshed: %d DRUG quarters failed in the last 03 run (%s).",
                      nrow(bad), paste(head(bad$quarter, 5), collapse = ", ")), call. = FALSE)
    }
  }

  if (counts_ok) {
    counts <- fread(COUNTS_CSV, select = c("drugname", "N"), colClasses = list(character = "drugname"))
    counts <- counts[!is.na(drugname), .(N = sum(N)), by = drugname]

    # Several dictionary rows can share a normalized key; give the count to
    # the row script 03 uses (the first with a substance), 0 to the others.
    has_sub <- !(normalize_dict_term(dict$Substance) %in% NA_character_)
    ord <- order(!has_sub, seq_len(nrow(dict)))
    primary <- logical(nrow(dict))
    primary[ord[!duplicated(key_norm[ord])]] <- TRUE

    n_new <- counts$N[match(key_norm, counts$drugname)]
    n_new[is.na(n_new) | !primary] <- 0L

    unseen <- counts[!(drugname %chin% key_norm)]
    if (nrow(unseen)) {
      dict <- rbindlist(list(dict, data.table(
        V1 = NA_character_, drugname = unseen$drugname, Substance = "NA",
        Checked = "NA", OpenRefine = "NA", N = NA_character_, freq = NA_character_
      )), use.names = TRUE)
      n_new <- c(n_new, unseen$N)
    }

    dict[, N := as.character(n_new)]
    dict[, freq := format_freq(100 * n_new / sum(n_new))]
    dict <- dict[order(-n_new)]
    dict[, V1 := as.character(seq_len(.N))]
    counts_refreshed <- TRUE
    message(sprintf("N/freq refreshed from %s: %d names added from FAERS, %d dictionary names not seen (N = 0).",
                    basename(COUNTS_CSV), nrow(unseen), sum(n_new == 0L)))
  }
} else {
  message("N/freq not refreshed: run 03 first to write ", COUNTS_CSV, ".")
}

# ------------------------------- 3. write ------------------------------------ #

message(sprintf("drugnames_standardized.csv: %d -> %d rows; %d with a substance.",
                n_dict_start, nrow(dict), sum(!(normalize_dict_term(dict$Substance) %in% NA_character_))))

if (DRY_RUN) {
  message("DRY_RUN: nothing written.")
  if (nrow(conflicts)) print(conflicts)
} else {
  dir_create_safe(REPORT_ROOT)
  if (nrow(todo)) {
    stamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
    applied_log <- todo[action != "conflict", !c("key", "idx", "ovr")]
    fwrite(applied_log, file.path(REPORT_ROOT, sprintf("drug_fixed_applied_%s.csv", stamp)), sep = ";")
  }
  if (has_fix) fwrite(conflicts, CONFLICTS_CSV, sep = ";")

  write_dict_text(dict, DIANA_PATH)
  write_dict_text(dict[, .(drugname, Substance)], DIANA_EXPORT, bom = TRUE)
  if (has_fix) write_dict_text(fix_left, DRUG_FIX_PATH)
  write_dict_xlsx(dict, DIANA_PATH_XLSX, num_cols = c("V1", "N", "freq"))
  write_dict_xlsx(dict[, .(drugname, Substance)], DIANA_EXPORT_XLSX)

  message("Written: ", DIANA_PATH)
  message("Written: ", DIANA_EXPORT)
  message("Written: ", DIANA_PATH_XLSX)
  message("Written: ", DIANA_EXPORT_XLSX)
  if (has_fix) message(sprintf("Written: %s (%d rows left to review)", DRUG_FIX_PATH, nrow(fix_left)))
  if (nrow(conflicts)) message(sprintf("Conflicts: %s (%d rows)", CONFLICTS_CSV, nrow(conflicts)))
}
