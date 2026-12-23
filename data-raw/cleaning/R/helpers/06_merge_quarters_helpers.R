# ------------------------------------------------------------------------------
# Helpers for 06_merge_quarters.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions
# that read settings (paths, overwrite flags, ...) defined in the script or in
# helpers/config.R say so; those must be defined before the function is called.
# ------------------------------------------------------------------------------

# Table folder names (upper case) found under a directory.
list_detected_table_dirs <- function(root_dir) {
  if (!dir.exists(root_dir)) return(character())
  dirs <- list.dirs(root_dir, recursive = FALSE, full.names = FALSE)
  dirs <- toupper(dirs)
  dirs[nzchar(dirs)]
}

# Tables to consolidate: TABLES, plus every table folder found in data_master if
# include_all_detected_tables.
# Uses script settings: include_all_detected_tables, MASTER_ROOT, TABLES.
resolve_tables <- function() {
  tables <- toupper(TABLES)

  if (include_all_detected_tables && dir.exists(MASTER_ROOT)) {
    detected <- list_detected_table_dirs(MASTER_ROOT)
    tables <- union(tables, detected)
  }

  tables
}

# Restore R types before saving RDS: ordered factors (MedDRA PT, role_cod,
# outc_cod), plain factors, integer/numeric columns.
# Uses script settings: OUTC_LEVELS, restore_ordered_factors, ROLE_COD_LEVELS.
restore_table_types <- function(dt, tbl_name, meddra_levels = NULL) {
  tbl_name <- toupper(tbl_name)

  # ---- ordered factors (gated by restore_ordered_factors) ----
  if (restore_ordered_factors) {
    if (tbl_name == "REAC" && !is.null(meddra_levels)) {
      if ("pt"           %in% names(dt)) dt[, pt           := pt_factor(pt,           meddra_levels, "REAC pt")]
      if ("drug_rec_act" %in% names(dt)) dt[, drug_rec_act := pt_factor(drug_rec_act, meddra_levels, "REAC drug_rec_act")]
    }
    if (tbl_name == "INDI" && !is.null(meddra_levels)) {
      if ("indi_pt" %in% names(dt)) dt[, indi_pt := pt_factor(indi_pt, meddra_levels, "INDI indi_pt")]
    }
    if (tbl_name == "DRUG") {
      if ("role_cod" %in% names(dt)) dt[, role_cod := factor(as.character(role_cod), ROLE_COD_LEVELS, ordered = TRUE)]
    }
    if (tbl_name == "OUTC" && !is.null(OUTC_LEVELS)) {
      if ("outc_cod" %in% names(dt)) dt[, outc_cod := factor(as.character(outc_cod), OUTC_LEVELS, ordered = TRUE)]
    }
  }

  # ---- unordered factors ----
  if (tbl_name == "DEMO") {
    for (col in c("sex", "age_grp", "occp_cod", "rept_cod", "occr_country",
                  "reporter_country", "i_f_cod", "e_sub", "quarter", "caseversion"))
      convert_col_to_factor(dt, col)
  }
  if (tbl_name == "DRUG") {
    for (col in c("substance", "drugname", "prod_ai")) convert_col_to_factor(dt, col)
  }
  if (tbl_name == "DRUG_INFO") {
    for (col in c("dechal", "rechal", "route", "dose_form", "dose_freq")) convert_col_to_factor(dt, col)
  }

  # ---- integer / numeric conversions ----
  if (tbl_name == "DEMO") {
    for (col in c("event_dt", "fda_dt", "init_fda_dt", "mfr_dt", "rept_dt")) convert_col_to_int(dt, col)
  }
  if (tbl_name == "DRUG_INFO") {
    for (col in c("drug_seq", "val_vbm", "exp_dt")) convert_col_to_int(dt, col)
  }
  if (tbl_name %in% c("DRUG", "INDI", "THER")) {
    convert_col_to_int(dt, "drug_seq")
  }
  if (tbl_name == "THER") {
    convert_col_to_int(dt, "event_dt")
    for (col in c("start_dt", "end_dt")) convert_col_to_num(dt, col)
  }

  dt
}

# Sort by primaryid / caseid / drug_seq / ... when sort_tables_before_save is
# TRUE.
# Uses script settings: sort_tables_before_save.
sort_table_for_save <- function(dt, tbl_name) {
  if (!sort_tables_before_save || nrow(dt) == 0L) return(dt)

  preferred <- c(
    "primaryid", "caseid", "drug_seq", "indi_drug_seq",
    "start_dt", "end_dt", "quarter"
  )
  cols <- intersect(preferred, names(dt))

  if (length(cols)) {
    setorderv(dt, cols = cols, order = rep(1L, length(cols)), na.last = TRUE)
  }

  dt
}

