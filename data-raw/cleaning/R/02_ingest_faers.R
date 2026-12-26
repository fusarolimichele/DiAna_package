# ------------------------------------------------------------------------------
# Script: 02_ingest_faers.R
# Purpose:
#   Read extracted FAERS ASCII TXT files, harmonize column names, keep only
#   required columns, and write quarter-level staged parquet files.
#
# Inputs:
#   - data_raw/faers_ascii/**/**/*.txt
#
# Outputs:
#   - data_stage/<TABLE>/<TABLE>_<YYQ#>.parquet
#   - data_stage/faers_file_inventory.csv
#   - data_stage/faers_ingest_manifest.csv
#
# Notes:
#   - This is the staging layer only.
#   - Text patching is NOT done here; run the dedicated patch script first.
#   - It does not standardize PTs, drug names, dates, age, or deduplicate cases.
#   - All staged columns are written as character to keep schema stable.
#   - DRUG is staged wide once; downstream scripts can derive DRUG and DRUG_INFO.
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
source(file.path(HELPERS_DIR, "02_ingest_faers_helpers.R"))

INVENTORY_CSV <- file.path(STAGE_ROOT, "faers_file_inventory.csv")
MANIFEST_CSV <- file.path(STAGE_ROOT, "faers_ingest_manifest.csv")
SCHEMA_WARNINGS_CSV <- file.path(STAGE_ROOT, "faers_schema_warnings.csv")
COLUMN_PROFILES_CSV <- file.path(STAGE_ROOT, "faers_unexpected_column_profiles.csv")
max_profile_examples <- 5L
max_profile_chars <- 80L

fail_on_discarded_columns <- TRUE

# ------------------------------- schema specs -------------------------------- #

