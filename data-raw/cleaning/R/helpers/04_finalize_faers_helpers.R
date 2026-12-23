# ------------------------------------------------------------------------------
# Helpers for 04_finalize_faers.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions
# that read settings (paths, overwrite flags, ...) defined in the script or in
# helpers/config.R say so; those must be defined before the function is called.
# ------------------------------------------------------------------------------

# Empty (primaryid, quarter) key table.
empty_key_dt <- function() {
  data.table(
    primaryid = character(),
    quarter   = character()
  )
}

# Coerce a flag stored as logical, number or text (Y/N, TRUE/FALSE, 1/0) to
# logical.
coerce_logical_flag <- function(x) {
  if (is.logical(x)) return(x)
  
  if (is.numeric(x)) {
    out <- rep(NA, length(x))
    out[!is.na(x)] <- x[!is.na(x)] != 0
    return(out)
  }
  
  x <- toupper(normalize_text(x))
  out <- rep(NA, length(x))
  
  out[x %chin% c("TRUE", "T", "1", "Y", "YES")]  <- TRUE
  out[x %chin% c("FALSE", "F", "0", "N", "NO")] <- FALSE
  
  out
}

# Files of one table from the file index, in chronological quarter order.
get_table_files <- function(file_index, tbl_name) {
  dt <- copy(file_index[table_name == toupper(tbl_name)])
  if (nrow(dt) == 0L) return(dt)
  
  dt[, qrank := quarter_rank(quarter)]
  setorder(dt, qrank, file_name)
  dt[, qrank := NULL]
  dt[]
}

# Sortable integer for FAERS dates (YYYY, YYYYMM, YYYYMMDD); -1 for
# missing/invalid.
faers_date_rank <- function(x) {
  x <- normalize_text(x)
  out <- rep(-1L, length(x))
  
  ok4 <- !is.na(x) & nchar(x) == 4L & grepl("^[0-9]{4}$", x)
  ok6 <- !is.na(x) & nchar(x) == 6L & grepl("^[0-9]{6}$", x)
  ok8 <- !is.na(x) & nchar(x) == 8L & grepl("^[0-9]{8}$", x)
  
  out[ok4] <- as.integer(paste0(x[ok4], "0000"))
  out[ok6] <- as.integer(paste0(x[ok6], "00"))
  out[ok8] <- as.integer(x[ok8])
  
  out
}

# Numeric value used for ranking; missing or non-numeric values become -Inf.
num_rank <- function(x) {
  x <- suppressWarnings(as.numeric(normalize_text(x)))
  x[is.na(x)] <- -Inf
  x
}

# Create data_master/<TABLE>/ (wiping it first if overwrite) and return its
# path.
# Uses script settings: MASTER_ROOT.
prepare_table_dir <- function(tbl_name, overwrite = FALSE) {
  out_dir <- file.path(MASTER_ROOT, toupper(tbl_name))
  if (overwrite && dir.exists(out_dir)) {
    unlink(out_dir, recursive = TRUE, force = TRUE)
  }
  dir_create_safe(out_dir)
  out_dir
}

# Write one table-quarter to data_master (skips existing files unless
# overwrite_results).
# Uses script settings: overwrite_results, parquet_compression.
write_master_quarter <- function(dt, tbl_name, qtr_id, source_rows = NA_integer_) {
  out_dir <- prepare_table_dir(tbl_name, overwrite = FALSE)
  out_file <- file.path(out_dir, sprintf("%s_%s.parquet", toupper(tbl_name), toupper(qtr_id)))
  
  if (file.exists(out_file)) {
    if (overwrite_results) {
      unlink(out_file, force = TRUE)
    } else {
      return(list(
        out_file = out_file,
        source_rows = source_rows,
        written_rows = NA_integer_,
        status = "skipped_existing",
        notes = "existing output preserved"
      ))
    }
  }
  
  write_parquet(dt, out_file, compression = parquet_compression)
  
  list(
    out_file = out_file,
    source_rows = source_rows,
    written_rows = nrow(dt),
    status = "written",
    notes = NA_character_
  )
}

# Turn (primaryid, quarter) keys into a list: quarter -> primaryids to keep.
make_keep_map <- function(keys_dt) {
  if (nrow(keys_dt) == 0L) return(list())
  
  keys_dt <- unique(copy(keys_dt[, .(primaryid, quarter)]))
  keys_dt[, primaryid := normalize_text(primaryid)]
  keys_dt[, quarter := normalize_text(quarter)]
  
  split(keys_dt$primaryid, keys_dt$quarter)
}

# Unique (primaryid, quarter) keys of a table.
key_unique <- function(dt) {
  if (nrow(dt) == 0L) return(empty_key_dt())
  unique(copy(dt[, .(primaryid, quarter)]))
}

