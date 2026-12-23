# ------------------------------------------------------------------------------
# Helpers for 02_ingest_faers.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions
# that read settings (paths, overwrite flags, ...) defined in the script or in
# helpers/config.R say so; those must be defined before the function is called.
# ------------------------------------------------------------------------------

# Shorten strings longer than max_chars, ending them with '...'.
truncate_text <- function(x, max_chars = 80L) {
  x <- as.character(x)
  x[is.na(x)] <- NA_character_
  
  too_long <- !is.na(x) & nchar(x) > max_chars
  x[too_long] <- paste0(substr(x[too_long], 1L, max_chars - 3L), "...")
  x
}

# Profile columns (non-missing count, distinct count, example values) for the
# unexpected-column log.
profile_columns <- function(dt, file_path, table_name, quarter, column_names,
                            stage,
                            max_examples = 5L,
                            max_chars = 80L) {
  if (!length(column_names)) {
    return(data.table(
      timestamp = character(),
      file_path = character(),
      table_name = character(),
      quarter = character(),
      stage = character(),
      column_name = character(),
      n_non_missing = integer(),
      n_unique_non_missing = integer(),
      example_values = character()
    ))
  }
  
  out <- rbindlist(
    lapply(column_names, function(col) {
      vals <- dt[[col]]
      vals_chr <- trimws(as.character(vals))
      vals_chr[vals_chr == ""] <- NA_character_
      
      non_missing <- vals_chr[!is.na(vals_chr)]
      uniq_vals <- unique(non_missing)
      uniq_vals <- truncate_text(uniq_vals, max_chars = max_chars)
      
      examples <- head(uniq_vals, max_examples)
      example_text <- if (length(examples)) {
        paste(examples, collapse = " | ")
      } else {
        NA_character_
      }
      
      data.table(
        timestamp = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
        file_path = file_path,
        table_name = table_name,
        quarter = quarter,
        stage = stage,
        column_name = col,
        n_non_missing = length(non_missing),
        n_unique_non_missing = length(uniq_vals),
        example_values = example_text
      )
    }),
    fill = TRUE,
    use.names = TRUE
  )
  
  out
}

# Append new rows to the column-profile log.
append_column_profiles <- function(profiles_dt, new_rows) {
  if (nrow(new_rows) == 0L) return(profiles_dt)
  if (nrow(profiles_dt) == 0L) return(copy(new_rows))
  rbindlist(list(profiles_dt, new_rows), fill = TRUE, use.names = TRUE)
}

# Print one message per profiled unexpected column.
message_column_profiles <- function(profile_dt) {
  if (nrow(profile_dt) == 0L) return(invisible(NULL))
  
  for (i in seq_len(nrow(profile_dt))) {
    message(sprintf(
      paste0(
        "Unexpected column profile | table=%s | quarter=%s | stage=%s | ",
        "column=%s | non_missing=%s | unique_non_missing=%s | examples=%s"
      ),
      profile_dt$table_name[i],
      profile_dt$quarter[i],
      profile_dt$stage[i],
      profile_dt$column_name[i],
      ifelse(is.na(profile_dt$n_non_missing[i]), "NA", profile_dt$n_non_missing[i]),
      ifelse(is.na(profile_dt$n_unique_non_missing[i]), "NA", profile_dt$n_unique_non_missing[i]),
      ifelse(is.na(profile_dt$example_values[i]), "<all missing>", profile_dt$example_values[i])
    ))
  }
  
  invisible(NULL)
}

# TRUE where a value is NA or blank after trimming.
is_blank_or_na <- function(x) {
  x_chr <- trimws(as.character(x))
  is.na(x_chr) | x_chr == ""
}

# Names of fread placeholder columns (V1, V2, ...) that are entirely empty.
find_all_missing_v_columns <- function(dt) {
  nms <- names(dt)
  v_cols <- nms[grepl("^v[0-9]+$", nms, perl = TRUE)]
  
  if (!length(v_cols)) return(character())
  
  keep_artifacts <- vapply(
    v_cols,
    function(nm) all(is_blank_or_na(dt[[nm]])),
    logical(1)
  )
  
  v_cols[keep_artifacts]
}