TABLE_SPECS <- list(
  DEMO = list(
    rename = c(
      isr              = "primaryid",
      case             = "caseid",
      foll_seq         = "caseversion",
      i_f_cod          = "i_f_cod",
      i_f_code         = "i_f_cod",
      event_dt         = "event_dt",
      mfr_dt           = "mfr_dt",
      fda_dt           = "fda_dt",
      init_fda_dt      = "init_fda_dt",
      rept_cod         = "rept_cod",
      mfr_num          = "mfr_num",
      mfr_sndr         = "mfr_sndr",
      age              = "age",
      age_cod          = "age_cod",
      age_grp          = "age_grp",
      gndr_cod         = "sex",
      sex              = "sex",
      e_sub            = "e_sub",
      wt               = "wt",
      wt_cod           = "wt_cod",
      rept_dt          = "rept_dt",
      occp_cod         = "occp_cod",
      to_mfr           = "to_mfr",
      reporter_country = "reporter_country",
      occr_country     = "occr_country",
      auth_num         = "auth_num",
      lit_ref          = "lit_ref"
    ),
    keep = c(
      "primaryid", "caseid", "caseversion", "i_f_cod", "sex", "age", "age_cod", "age_grp",
      "wt", "wt_cod", "reporter_country", "occr_country", "event_dt", "rept_dt",
      "mfr_dt", "init_fda_dt", "fda_dt", "rept_cod", "occp_cod", "mfr_num",
      "mfr_sndr", "to_mfr", "e_sub", "auth_num", "lit_ref"
    ),
    exclude = c("image", "death_dt", "confid")
  ),
  DRUG = list(
    rename = c(
      isr            = "primaryid",
      drug_seq       = "drug_seq",
      role_cod       = "role_cod",
      drugname       = "drugname",
      prod_ai        = "prod_ai",
      val_vbm        = "val_vbm",
      route          = "route",
      dose_vbm       = "dose_vbm",
      dechal         = "dechal",
      rechal         = "rechal",
      lot_num        = "lot_num",
      lot_nbr        = "lot_num",
      nda_num        = "nda_num",
      exp_dt         = "exp_dt",
      dose_form      = "dose_form",
      dose_freq      = "dose_freq",
      cum_dose_unit  = "cum_dose_unit",
      cum_dose_chr   = "cum_dose_chr",
      dose_amt       = "dose_amt",
      dose_unit      = "dose_unit"
    ),
    keep = c(
      "primaryid", "drug_seq", "role_cod", "drugname", "prod_ai", "val_vbm", "route",
      "dose_vbm", "dechal", "rechal", "lot_num", "nda_num", "exp_dt", "dose_form",
      "dose_freq", "cum_dose_unit", "cum_dose_chr", "dose_amt", "dose_unit"
    ),
    exclude = c("caseid")
  ),
  INDI = list(
    rename = c(
      isr           = "primaryid",
      drug_seq      = "drug_seq",
      indi_drug_seq = "drug_seq",
      indi_pt       = "indi_pt"
    ),
    keep = c("primaryid", "drug_seq", "indi_pt"),
    exclude = c("caseid")
  ),
  OUTC = list(
    rename = c(
      isr       = "primaryid",
      outc_cod  = "outc_cod",
      outc_code = "outc_cod"
    ),
    keep = c("primaryid", "outc_cod"),
    exclude = c("caseid")
  ),
  REAC = list(
    rename = c(
      isr          = "primaryid",
      pt           = "pt",
      drug_rec_act = "drug_rec_act"
    ),
    keep = c("primaryid", "pt", "drug_rec_act"),
    exclude = c("caseid")
  ),
  RPSR = list(
    rename = c(
      isr      = "primaryid",
      rpsr_cod = "rpsr_cod"
    ),
    keep = c("primaryid", "rpsr_cod"),
    exclude = c("caseid")
  ),
  THER = list(
    rename = c(
      isr          = "primaryid",
      drug_seq     = "drug_seq",
      dsg_drug_seq = "drug_seq",
      start_dt     = "start_dt",
      end_dt       = "end_dt",
      dur          = "dur",
      dur_cod      = "dur_cod"
    ),
    keep = c("primaryid", "drug_seq", "start_dt", "end_dt", "dur", "dur_cod"),
    exclude = c("caseid")
  ),
  DELETED = list(
    rename = c(
      caseid = "caseid"
    ),
    keep = c("caseid"),
    exclude = character()
  )
)
validate_table_specs(TABLE_SPECS)

# ------------------------------- main ---------------------------------------- #

dir_create_safe(STAGE_ROOT)
schema_warnings <- load_manifest(SCHEMA_WARNINGS_CSV, SCHEMA_WARNINGS_SPEC)
column_profiles <- load_manifest(COLUMN_PROFILES_CSV, COLUMN_PROFILES_SPEC)
if (!dir.exists(ASCII_ROOT)) {
  stop(
    "ASCII_ROOT does not exist: ", ASCII_ROOT,
    "\nRun download/extract first."
  )
}

txt_files <- list.files(
  path = ASCII_ROOT,
  pattern = "\\.[Tt][Xx][Tt]$",
  recursive = TRUE,
  full.names = TRUE
)

if (!length(txt_files)) {
  stop("No TXT files found under: ", ASCII_ROOT)
}

# Drop helper/stat/size files
txt_files <- txt_files[!grepl("(?i)(STAT|SIZE)", basename(txt_files), perl = TRUE)]

inventory <- data.table(path = txt_files)
inventory[, file_name := basename(path)]
inventory[, quarter := vapply(path, extract_quarter_yyq, character(1))]
inventory[, table_name := vapply(path, table_from_path, character(1))]
inventory[, include_for_stage := !is.na(table_name)]
inventory[, notes := NA_character_]

# Keep a full inventory for auditing, including ignored files.
save_manifest(inventory[order(table_name, quarter, file_name, na.last = TRUE)], INVENTORY_CSV)

recognized <- inventory[include_for_stage == TRUE]