# (primaryid, quarter) keys present in all the given tables.
key_intersect <- function(...) {
  xs <- list(...)
  if (!length(xs)) return(empty_key_dt())
  
  xs <- lapply(xs, key_unique)
  if (any(vapply(xs, nrow, integer(1)) == 0L)) {
    return(empty_key_dt())
  }
  
  out <- xs[[1]]
  setkey(out, primaryid, quarter)
  
  if (length(xs) > 1L) {
    for (i in 2:length(xs)) {
      y <- xs[[i]]
      setkey(y, primaryid, quarter)
      out <- merge(out, y, by = c("primaryid", "quarter"))
    }
  }
  
  unique(out[])
}

# Stop if final DEMO has missing ids/quarters, duplicate primaryids, or deleted
# caseids.
validate_demo_final <- function(demo_dt, deleted_caseids = character()) {
  assert_has_cols(demo_dt, c("primaryid", "caseid", "quarter"), "final DEMO")
  
  if (any(is.na(demo_dt$primaryid))) {
    stop("final DEMO contains missing primaryid values", call. = FALSE)
  }
  
  if (any(is.na(normalize_text(demo_dt$quarter)))) {
    stop("final DEMO contains missing/blank quarter values", call. = FALSE)
  }
  
  if (uniqueN(demo_dt$primaryid) != nrow(demo_dt)) {
    stop("final DEMO is not unique by primaryid", call. = FALSE)
  }
  
  if (length(deleted_caseids) && demo_dt[, any(caseid %chin% deleted_caseids)]) {
    stop("final DEMO still contains deleted caseids", call. = FALSE)
  }
  
  invisible(TRUE)
}

# ------------------------------- DEMO finalization --------------------------- #

# Load and normalize cleaned DEMO across all quarters.
load_all_demo <- function(clean_index) {
  files <- get_table_files(clean_index, "DEMO")
  if (nrow(files) == 0L) stop("No cleaned DEMO parquet files found.", call. = FALSE)
  
  parts <- lapply(files$path, read_parquet_dt)
  dt <- rbindlist(parts, use.names = TRUE, fill = TRUE)
  dt <- unique(dt)
  
  assert_has_cols(dt, c("primaryid", "caseid", "quarter"), "cleaned DEMO")
  
  # Optional columns used in ranking/dedup; create if absent so logic is stable.
  for (nm in c("fda_dt", "rept_dt", "caseversion", "mfr_num", "mfr_sndr", "lit_ref")) {
    if (!(nm %in% names(dt))) dt[, (nm) := NA_character_]
  }
  
  for (j in names(dt)) {
    if (is.character(dt[[j]]) || is.factor(dt[[j]])) {
      set(dt, j = j, value = normalize_text(dt[[j]]))
    }
  }
  
  dt <- dt[!is.na(primaryid)]
  dt[]
}

# All caseids listed in the cleaned DELETED files.
load_all_deleted_caseids <- function(clean_index) {
  files <- get_table_files(clean_index, "DELETED")
  if (nrow(files) == 0L) return(character())
  
  parts <- lapply(files$path, function(p) {
    dt <- read_parquet_dt(p)
    if (!("caseid" %in% names(dt))) return(character())
    safe_unique_char(dt$caseid)
  })
  
  unique(unlist(parts, use.names = FALSE))
}