# Drop the given columns (by reference) if they exist.
drop_columns_if_present <- function(dt, cols) {
  cols <- intersect(cols, names(dt))
  if (!length(cols)) return(dt)
  dt[, (cols) := NULL]
  dt
}

# Print which empty placeholder columns are ignored for a file.
message_ignored_artifact_columns <- function(path, table_name, quarter, column_names,
                                             stage,
                                             notes = "All-missing placeholder columns from fread fill behavior.") {
  if (!length(column_names)) return(invisible(NULL))
  
  message(sprintf(
    paste0(
      "Ignoring artifact column(s) | table=%s | quarter=%s | stage=%s | ",
      "file=%s | columns=%s"
    ),
    table_name,
    quarter,
    stage,
    path,
    paste(column_names, collapse = ", ")
  ))
  
  if (!is.na(notes) && nzchar(notes)) {
    message("  reason: ", notes)
  }
  
  invisible(NULL)
}

# Extract the quarter as 'YYQn' (e.g. 18Q1) from a path containing '2018Q1' or
# '18Q1'.
extract_quarter_yyq <- function(x) {
  s <- toupper(paste(x, collapse = " "))
  
  m1 <- regexpr("((19|20)[0-9]{2})Q[1-4]", s, perl = TRUE)
  if (m1[1] != -1L) {
    hit <- regmatches(s, m1)
    yr4 <- sub("Q[1-4]$", "", hit)
    qtr <- sub("^.*(Q[1-4])$", "\\1", hit)
    return(paste0(substr(yr4, 3, 4), qtr))
  }
  
  m2 <- regexpr("[0-9]{2}Q[1-4]", s, perl = TRUE)
  if (m2[1] != -1L) {
    return(regmatches(s, m2))
  }
  
  NA_character_
}

# Map a FAERS ASCII file name to its table (DEMO, DRUG, ..., DELETED); NA if
# unrecognized.
table_from_path <- function(path) {
  b <- basename(path)
  
  if (grepl("(?i)^demo", b, perl = TRUE))    return("DEMO")
  if (grepl("(?i)^drug", b, perl = TRUE))    return("DRUG")
  if (grepl("(?i)^indi", b, perl = TRUE))    return("INDI")
  if (grepl("(?i)^outc", b, perl = TRUE))    return("OUTC")
  if (grepl("(?i)^reac", b, perl = TRUE))    return("REAC")
  if (grepl("(?i)^rpsr", b, perl = TRUE))    return("RPSR")
  if (grepl("(?i)^ther", b, perl = TRUE))    return("THER")
  if (grepl("(?i)^delete", b, perl = TRUE))  return("DELETED")
  
  NA_character_
}

# Turn empty strings into NA in all character columns (by reference).
normalize_empty_strings <- function(dt) {
  char_cols <- names(dt)[vapply(dt, is.character, logical(1))]
  for (j in char_cols) {
    idx <- which(dt[[j]] == "")
    if (length(idx)) {
      set(dt, i = idx, j = j, value = NA_character_)
    }
  }
  dt
}

# Re-encode strings that are not valid UTF-8 (by reference). FAERS ASCII files
# occasionally carry stray Latin-1 bytes (e.g. 0xAD soft hyphen in
# DRUG19Q3 lot_num), which make later string operations fail with
# "invalid UTF-8" and silently drop the whole table-quarter downstream.
# Invalid strings are read as Latin-1 (every byte maps to a character, so
# nothing is lost); a message reports how many values were repaired.
repair_invalid_utf8 <- function(dt, label = "") {
  char_cols <- names(dt)[vapply(dt, is.character, logical(1))]
  for (j in char_cols) {
    idx <- which(!validUTF8(dt[[j]]))
    if (length(idx)) {
      message(sprintf(
        "  Repaired %d invalid UTF-8 value(s) as Latin-1 | %s | column=%s",
        length(idx), label, j
      ))
      set(dt, i = idx, j = j, value = iconv(dt[[j]][idx], from = "latin1", to = "UTF-8"))
    }
  }
  dt
}