if (nrow(recognized) == 0L) {
  stop("No recognized FAERS table TXT files found under: ", ASCII_ROOT)
}

bad_quarters <- recognized[is.na(quarter)]
if (nrow(bad_quarters) > 0L) {
  stop(
    "Quarter parsing failed for recognized FAERS files:\n",
    paste(bad_quarters$path, collapse = "\n"),
    call. = FALSE
  )
}

# Staged files must have their raw files: later steps process every staged quarter
staged <- list_quarter_files(STAGE_ROOT, allow_empty = TRUE)
no_raw <- staged[!recognized, on = c("table_name", "quarter")]
if (nrow(no_raw)) {
  fail(
    paste(
      "data_stage has quarter(s) without raw files in %s: %s. Put the raw files",
      "back, delete these staged files, or skip 02 with --from 03."
    ),
    ASCII_ROOT, paste(sort(unique(no_raw$quarter)), collapse = ", ")
  )
}

manifest <- load_manifest(MANIFEST_CSV, INGEST_MANIFEST_SPEC)

# Forget quarters that were removed on purpose, both raw and staged
removed <- manifest[!recognized, on = c("table_name", "quarter")]
if (nrow(removed)) {
  message(
    "No longer in the data folder, removed from the manifest: ",
    paste(sort(unique(removed$quarter)), collapse = ", ")
  )
  manifest <- manifest[!removed, on = c("table_name", "quarter")]
}

tables_to_build <- intersect(names(TABLE_SPECS), unique(recognized$table_name))
tables_to_build <- sort(tables_to_build)
written_files <- character() # staged files written in this run (for check_scope)

if (!length(tables_to_build)) {
  stop("No recognized FAERS tables matched TABLE_SPECS.")
}

for (tbl in tables_to_build) {
  spec <- TABLE_SPECS[[tbl]]
  inv_t <- recognized[table_name == tbl]
  if (nrow(inv_t) == 0L) next
  quarters <- sort(unique(inv_t$quarter))

  message("")
  message("================================================================")
  message(sprintf(
    "TABLE: %s | %d source file(s) | %d quarter(s)",
    tbl, nrow(inv_t), length(quarters)
  ))
  message("================================================================")
  for (qtr in quarters) {
    inv_q <- inv_t[quarter == qtr]
    if (nrow(inv_q) == 0L) next

    message("")
    message(sprintf("Processing %s %s from %d file(s)", tbl, qtr, nrow(inv_q)))

    res <- tryCatch(
      {
        write_stage_table(
          table_name = tbl,
          quarter = qtr,
          files = inv_q$path,
          spec = spec,
          schema_warnings_dt = schema_warnings,
          column_profiles_dt = column_profiles
        )
      },
      error = function(e) {
        list(
          out_file = file.path(STAGE_ROOT, tbl, sprintf("%s_%s.parquet", tbl, qtr)),
          n_rows = NA_integer_,
          status = "error",
          notes = conditionMessage(e),
          schema_warnings_dt = schema_warnings,
          column_profiles_dt = column_profiles
        )
      }
    )

    if (identical(res$status, "written")) written_files <- c(written_files, res$out_file)

    # pull updated schema warning log out of the result
    schema_warnings <- res$schema_warnings_dt
    column_profiles <- res$column_profiles_dt
    manifest_row <- data.table(
      table_name = tbl,
      quarter = qtr,
      out_file = res$out_file,
      n_source = nrow(inv_q),
      n_rows = res$n_rows,
      status = res$status,
      timestamp = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      notes = res$notes
    )

    manifest <- upsert_manifest(manifest, manifest_row, INGEST_MANIFEST_SPEC)

    # persist after every table-quarter so the run is restartable
    save_manifest(manifest, MANIFEST_CSV)
    if (is.null(schema_warnings)) {
      schema_warnings <- load_manifest(SCHEMA_WARNINGS_CSV, SCHEMA_WARNINGS_SPEC)
    }

    if (is.null(column_profiles)) {
      column_profiles <- load_manifest(COLUMN_PROFILES_CSV, COLUMN_PROFILES_SPEC)
    }
    save_manifest(schema_warnings, SCHEMA_WARNINGS_CSV)
    save_manifest(column_profiles, COLUMN_PROFILES_CSV)
    message(sprintf(
      "Completed %s %s | status=%s | rows=%s",
      tbl, qtr, res$status,
      ifelse(is.na(res$n_rows), "NA", format(res$n_rows, big.mark = ","))
    ))

    if (!is.na(res$notes) && nzchar(res$notes)) {
      message("  notes: ", res$notes)
    }
  }
}