# Reads all quarter parquets into a single data.table (materialises into R heap).
# Applies type restoration and optional sorting. Used for RDS output.
# Uses script settings: MASTER_ROOT.
read_partitioned_table <- function(tbl_name, meddra_levels = NULL) {
  files <- list_quarter_files(file.path(MASTER_ROOT, toupper(tbl_name)), tbl_name,
                              recursive = FALSE, allow_empty = TRUE)
  if (nrow(files) == 0L) {
    return(list(data = NULL, source_files = 0L, source_rows = 0L))
  }

  arrow_tables <- vector("list", nrow(files))
  src_rows     <- integer(nrow(files))

  for (i in seq_len(nrow(files))) {
    tbl             <- read_parquet(files$path[i], as_data_frame = FALSE)
    src_rows[i]     <- tbl$num_rows
    arrow_tables[[i]] <- tbl
  }

  dt <- setDT(as.data.frame(do.call(concat_tables, arrow_tables)))
  rm(arrow_tables)
  gc()

  dt <- restore_table_types(dt, tbl_name, meddra_levels = meddra_levels)
  dt <- sort_table_for_save(dt, tbl_name)

  list(
    data         = dt,
    source_files = nrow(files),
    source_rows  = sum(src_rows)
  )
}

# Reads all quarter parquets into a single Arrow Table (stays off R heap).
# Used for parquet output and for tables in parquet_tables.
# Uses script settings: MASTER_ROOT.
read_partitioned_arrow <- function(tbl_name) {
  files <- list_quarter_files(file.path(MASTER_ROOT, toupper(tbl_name)), tbl_name,
                              recursive = FALSE, allow_empty = TRUE)
  if (nrow(files) == 0L) {
    return(list(data = NULL, source_files = 0L, source_rows = 0L))
  }

  arrow_tbls <- vector("list", nrow(files))
  src_rows   <- integer(nrow(files))

  for (i in seq_len(nrow(files))) {
    tbl             <- read_parquet(files$path[i], as_data_frame = FALSE)
    src_rows[i]     <- tbl$num_rows
    arrow_tbls[[i]] <- tbl
  }

  combined <- do.call(concat_tables, arrow_tbls)
  rm(arrow_tbls)
  gc()

  list(data = combined, source_files = nrow(files), source_rows = sum(src_rows))
}

# Saves a data.table to RDS.
# Uses script settings: compress_rds, overwrite_results, RDS_ROOT.
save_table_rds <- function(dt, tbl_name) {
  out_file <- file.path(RDS_ROOT, sprintf("%s.rds", toupper(tbl_name)))

  if (file.exists(out_file) && !overwrite_results) {
    return(list(
      out_file     = out_file,
      written_rows = NA_integer_,
      status       = "skipped_existing",
      format       = "rds",
      notes        = "existing RDS preserved"
    ))
  }

  if (file.exists(out_file) && overwrite_results) unlink(out_file, force = TRUE)

  gc()
  saveRDS(dt, out_file, compress = compress_rds)

  list(
    out_file     = out_file,
    written_rows = nrow(dt),
    status       = "written",
    format       = "rds",
    notes        = if (isTRUE(compress_rds)) "compressed" else "uncompressed"
  )
}

# Saves an Arrow Table or data.table to a single consolidated parquet file.
# Uses script settings: overwrite_results, parquet_compression, RDS_ROOT.
save_table_parquet <- function(x, tbl_name) {
  out_file <- file.path(RDS_ROOT, sprintf("%s.parquet", toupper(tbl_name)))

  if (file.exists(out_file) && !overwrite_results) {
    return(list(
      out_file     = out_file,
      written_rows = NA_integer_,
      status       = "skipped_existing",
      format       = "parquet",
      notes        = "existing parquet preserved"
    ))
  }

  if (file.exists(out_file) && overwrite_results) unlink(out_file, force = TRUE)

  write_parquet(x, out_file, compression = parquet_compression)

  n_rows <- if (inherits(x, "ArrowTabular")) as.integer(x$num_rows) else nrow(x)

  list(
    out_file     = out_file,
    written_rows = n_rows,
    status       = "written",
    format       = "parquet",
    notes        = parquet_compression
  )
}