# Cast every column to character (by reference).
convert_all_to_character <- function(dt) {
  for (j in names(dt)) {
    set(dt, j = j, value = as.character(dt[[j]]))
  }
  dt
}

# Merge columns that share a name after renaming: fill gaps in the first from
# the others, then drop the others.
coalesce_duplicate_names <- function(dt) {
  nms <- names(dt)
  dup_targets <- unique(nms[duplicated(nms)])
  
  if (!length(dup_targets)) return(dt)
  
  for (nm in dup_targets) {
    idx <- which(names(dt) == nm)
    target_idx <- idx[1L]
    
    if (length(idx) > 1L) {
      for (j in idx[-1L]) {
        target_vals <- dt[[target_idx]]
        repl_vals <- dt[[j]]
        
        miss <- is.na(target_vals) | target_vals == ""
        if (any(miss)) {
          set(dt, i = which(miss), j = target_idx, value = repl_vals[miss])
        }
      }
      
      keep_idx <- setdiff(seq_along(dt), idx[-1L])
      dt <- dt[, ..keep_idx]
    }
  }
  
  dt
}

# Stop if a TABLE_SPECS entry lists a column in both keep and exclude.
validate_table_specs <- function(specs) {
  for (tbl in names(specs)) {
    spec <- specs[[tbl]]
    
    if (is.null(spec$exclude)) {
      spec$exclude <- character()
      specs[[tbl]] <- spec
    }
    
    overlap <- intersect(spec$keep, spec$exclude)
    if (length(overlap)) {
      stop(
        sprintf(
          "TABLE_SPECS[%s] has columns present in both keep and exclude: %s",
          tbl, paste(overlap, collapse = ", ")
        ),
        call. = FALSE
      )
    }
  }
  
  invisible(TRUE)
}

# Read a DELETED case list (one caseid column, with or without header).
read_deleted_ascii <- function(path) {
  first_line <- readLines(path, n = 1L, warn = FALSE, encoding = "UTF-8")
  first_line_norm <- trimws(tolower(first_line))
  
  has_header <- identical(first_line_norm, "caseid")
  
  dt <- tryCatch(
    {
      data.table::fread(
        file = path,
        sep = "$",
        header = has_header,
        quote = "",
        comment.char = "",
        na.strings = "",
        fill = Inf,
        showProgress = TRUE,
        data.table = TRUE
      )
    },
    finally = {
      try(closeAllConnections(), silent = TRUE)
    }
  )
  
  setDT(dt)
  
  if (has_header) {
    setnames(dt, normalize_names(names(dt)))
  } else {
    if (ncol(dt) != 1L) {
      stop(
        sprintf(
          "DELETE file without header did not read as a single column: %s (ncol=%d)",
          path, ncol(dt)
        ),
        call. = FALSE
      )
    }
    setnames(dt, "caseid")
  }
  
  dt
}

# Append new rows to the schema-warnings log.
append_schema_warnings <- function(warnings_dt, new_rows) {
  if (nrow(warnings_dt) == 0L) return(copy(new_rows))
  rbindlist(list(warnings_dt, new_rows), fill = TRUE, use.names = TRUE)
}

# Add one schema-warning row per column to the log; returns the updated log.
log_schema_warning <- function(warnings_dt, file_path, table_name, quarter,
                               warning_type, column_names, notes = NA_character_) {
  if (!length(column_names)) return(warnings_dt)
  
  new_rows <- data.table(
    timestamp = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    file_path = file_path,
    table_name = table_name,
    quarter = quarter,
    warning_type = warning_type,
    column_name = column_names,
    notes = notes
  )
  
  append_schema_warnings(warnings_dt, new_rows)
}