message("")
message("Done.")
message("Inventory: ", INVENTORY_CSV)
message("Manifest:  ", MANIFEST_CSV)
message("Stage dir: ", STAGE_ROOT)
if (file.exists(SCHEMA_WARNINGS_CSV)) {
  sw <- fread(SCHEMA_WARNINGS_CSV, na.strings = c("", "NA"))
  setDT(sw)

  if (nrow(sw) > 0L) {
    warning(
      sprintf(
        "Schema warnings were recorded (%d row(s)). Review %s before treating the run as clean.",
        nrow(sw), SCHEMA_WARNINGS_CSV
      ),
      call. = FALSE
    )
  } else {
    message("No schema warnings recorded.")
  }
}
## check ingest faers-----------------------------------------------------------
suppressPackageStartupMessages({
  library(data.table)
  library(arrow)
})

options(timeout = 1200)

# ------------------------------- configuration ------------------------------- #

allowed_manifest_status <- c("written", "skipped_existing", "error")

# ------------------------------- schema specs -------------------------------- #

TABLE_SPECS <- list(
  DEMO = list(
    rename = c(
      isr              = "primaryid",
      case             = "caseid",
      foll_seq         = "caseversion",
      i_f_cod          = "i_f_cod",
      i_f_code         = "i_f_cod",
      event_dt         = "event_dt",
      mfr_dt           = "mfr_dt",
      fda_dt           = "fda_dt",
      init_fda_dt      = "init_fda_dt",
      rept_cod         = "rept_cod",
      mfr_num          = "mfr_num",
      mfr_sndr         = "mfr_sndr",
      age              = "age",
      age_cod          = "age_cod",
      age_grp          = "age_grp",
      gndr_cod         = "sex",
      sex              = "sex",
      e_sub            = "e_sub",
      wt               = "wt",
      wt_cod           = "wt_cod",
      rept_dt          = "rept_dt",
      occp_cod         = "occp_cod",
      to_mfr           = "to_mfr",
      reporter_country = "reporter_country",
      occr_country     = "occr_country",
      auth_num         = "auth_num",
      lit_ref          = "lit_ref"
    ),
    keep = c(
      "primaryid", "caseid", "caseversion", "i_f_cod", "sex", "age", "age_cod", "age_grp",
      "wt", "wt_cod", "reporter_country", "occr_country", "event_dt", "rept_dt",
      "mfr_dt", "init_fda_dt", "fda_dt", "rept_cod", "occp_cod", "mfr_num",
      "mfr_sndr", "to_mfr", "e_sub", "auth_num", "lit_ref"
    )
  ),
  DRUG = list(
    rename = c(
      isr            = "primaryid",
      drug_seq       = "drug_seq",
      role_cod       = "role_cod",
      drugname       = "drugname",
      prod_ai        = "prod_ai",
      val_vbm        = "val_vbm",
      route          = "route",
      dose_vbm       = "dose_vbm",
      dechal         = "dechal",
      rechal         = "rechal",
      lot_num        = "lot_num",
      lot_nbr        = "lot_num",
      nda_num        = "nda_num",
      exp_dt         = "exp_dt",
      dose_form      = "dose_form",
      dose_freq      = "dose_freq",
      cum_dose_unit  = "cum_dose_unit",
      cum_dose_chr   = "cum_dose_chr",
      dose_amt       = "dose_amt",
      dose_unit      = "dose_unit"
    ),
    keep = c(
      "primaryid", "drug_seq", "role_cod", "drugname", "prod_ai", "val_vbm", "route",
      "dose_vbm", "dechal", "rechal", "lot_num", "nda_num", "exp_dt", "dose_form",
      "dose_freq", "cum_dose_unit", "cum_dose_chr", "dose_amt", "dose_unit"
    )
  ),
  INDI = list(
    rename = c(
      isr           = "primaryid",
      drug_seq      = "drug_seq",
      indi_drug_seq = "drug_seq",
      indi_pt       = "indi_pt"
    ),
    keep = c("primaryid", "drug_seq", "indi_pt")
  ),
  OUTC = list(
    rename = c(
      isr       = "primaryid",
      outc_cod  = "outc_cod",
      outc_code = "outc_cod"
    ),
    keep = c("primaryid", "outc_cod")
  ),
  REAC = list(
    rename = c(
      isr          = "primaryid",
      pt           = "pt",
      drug_rec_act = "drug_rec_act"
    ),
    keep = c("primaryid", "pt", "drug_rec_act")
  ),
  RPSR = list(
    rename = c(
      isr      = "primaryid",
      rpsr_cod = "rpsr_cod"
    ),
    keep = c("primaryid", "rpsr_cod")
  ),
  THER = list(
    rename = c(
      isr          = "primaryid",
      drug_seq     = "drug_seq",
      dsg_drug_seq = "drug_seq",
      start_dt     = "start_dt",
      end_dt       = "end_dt",
      dur          = "dur",
      dur_cod      = "dur_cod"
    ),
    keep = c("primaryid", "drug_seq", "start_dt", "end_dt", "dur", "dur_cod")
  ),
  DELETED = list(
    rename = c(
      caseid = "caseid"
    ),
    keep = c("caseid")
  )
)