# Remove deleted cases, then keep only the latest report per primaryid, per
# caseid and (optionally) per manufacturer number.
finalize_demo_global <- function(demo_dt, deleted_caseids, apply_mfr_dedup = TRUE) {
  dt <- copy(demo_dt)
  initial_n <- nrow(dt)
  
  # Remove nullified cases
  if (length(deleted_caseids)) {
    dt <- dt[!caseid %chin% deleted_caseids]
  }
  after_deleted_n <- nrow(dt)
  
  # Ranking helpers: missing values are ranked low so they never win as "latest".
  dt[, qrank        := quarter_rank(quarter)]
  dt[, fda_rank     := faers_date_rank(fda_dt)]
  dt[, rept_rank    := faers_date_rank(rept_dt)]
  dt[, version_rank := num_rank(caseversion)]
  
  # Keep latest row per primaryid
  setorderv(
    dt,
    cols = c("primaryid", "qrank", "fda_rank", "rept_rank", "version_rank", "caseid"),
    order = c(1, 1, 1, 1, 1, 1),
    na.last = FALSE
  )
  dt <- dt[dt[, .I[.N], by = primaryid]$V1]
  after_primaryid_n <- nrow(dt)
  
  # Keep latest caseversion per caseid
  setorderv(
    dt,
    cols = c("caseid", "version_rank", "qrank", "fda_rank", "rept_rank", "primaryid"),
    order = c(1, 1, 1, 1, 1, 1),
    na.last = FALSE
  )
  dt <- dt[dt[, .I[.N], by = caseid]$V1]
  after_caseid_n <- nrow(dt)
  
  # Remove duplicated manufacturer IDs
  if (apply_mfr_dedup) {
    keep_missing <- dt[is.na(mfr_num) | is.na(mfr_sndr), .I]
    
    keep_present <- integer()
    if (dt[!is.na(mfr_num) & !is.na(mfr_sndr), .N] > 0L) {
      setorderv(
        dt,
        cols = c("mfr_num", "mfr_sndr", "fda_rank", "qrank", "version_rank", "primaryid"),
        order = c(1, 1, 1, 1, 1, 1),
        na.last = FALSE
      )
      
      keep_present <- dt[
        !is.na(mfr_num) & !is.na(mfr_sndr),
        .I[.N],
        by = .(mfr_num, mfr_sndr)
      ]$V1
    }
    
    keep_idx <- sort(unique(c(keep_missing, keep_present)))
    dt <- dt[keep_idx]
  }
  after_mfr_n <- nrow(dt)
  
  dt[, c("qrank", "fda_rank", "rept_rank", "version_rank") := NULL]
  
  # Final uniqueness should be by primaryid.
  dt <- unique(dt)
  if (uniqueN(dt$primaryid) != nrow(dt)) {
    stop("DEMO finalization did not produce unique primaryid rows", call. = FALSE)
  }
  
  list(
    demo = dt[],
    counts = data.table(
      step = c(
        "demo_loaded",
        "after_deleted_caseids",
        "after_latest_primaryid",
        "after_latest_caseid",
        "after_mfr_dedup"
      ),
      n_rows = c(
        initial_n,
        after_deleted_n,
        after_primaryid_n,
        after_caseid_n,
        after_mfr_n
      )
    )
  )
}

# ------------------------------- membership scans ---------------------------- #

# Fill in the missing substances of a DRUG table (by reference): UNTRANSLATED_DRUG
# when the drug has a name, "unspecified" when it has none. These drugs are kept, so
# that their reports count in the totals of the analyses.
label_missing_substances <- function(dt) {
  dt[, substance := normalize_term(substance)]
  named <- rep(FALSE, nrow(dt))
  for (col in intersect(c("drugname", "prod_ai"), names(dt))) {
    named <- named | !is.na(normalize_text(dt[[col]]))
  }
  dt[is.na(substance), substance := fifelse(named[is.na(dt$substance)], UNTRANSLATED_DRUG, "unspecified")]
  invisible(dt)
}

# Report keys with at least one valid drug, and report keys with a trial drug. A
# drug without a substance is valid (see label_missing_substances).
# Uses script settings: INVALID_DRUGS.
collect_valid_drug_membership <- function(clean_index, keep_keys) {
  files <- get_table_files(clean_index, "DRUG")
  if (nrow(files) == 0L) {
    return(list(valid = empty_key_dt(), trial = empty_key_dt()))
  }
  
  keep_map <- make_keep_map(keep_keys)
  valid_keys <- vector("list", nrow(files))
  trial_keys <- vector("list", nrow(files))
  
  for (i in seq_len(nrow(files))) {
    p <- files$path[i]
    qtr_id <- files$quarter[i]
    
    keep_pids <- keep_map[[qtr_id]]
    if (is.null(keep_pids) || !length(keep_pids)) {
      valid_keys[[i]] <- empty_key_dt()
      trial_keys[[i]] <- empty_key_dt()
      next
    }
    
    dt <- read_parquet_dt(p)
    assert_has_cols(dt, "primaryid", paste0("DRUG file ", basename(p)))
    
    needed <- intersect(c("primaryid", "substance", "trial"), names(dt))
    dt <- dt[, ..needed]
    
    dt[, primaryid := normalize_text(primaryid)]
    if ("trial" %in% names(dt)) {
      dt[, trial := coerce_logical_flag(trial)]
    } else {
      dt[, trial := FALSE]
    }
    
    dt <- dt[primaryid %chin% keep_pids]
    
    valid_keys[[i]] <- unique(
      dt[
        !normalize_term(substance) %chin% INVALID_DRUGS,
        .(primaryid, quarter = qtr_id)
      ]
    )
    
    trial_keys[[i]] <- unique(
      dt[
        !is.na(trial) & trial,
        .(primaryid, quarter = qtr_id)
      ]
    )
    
    rm(dt)
    gc()
  }
  
  list(
    valid = unique(rbindlist(valid_keys, fill = TRUE)),
    trial = unique(rbindlist(trial_keys, fill = TRUE))
  )
}