# Print and warn about columns of a file that would be discarded.
report_discarded_columns <- function(path, table_name, quarter, column_names,
                                     discard_stage,
                                     notes = NA_character_) {
  if (!length(column_names)) return(invisible(NULL))
  
  msg <- sprintf(
    paste0(
      "Discarded column(s) detected | ",
      "table=%s | quarter=%s | stage=%s | file=%s | columns=%s"
    ),
    table_name,
    quarter,
    discard_stage,
    path,
    paste(column_names, collapse = ", ")
  )
  
  message(msg)
  
  if (!is.na(notes) && nzchar(notes)) {
    message("  reason: ", notes)
  }
  
  warning(msg, call. = FALSE)
  invisible(msg)
}

# Stop if discarded columns were found and fail_on_discarded is TRUE.
abort_on_discarded_columns <- function(path, table_name, quarter, column_names,
                                       discard_stage,
                                       fail_on_discarded = FALSE) {
  if (!isTRUE(fail_on_discarded) || !length(column_names)) {
    return(invisible(NULL))
  }
  
  stop(
    sprintf(
      paste0(
        "Stopping because discarded column(s) were detected | ",
        "table=%s | quarter=%s | stage=%s | file=%s | columns=%s"
      ),
      table_name,
      quarter,
      discard_stage,
      path,
      paste(column_names, collapse = ", ")
    ),
    call. = FALSE
  )
}

# ------------------------------- core reader --------------------------------- #