# ------------------------------- checks -------------------------------------- #

dir_exists_or_fail(ASCII_ROOT, "ASCII_ROOT")
dir_exists_or_fail(STAGE_ROOT, "STAGE_ROOT")
file_exists_or_fail(INVENTORY_CSV, "Inventory")
file_exists_or_fail(MANIFEST_CSV, "Manifest")

txt_files <- list.files(
  path = ASCII_ROOT,
  pattern = "\\.[Tt][Xx][Tt]$",
  recursive = TRUE,
  full.names = TRUE
)

if (!length(txt_files)) {
  fail("No TXT files found under %s", ASCII_ROOT)
}

txt_files <- txt_files[!grepl("(?i)(STAT|SIZE)", basename(txt_files), perl = TRUE)]

current_inventory <- data.table(path = txt_files)
current_inventory[, file_name := basename(path)]
current_inventory[, quarter := vapply(path, extract_quarter_yyq, character(1))]
current_inventory[, table_name := vapply(path, table_from_path, character(1))]
current_inventory[, include_for_stage := !is.na(table_name)]
current_inventory[, notes := NA_character_]

saved_inventory <- expand_data_paths(strict_fread(INVENTORY_CSV, na.strings = c("", "NA")))
setDT(saved_inventory)

# check saved inventory content against current scan
inv_cols <- c("path", "file_name", "quarter", "table_name", "include_for_stage")
missing_inv_cols <- setdiff(inv_cols, names(saved_inventory))
if (length(missing_inv_cols)) {
  fail("Inventory CSV missing required columns: %s", paste(missing_inv_cols, collapse = ", "))
}

ci <- copy(current_inventory[, ..inv_cols])
si <- copy(saved_inventory[, ..inv_cols])

setorderv(ci, inv_cols)
setorderv(si, inv_cols)