# Report keys with at least one valid reaction.
# Uses script settings: INVALID_REACTIONS.
collect_valid_reac_membership <- function(clean_index, keep_keys) {
  files <- get_table_files(clean_index, "REAC")
  if (nrow(files) == 0L) {
    return(empty_key_dt())
  }
  
  keep_map <- make_keep_map(keep_keys)
  valid_keys <- vector("list", nrow(files))
  
  for (i in seq_len(nrow(files))) {
    p <- files$path[i]
    qtr_id <- files$quarter[i]
    
    keep_pids <- keep_map[[qtr_id]]
    if (is.null(keep_pids) || !length(keep_pids)) {
      valid_keys[[i]] <- empty_key_dt()
      next
    }
    
    dt <- read_parquet_dt(p)
    assert_has_cols(dt, c("primaryid", "pt"), paste0("REAC file ", basename(p)))
    
    dt <- dt[, .(primaryid, pt)]
    dt[, primaryid := normalize_text(primaryid)]
    dt[, pt := normalize_term(pt)]
    dt <- dt[primaryid %chin% keep_pids]
    
    valid_keys[[i]] <- unique(
      dt[
        !is.na(pt) & !pt %chin% INVALID_REACTIONS,
        .(primaryid, quarter = qtr_id)
      ]
    )
    
    rm(dt)
    gc()
  }
  
  unique(rbindlist(valid_keys, fill = TRUE))
}

# ------------------------------- table streaming ----------------------------- #

# Filter a table quarter by quarter to the kept report keys (dropping invalid
# drugs/reactions, and labelling untranslated drugs) and write it to data_master.
# Uses script settings: INVALID_DRUGS, INVALID_REACTIONS, overwrite_results.
stream_filter_write_primaryid_table <- function(clean_index, tbl_name, keep_keys) {
  files <- get_table_files(clean_index, tbl_name)
  if (nrow(files) == 0L) return(data.table())
  
  prepare_table_dir(tbl_name, overwrite = overwrite_results)
  
  keep_map <- make_keep_map(keep_keys)
  rows_out <- vector("list", nrow(files))
  
  for (i in seq_len(nrow(files))) {
    p <- files$path[i]
    qtr_id <- files$quarter[i]
    keep_pids <- keep_map[[qtr_id]]
    
    dt <- read_parquet_dt(p)
    src_n <- nrow(dt)
    
    assert_has_cols(dt, "primaryid", paste0(tbl_name, " file ", basename(p)))
    dt[, primaryid := normalize_text(primaryid)]
    
    if (is.null(keep_pids) || !length(keep_pids)) {
      dt <- dt[0]
    } else {
      dt <- dt[primaryid %chin% keep_pids]
    }
    
    if (tbl_name == "DRUG" && "substance" %in% names(dt)) {
      label_missing_substances(dt)
      dt <- dt[!substance %chin% INVALID_DRUGS]
    }
    
    if (tbl_name == "REAC" && "pt" %in% names(dt)) {
      dt[, pt := normalize_term(pt)]
      dt <- dt[!is.na(pt) & !pt %chin% INVALID_REACTIONS]
    }
    
    dt <- unique(dt)
    
    res <- write_master_quarter(dt, tbl_name, qtr_id, source_rows = src_n)
    
    rows_out[[i]] <- data.table(
      output_table = tbl_name,
      quarter = qtr_id,
      out_file = res$out_file,
      source_rows = res$source_rows,
      written_rows = res$written_rows,
      status = res$status,
      timestamp = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      notes = res$notes
    )
    
    rm(dt)
    gc()
  }
  
  rbindlist(rows_out, fill = TRUE)
}

# Copy DELETED quarter by quarter to data_master.
# Uses script settings: overwrite_results.
stream_filter_write_deleted <- function(clean_index) {
  files <- get_table_files(clean_index, "DELETED")
  if (nrow(files) == 0L) return(data.table())
  
  prepare_table_dir("DELETED", overwrite = overwrite_results)
  rows_out <- vector("list", nrow(files))
  
  for (i in seq_len(nrow(files))) {
    p <- files$path[i]
    qtr_id <- files$quarter[i]
    
    dt <- read_parquet_dt(p)
    src_n <- nrow(dt)
    dt <- unique(dt)
    
    res <- write_master_quarter(dt, "DELETED", qtr_id, source_rows = src_n)
    
    rows_out[[i]] <- data.table(
      output_table = "DELETED",
      quarter = qtr_id,
      out_file = res$out_file,
      source_rows = res$source_rows,
      written_rows = res$written_rows,
      status = res$status,
      timestamp = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      notes = res$notes
    )
    
    rm(dt)
    gc()
  }
  
  rbindlist(rows_out, fill = TRUE)
}