# Read one FAERS ASCII file and harmonize it to the staged schema (rename,
# coalesce, keep columns, add quarter). Unexpected columns are logged; the
# updated logs are returned as attributes of the result.
# Uses script settings: fail_on_discarded_columns, max_profile_chars,
# max_profile_examples.
read_faers_ascii <- function(path, table_name, spec, schema_warnings_dt, column_profiles_dt) {
  if (identical(table_name, "DELETED")) {
    dt <- read_deleted_ascii(path)
  } else {
    dt <- tryCatch(
      {
        data.table::fread(
          file = path,
          sep = "$",
          header = TRUE,
          quote = "",
          comment.char = "",
          na.strings = "",
          fill = Inf,
          showProgress = TRUE,
          data.table = TRUE
        )
      },
      finally = {
        try(closeAllConnections(), silent = TRUE)
      }
    )
    
    setDT(dt)
    setnames(dt, normalize_names(names(dt)))
  }
  
  qtr <- extract_quarter_yyq(path)
  if (is.na(qtr)) {
    stop("Could not extract quarter from path: ", path, call. = FALSE)
  }
  
  # Drop all-missing fread placeholder columns like v1, v2, ...
  artifact_v_cols_raw <- find_all_missing_v_columns(dt)
  
  if (length(artifact_v_cols_raw)) {
    message_ignored_artifact_columns(
      path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = artifact_v_cols_raw,
      stage = "raw_read"
    )
    
    dt <- drop_columns_if_present(dt, artifact_v_cols_raw)
  }
  
  # 1) raw columns that are completely unknown before harmonization
  allowed_raw_names <- unique(c(names(spec$rename), spec$keep, spec$exclude))
  unexpected_raw <- setdiff(names(dt), allowed_raw_names)
  
  if (length(unexpected_raw)) {
    report_discarded_columns(
      path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = unexpected_raw,
      discard_stage = "unexpected_raw_column",
      notes = "Column present in source TXT but not in rename map, keep list, or explicit exclude list."
    )
    
    schema_warnings_dt <- log_schema_warning(
      warnings_dt = schema_warnings_dt,
      file_path = path,
      table_name = table_name,
      quarter = qtr,
      warning_type = "unexpected_raw_column",
      column_names = unexpected_raw,
      notes = "Column present in source TXT but not in rename map, keep list, or explicit exclude list."
    )
    
    new_profiles <- profile_columns(
      dt = dt,
      file_path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = unexpected_raw,
      stage = "unexpected_raw_column",
      max_examples = max_profile_examples,
      max_chars = max_profile_chars
    )
    
    message_column_profiles(new_profiles)
    column_profiles_dt <- append_column_profiles(column_profiles_dt, new_profiles)
    
    abort_on_discarded_columns(
      path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = unexpected_raw,
      discard_stage = "unexpected_raw_column",
      fail_on_discarded = fail_on_discarded_columns
    )
  }
  
  # 2) harmonize names
  src <- intersect(names(spec$rename), names(dt))
  if (length(src)) {
    setnames(dt, old = src, new = unname(spec$rename[src]))
  }
  
  dt <- convert_all_to_character(dt)
  dt <- coalesce_duplicate_names(dt)
  
  # Drop all-missing placeholder columns again in case any remain after harmonization
  artifact_v_cols_harmonized <- find_all_missing_v_columns(dt)
  
  if (length(artifact_v_cols_harmonized)) {
    message_ignored_artifact_columns(
      path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = artifact_v_cols_harmonized,
      stage = "post_harmonization"
    )
    
    dt <- drop_columns_if_present(dt, artifact_v_cols_harmonized)
  }
  
  # 3) after harmonization, every column must be either kept or explicitly excluded
  allowed_after_harmonization <- unique(c(spec$keep, spec$exclude))
  unauthorized_after_harmonization <- setdiff(names(dt), allowed_after_harmonization)
  
  if (length(unauthorized_after_harmonization)) {
    report_discarded_columns(
      path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = unauthorized_after_harmonization,
      discard_stage = "unauthorized_after_harmonization",
      notes = "Column present after rename/coalesce but not included in keep or explicit exclude list."
    )
    
    schema_warnings_dt <- log_schema_warning(
      warnings_dt = schema_warnings_dt,
      file_path = path,
      table_name = table_name,
      quarter = qtr,
      warning_type = "unauthorized_after_harmonization",
      column_names = unauthorized_after_harmonization,
      notes = "Column present after rename/coalesce but not included in keep or explicit exclude list."
    )
    
    new_profiles <- profile_columns(
      dt = dt,
      file_path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = unauthorized_after_harmonization,
      stage = "unauthorized_after_harmonization",
      max_examples = max_profile_examples,
      max_chars = max_profile_chars
    )
    
    message_column_profiles(new_profiles)
    column_profiles_dt <- append_column_profiles(column_profiles_dt, new_profiles)
    
    abort_on_discarded_columns(
      path = path,
      table_name = table_name,
      quarter = qtr,
      column_names = unauthorized_after_harmonization,
      discard_stage = "unauthorized_after_harmonization",
      fail_on_discarded = fail_on_discarded_columns
    )
  }
  
  # 4) report columns intentionally excluded
  intentionally_excluded <- intersect(names(dt), spec$exclude)
  
  if (length(intentionally_excluded)) {
    message(
      sprintf(
        "Intentionally excluded column(s) | table=%s | quarter=%s | file=%s | columns=%s",
        table_name,
        qtr,
        path,
        paste(intentionally_excluded, collapse = ", ")
      )
    )
  }
  
  # 5) keep only staged columns
  keep <- intersect(spec$keep, names(dt))
  dt <- dt[, ..keep]
  
  # 6) add quarter and finalize
  dt[, quarter := qtr]
  dt <- repair_invalid_utf8(dt, label = path)
  dt <- normalize_empty_strings(dt)
  dt <- unique(dt)
  
  attr(dt, "schema_warnings_dt") <- schema_warnings_dt
  attr(dt, "column_profiles_dt") <- column_profiles_dt
  dt
}