if (!identical(ci, si)) {
  fail("Saved inventory does not match current TXT scan.")
}
pass("OK: saved inventory matches current TXT scan.")

recognized <- current_inventory[include_for_stage == TRUE]
if (nrow(recognized) == 0L) {
  fail("No recognized FAERS tables found in TXT inventory.")
}
pass("OK: found %d recognized FAERS TXT file(s).", nrow(recognized))

bad_quarters <- recognized[is.na(quarter)]
if (nrow(bad_quarters) > 0L) {
  fail("Recognized TXT files with unparseable quarter:\n%s", paste(bad_quarters$path, collapse = "\n"))
}
pass("OK: all recognized FAERS TXT files have parseable quarters.")

manifest <- expand_data_paths(strict_fread(MANIFEST_CSV, na.strings = c("", "NA")))
setDT(manifest)

man_cols <- c("table_name", "quarter", "out_file", "n_source", "n_rows", "status", "timestamp", "notes")
missing_man_cols <- setdiff(man_cols, names(manifest))
if (length(missing_man_cols)) {
  fail("Manifest CSV missing required columns: %s", paste(missing_man_cols, collapse = ", "))
}

bad_status <- manifest[!(status %in% allowed_manifest_status)]
if (nrow(bad_status) > 0L) {
  fail("Manifest contains unexpected status values.")
}
pass("OK: manifest statuses are valid.")

dup_man <- manifest[, .N, by = .(table_name, quarter, out_file)][N > 1L]
if (nrow(dup_man) > 0L) {
  fail("Manifest contains duplicate (table_name, quarter, out_file) rows.")
}
pass("OK: manifest keys are unique.")

manifest_errors <- manifest[status == "error"]
if (nrow(manifest_errors) > 0L) {
  fail("Manifest contains %d error row(s). Fix ingestion first.", nrow(manifest_errors))
}
pass("OK: manifest contains no error rows.")

expected_groups <- unique(recognized[, .(
  table_name,
  quarter,
  out_file = file.path(STAGE_ROOT, table_name, sprintf("%s_%s.parquet", table_name, quarter))
)])

man_groups <- unique(manifest[, .(table_name, quarter, out_file)])

setkey(expected_groups, table_name, quarter, out_file)
setkey(man_groups, table_name, quarter, out_file)

if (!identical(expected_groups, man_groups)) {
  fail("Manifest table-quarter coverage does not match recognized source-file groups.")
}
pass("OK: manifest table-quarter coverage matches recognized source-file groups.")

# Table-quarters that get the slow checks below
check_groups <- if (identical(check_scope, "all")) {
  expected_groups
} else if (identical(check_scope, "none")) {
  expected_groups[0]
} else if (identical(check_scope, "new")) {
  expected_groups[out_file %in% written_files]
} else {
  unknown_quarters <- setdiff(check_scope, expected_groups$quarter)
  if (length(unknown_quarters)) {
    fail("check_scope: no source files for quarter(s) %s", paste(unknown_quarters, collapse = ", "))
  }
  expected_groups[quarter %in% check_scope]
}
pass(
  "Slow checks (check_scope = %s): %d of %d table-quarter(s).",
  paste(check_scope, collapse = ", "), nrow(check_groups), nrow(expected_groups)
)