# Read all source files of one table-quarter, combine them and write
# data_stage/<TABLE>/<TABLE>_<YYQ#>.parquet (skips existing files, unless
# the quarter is in redo_quarters).
# Uses script settings: parquet_compression, redo_quarters, STAGE_ROOT.
write_stage_table <- function(table_name, quarter, files, spec, schema_warnings_dt, column_profiles_dt) {
  out_dir <- file.path(STAGE_ROOT, table_name)
  dir_create_safe(out_dir)
  
  out_file <- file.path(out_dir, sprintf("%s_%s.parquet", table_name, quarter))
  
  if (file.exists(out_file) && !quarter %in% redo_quarters) {
    message(sprintf("Skipping existing %s %s", table_name, quarter))
    return(list(
      out_file = out_file,
      n_rows = NA_integer_,
      status = "skipped_existing",
      notes = NA_character_,
      schema_warnings_dt = schema_warnings_dt,
      column_profiles_dt = column_profiles_dt
    ))
  }
  
  message(sprintf("Building %s %s from %d file(s)", table_name, quarter, length(files)))
  
  parts <- vector("list", length(files))
  
  for (k in seq_along(files)) {
    p <- files[k]
    message("  reading: ", p)
    
    part <- read_faers_ascii(
      path = p,
      table_name = table_name,
      spec = spec,
      schema_warnings_dt = schema_warnings_dt,
      column_profiles_dt = column_profiles_dt
    )
    
    schema_warnings_dt <- attr(part, "schema_warnings_dt")
    column_profiles_dt <- attr(part, "column_profiles_dt")
    
    attr(part, "schema_warnings_dt") <- NULL
    attr(part, "column_profiles_dt") <- NULL
    
    parts[[k]] <- part
  }
  
  dt <- rbindlist(parts, use.names = TRUE, fill = TRUE)
  dt <- unique(dt)
  
  write_parquet(
    x = dt,
    sink = out_file,
    compression = parquet_compression
  )
  
  n_rows <- nrow(dt)
  
  rm(parts, dt)
  gc()
  
  list(
    out_file = out_file,
    n_rows = n_rows,
    status = "written",
    notes = NA_character_,
    schema_warnings_dt = schema_warnings_dt,
    column_profiles_dt = column_profiles_dt
  )
}

# Stop with a labelled message if the directory is missing.
dir_exists_or_fail <- function(path, label) {
  if (!dir.exists(path)) fail("%s directory not found: %s", label, path)
}

# Stop with a labelled message if the file is missing.
file_exists_or_fail <- function(path, label) {
  if (!file.exists(path)) fail("%s file not found: %s", label, path)
}

# fread that stops on any parsing warning (used by the ingest checks).
strict_fread <- function(file, ..., fail_on_warning = TRUE) {
  warnings_seen <- character()
  
  out <- withCallingHandlers(
    {
      message("Reading: ", file)
      fread(file = file, ...)
    },
    warning = function(w) {
      msg <- conditionMessage(w)
      warnings_seen <<- c(warnings_seen, msg)
      message("\nWARNING while reading: ", file)
      message(msg)
      invokeRestart("muffleWarning")
    }
  )
  
  if (fail_on_warning && length(warnings_seen) > 0L) {
    stop(
      sprintf(
        "Parsing warning detected for file:\n%s\n\nFirst warning:\n%s",
        file, warnings_seen[1]
      ),
      call. = FALSE
    )
  }
  
  out
}

# Number of lines in a text file.
count_file_lines <- function(path) {
  length(readLines(path, warn = FALSE, encoding = "UTF-8"))
}

# Pick up to 5 source files for spot checks: earliest, latest, and one per key
# table.
choose_representative_files <- function(inv) {
  inv2 <- copy(inv[include_for_stage == TRUE])
  setorder(inv2, quarter, table_name, file_name)
  
  picks <- character()
  
  add_pick <- function(x) {
    for (p in x) {
      if (!is.na(p) && nzchar(p) && !(p %in% picks)) {
        picks <<- c(picks, p)
      }
    }
  }
  
  # earliest and latest recognized files
  if (nrow(inv2) > 0L) {
    add_pick(inv2$path[1L])
    add_pick(inv2$path[nrow(inv2)])
  }
  
  # target some load-bearing tables if present
  for (tbl in c("DEMO", "DRUG", "REAC", "THER", "INDI")) {
    cand <- inv2[table_name == tbl, path]
    if (length(cand)) add_pick(cand[1L])
  }
  
  # fill up to 5 if needed
  if (length(picks) < 5L) {
    for (p in inv2$path) {
      if (!(p %in% picks)) picks <- c(picks, p)
      if (length(picks) >= 5L) break
    }
  }
  
  unique(picks)[seq_len(min(5L, length(unique(picks))))]
}

# Columns a staged file should have, derived from the source header via
# TABLE_SPECS (plus quarter).
read_header_only_expected_cols <- function(path, table_name, spec) {
  # DELETED is special: schema is always caseid + quarter
  if (identical(table_name, "DELETED")) {
    return(c("caseid", "quarter"))
  }
  
  hdr <- strict_fread(
    file = path,
    sep = "$",
    header = TRUE,
    quote = "",
    comment.char = "",
    na.strings = "",
    fill = TRUE,
    nrows = 0L,
    showProgress = FALSE,
    data.table = TRUE
  )
  
  setDT(hdr)
  setnames(hdr, normalize_names(names(hdr)))
  
  src <- intersect(names(spec$rename), names(hdr))
  if (length(src)) {
    setnames(hdr, old = src, new = unname(spec$rename[src]))
  }
  
  hdr <- convert_all_to_character(hdr)
  hdr <- coalesce_duplicate_names(hdr)
  
  keep <- intersect(spec$keep, names(hdr))
  c(keep, "quarter")
}

# Independent re-implementation of the staging read, used to verify staged
# parquet content.
read_faers_ascii_check <- function(path, table_name, spec) {
  if (identical(table_name, "DELETED")) {
    first_line <- readLines(path, n = 1L, warn = FALSE, encoding = "UTF-8")
    first_line_norm <- trimws(tolower(first_line))
    has_header <- identical(first_line_norm, "caseid")
    
    dt <- strict_fread(
      file = path,
      sep = "$",
      header = has_header,
      quote = "",
      comment.char = "",
      na.strings = "",
      fill = TRUE,
      showProgress = FALSE,
      data.table = TRUE
    )
    
    setDT(dt)
    
    if (has_header) {
      setnames(dt, normalize_names(names(dt)))
    } else {
      if (ncol(dt) != 1L) {
        fail(
          "DELETED file without header did not read as a single column: %s (ncol=%d)",
          path, ncol(dt)
        )
      }
      setnames(dt, "caseid")
    }
    
  } else {
    dt <- strict_fread(
      file = path,
      sep = "$",
      header = TRUE,
      quote = "",
      comment.char = "",
      na.strings = "",
      fill = TRUE,
      showProgress = FALSE,
      data.table = TRUE
    )
    
    setDT(dt)
    setnames(dt, normalize_names(names(dt)))
  }
  
  src <- intersect(names(spec$rename), names(dt))
  if (length(src)) {
    setnames(dt, old = src, new = unname(spec$rename[src]))
  }
  
  dt <- convert_all_to_character(dt)
  dt <- coalesce_duplicate_names(dt)
  
  keep <- intersect(spec$keep, names(dt))
  
  if (identical(table_name, "DELETED") && !identical(keep, "caseid")) {
    fail(
      "DELETED ingest did not resolve to caseid column for file: %s | names seen: %s",
      path, paste(names(dt), collapse = ", ")
    )
  }
  
  dt <- dt[, ..keep]
  
  qtr <- extract_quarter_yyq(path)
  if (is.na(qtr)) {
    fail("Could not extract quarter from path during validation: %s", path)
  }
  
  dt[, quarter := qtr]
  dt <- repair_invalid_utf8(dt, label = path)
  dt <- normalize_empty_strings(dt)
  dt <- unique(dt)
}

# Stop if two tables differ in column names or in (sorted) content.
assert_identical_dt <- function(x, y, msg_prefix) {
  # compare as character-friendly ordered tables with identical names
  if (!identical(names(x), names(y))) {
    fail("%s: column names differ.", msg_prefix)
  }
  
  x2 <- copy(x)
  y2 <- copy(y)
  
  setcolorder(x2, names(x))
  setcolorder(y2, names(y))
  
  setkeyv(x2, names(x2))
  setkeyv(y2, names(y2))
  
  if (!identical(x2, y2)) {
    fail("%s: data content differs.", msg_prefix)
  }
}