# Per staged parquet checks
for (i in seq_len(nrow(check_groups))) {
  tbl <- check_groups$table_name[i]
  qtr <- check_groups$quarter[i]
  out_file_i <- check_groups$out_file[i]
  spec <- TABLE_SPECS[[tbl]]

  row_man <- manifest[
    table_name == tbl &
      quarter == qtr &
      out_file == out_file_i
  ]

  if (nrow(row_man) != 1L) {
    fail("Expected exactly one manifest row for %s %s", tbl, qtr)
  }
  row_man <- row_man[1]

  if (!file.exists(out_file_i)) {
    fail("Missing staged parquet file for %s %s: %s", tbl, qtr, out_file_i)
  }

  dt_stage <- read_parquet_dt(out_file_i)

  # expected standardized columns from source-file headers
  source_files <- recognized[table_name == tbl & quarter == qtr, path]
  expected_cols_list <- lapply(
    source_files,
    function(p) {
      read_header_only_expected_cols(
        path = p,
        table_name = tbl,
        spec = spec
      )
    }
  )
  expected_cols <- unique(unlist(expected_cols_list, use.names = FALSE))

  if (!("quarter" %in% expected_cols)) {
    expected_cols <- c(expected_cols, "quarter")
  }

  if (!setequal(names(dt_stage), expected_cols)) {
    fail(
      "Column set mismatch for %s %s.\nExpected: %s\nActual:   %s",
      tbl, qtr,
      paste(sort(expected_cols), collapse = ", "),
      paste(sort(names(dt_stage)), collapse = ", ")
    )
  }

  if (nrow(dt_stage) != nrow(unique(dt_stage))) {
    fail("Exact duplicate rows found in staged parquet for %s %s.", tbl, qtr)
  }

  if (!("quarter" %in% names(dt_stage))) {
    fail("quarter column missing in staged parquet for %s %s.", tbl, qtr)
  }

  bad_qvals <- unique(dt_stage$quarter)
  bad_qvals <- bad_qvals[!is.na(bad_qvals)]
  if (!all(bad_qvals == qtr)) {
    fail(
      "quarter column values do not match expected quarter for %s %s: %s",
      tbl, qtr, paste(bad_qvals, collapse = ", ")
    )
  }

  if (identical(row_man$status, "written")) {
    if (is.na(row_man$n_rows)) {
      fail("Manifest n_rows is NA for written output %s %s.", tbl, qtr)
    }
    if (nrow(dt_stage) != row_man$n_rows) {
      fail(
        "Manifest n_rows mismatch for %s %s: manifest=%d actual=%d",
        tbl, qtr, row_man$n_rows, nrow(dt_stage)
      )
    }
  }

  n_source_expected <- length(source_files)
  if (!identical(as.integer(row_man$n_source), as.integer(n_source_expected))) {
    fail(
      "Manifest n_source mismatch for %s %s: manifest=%d expected=%d",
      tbl, qtr, row_man$n_source, n_source_expected
    )
  }
}
pass("OK: checked staged parquet files passed manifest, column-set, quarter, and duplicate checks.")

# -------------------------- raw-reader spot checks --------------------------- #

# DELETED is left out: its files start with a blank line instead of a header, so
# the line count does not apply. The full rebuild below still checks them.
spot_groups <- check_groups[table_name != "DELETED", .(table_name, quarter)]
sample_files <- choose_representative_files(
  current_inventory[spot_groups, on = c("table_name", "quarter")]
)

if (nrow(spot_groups) && !length(sample_files)) {
  fail("Could not select representative source files for spot checks.")
}

pass("Running raw-reader spot checks on %d representative TXT file(s).", length(sample_files))

for (p in sample_files) {
  tbl <- table_from_path(p)
  spec <- TABLE_SPECS[[tbl]]

  # check raw line count vs fread row count
  raw_line_count <- count_file_lines(p)

  dt_fread <- tryCatch(
    {
      strict_fread(
        file = p,
        sep = "$",
        header = TRUE,
        quote = "",
        comment.char = "",
        na.strings = "",
        fill = TRUE,
        showProgress = FALSE,
        data.table = TRUE
      )
    },
    finally = {
      try(closeAllConnections(), silent = TRUE)
    }
  )

  expected_data_rows <- raw_line_count - 1L
  if (nrow(dt_fread) != expected_data_rows) {
    fail(
      "Raw-reader spot check failed for %s: fread rows=%d, line_count-1=%d",
      p, nrow(dt_fread), expected_data_rows
    )
  }

  # check normalized/renamed/kept header
  expected_cols <- read_header_only_expected_cols(
    path = p,
    table_name = tbl,
    spec = spec
  )

  dt_check <- read_faers_ascii_check(
    path = p,
    table_name = tbl,
    spec = spec
  )

  if (!identical(names(dt_check), expected_cols)) {
    fail(
      "Normalized header mismatch for %s.\nExpected: %s\nActual:   %s",
      p,
      paste(expected_cols, collapse = ", "),
      paste(names(dt_check), collapse = ", ")
    )
  }

  # check quarter value
  uq <- unique(dt_check$quarter)
  uq <- uq[!is.na(uq)]
  if (length(uq) > 1L) {
    fail("More than one quarter value found after ingest transform for %s", p)
  }
}
pass("OK: raw-reader spot checks passed.")

# -------------------------- optional full rebuild check ---------------------- #
# Rebuild each staged table-quarter in check_scope from source TXT and compare
# to parquet.
# This is heavier, but it is the strongest validation of the revised script.

pass("Running full rebuild comparison for %d table-quarter output(s)...", nrow(check_groups))

for (i in seq_len(nrow(check_groups))) {
  tbl <- check_groups$table_name[i]
  qtr <- check_groups$quarter[i]
  out_file <- check_groups$out_file[i]
  spec <- TABLE_SPECS[[tbl]]
  print(paste0(tbl, qtr))

  source_files <- recognized[table_name == tbl & quarter == qtr, path]

  rebuilt_parts <- lapply(source_files, function(p) read_faers_ascii_check(p, tbl, spec = spec))
  rebuilt <- rbindlist(rebuilt_parts, use.names = TRUE, fill = TRUE)
  rebuilt <- unique(rebuilt)

  staged <- read_parquet_dt(out_file)

  # harmonize column order before comparing
  common_order <- names(rebuilt)
  if (!setequal(names(rebuilt), names(staged))) {
    fail("Full rebuild column-set mismatch for %s %s.", tbl, qtr)
  }

  setcolorder(staged, common_order)
  setcolorder(rebuilt, common_order)

  # compare sorted content
  setkeyv(rebuilt, common_order)
  setkeyv(staged, common_order)

  if (!identical(rebuilt, staged)) {
    fail("Full rebuild content mismatch for %s %s.", tbl, qtr)
  }
}
pass("OK: full rebuild comparison passed for %d table-quarter output(s).", nrow(check_groups))

message("")
message("All requested ingestion/staging checks passed.")

# inspecting bad lines ---------------------------------------------------------
# bad_file <- "./data_raw/faers_ascii/2012Q1/ascii/DEMO12Q1.TXT"
# lines <- readLines(bad_file, warn = FALSE, encoding = "UTF-8")
#
# cat(lines[1], "\n\n")                # header
# cat(lines[105917], "\n\n")           # offending line
# cat(lines[105916], "\n\n")           # previous line
# cat(lines[105918], "\n\n")           # next line
#
# count_fields <- function(x) lengths(strsplit(x, "\\$", perl = TRUE))
#
# header_n <- count_fields(lines[1])
# bad_n    <- count_fields(lines[105917])
#
# header_n
# bad_n
#
#
# endsWith(lines[105917], "$")
# endsWith(lines[1], "$")
#
# nearby_counts <- data.table(
#   line_no = 105910:105925,
#   n_fields = vapply(lines[105910:105925], count_fields, integer(1))
# )
#
# nearby_counts
#
# r1 <- purrr::flatten(strsplit(as.character(lines[1], "\n\n"),split="\\$"))
# r_bad <- purrr::flatten(strsplit(as.character(lines[105917], "\n\n"),split="\\$"))             # header
# r_good <- purrr::flatten(strsplit(as.character(lines[105916], "\n\n"),split="\\$"))             # header
#
# View(rbindlist(list(r1,r_bad,r_good),fill = TRUE,use.names=FALSE))
#
