suppressPackageStartupMessages({
  library(data.table)
})

# ------------------------------------------------------------------------------
# Shared utilities, sourced by every pipeline script before its own
# helpers/<script>_helpers.R file.
# ------------------------------------------------------------------------------

# ------------------------------- files & checks ------------------------------ #

# Create a directory (and parents) if missing; no warning if it exists.
dir_create_safe <- function(path) {
  dir.create(path, recursive = TRUE, showWarnings = FALSE)
  invisible(path)
}

# Stop with a sprintf-formatted message (used by the stage checks).
fail <- function(...) {
  stop(sprintf(...), call. = FALSE)
}

# Print a sprintf-formatted "check passed" message.
pass <- function(...) {
  message(sprintf(...))
}

# Stop if any of `cols` is missing from `dt`; `context` names it in the error.
assert_has_cols <- function(dt, cols, context = "object") {
  missing_cols <- setdiff(cols, names(dt))
  if (length(missing_cols)) {
    stop(
      sprintf(
        "%s is missing required columns: %s",
        context,
        paste(missing_cols, collapse = ", ")
      ),
      call. = FALSE
    )
  }
  invisible(TRUE)
}

# Read a parquet file as a data.table, optionally only the columns in `cols`.
read_parquet_dt <- function(path, cols = NULL) {
  if (is.null(cols)) {
    dt <- as.data.table(arrow::read_parquet(path))
  } else {
    dt <- as.data.table(arrow::read_parquet(path, col_select = arrow::all_of(cols)))
  }
  setDT(dt)
  dt
}

# Load one consolidated table, <dir_path>/<TABLE>.parquet or .rds, optionally
# only the columns in col_select. format: "auto" (parquet if it exists, else
# RDS), "parquet" or "rds". NULL if the file does not exist.
load_table_file <- function(dir_path, tbl_name, format = "auto", col_select = NULL) {
  tbl_upper <- toupper(tbl_name)
  parquet_path <- file.path(dir_path, sprintf("%s.parquet", tbl_upper))
  rds_path <- file.path(dir_path, sprintf("%s.rds", tbl_upper))

  if (format == "parquet" || (format == "auto" && file.exists(parquet_path))) {
    if (!file.exists(parquet_path)) {
      return(NULL)
    }
    if (is.null(col_select)) {
      return(as.data.table(arrow::read_parquet(parquet_path)))
    }
    return(as.data.table(arrow::read_parquet(parquet_path, col_select = arrow::all_of(col_select))))
  }

  if (!file.exists(rds_path)) {
    return(NULL)
  }
  x <- readRDS(rds_path)
  if (!is.data.table(x)) setDT(x)
  if (!is.null(col_select)) {
    cols <- intersect(col_select, names(x))
    x <- x[, ..cols]
  }
  x
}

# Write a table as one <TABLE>_<YYQ#>.parquet file per quarter in out_dir.
# Existing files are kept unless overwrite. Returns one manifest row per
# quarter (columns of MASTER_MANIFEST_SPEC).
write_quarter_partitions <- function(dt, out_dir, tbl_name, overwrite = FALSE,
                                     compression = "zstd") {
  assert_has_cols(dt, "quarter", paste0(tbl_name, " partition input"))
  dir_create_safe(out_dir)

  quarter_norm <- normalize_text(dt$quarter)
  qtrs <- sort(unique(quarter_norm[!is.na(quarter_norm)]))

  if (!length(qtrs)) {
    stop("No valid quarter values found while writing ", tbl_name, call. = FALSE)
  }

  rows_out <- vector("list", length(qtrs))

  for (i in seq_along(qtrs)) {
    qtr_id <- qtrs[i]
    chunk <- dt[quarter_norm == qtr_id]
    out_file <- file.path(out_dir, sprintf("%s_%s.parquet", toupper(tbl_name), toupper(qtr_id)))
    skip <- file.exists(out_file) && !overwrite

    if (!skip) {
      if (file.exists(out_file)) unlink(out_file, force = TRUE)
      arrow::write_parquet(chunk, out_file, compression = compression)
    }

    rows_out[[i]] <- data.table(
      output_table = toupper(tbl_name),
      quarter      = qtr_id,
      out_file     = out_file,
      source_rows  = nrow(chunk),
      written_rows = if (skip) NA_integer_ else nrow(chunk),
      status       = if (skip) "skipped_existing" else "written",
      timestamp    = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      notes        = if (skip) "existing output preserved" else NA_character_
    )
  }

  rbindlist(rows_out, fill = TRUE)
}

# Split "<TABLE>_<YYQ#>.parquet" into list(ok, table_name, quarter).
parse_file_name <- function(file_name) {
  m <- regexec("^(.+)_([0-9]{2}Q[1-4])\\.parquet$", file_name, perl = TRUE)
  parts <- regmatches(file_name, m)[[1]]

  if (length(parts) != 3L) {
    return(list(ok = FALSE, table_name = NA_character_, quarter = NA_character_))
  }

  list(
    ok = TRUE,
    table_name = toupper(parts[2]),
    quarter = toupper(parts[3])
  )
}

# Index the <TABLE>_<YYQ#>.parquet files under root_dir (path, file_name,
# table_name, quarter), oldest quarter first. Stops on parquet files named
# otherwise. tbl_name keeps one table; recursive also searches subfolders.
# Stops if no file is found, unless allow_empty.
list_quarter_files <- function(root_dir, tbl_name = NULL, recursive = TRUE,
                               allow_empty = FALSE) {
  files <- list.files(
    path = root_dir,
    pattern = "\\.parquet$",
    recursive = recursive,
    full.names = TRUE
  )

  parsed <- lapply(basename(files), parse_file_name)
  ok <- vapply(parsed, `[[`, logical(1), "ok")

  if (!all(ok)) {
    stop(
      "Found parquet files with unexpected names in ", root_dir,
      ". Expected <TABLE>_<YYQ#>.parquet. Bad files: ",
      paste(basename(files)[!ok], collapse = ", "),
      call. = FALSE
    )
  }

  dt <- data.table(
    path       = files,
    file_name  = basename(files),
    table_name = vapply(parsed, `[[`, character(1), "table_name"),
    quarter    = vapply(parsed, `[[`, character(1), "quarter")
  )

  if (!is.null(tbl_name)) dt <- dt[table_name == toupper(tbl_name)]

  if (nrow(dt) == 0L && !allow_empty) {
    stop(
      "No parquet files found under: ", root_dir,
      if (!is.null(tbl_name)) paste0(" for table ", tbl_name),
      call. = FALSE
    )
  }

  dt[, qrank := quarter_rank(quarter)]
  setorder(dt, qrank, table_name, file_name)
  dt[, qrank := NULL]
  dt[]
}

# ------------------------------- text & values ------------------------------- #

# Trim and lower-case column names.
normalize_names <- function(x) {
  x <- trimws(x)
  tolower(x)
}

# Coerce to character, trim, and turn empty strings into NA.
normalize_text <- function(x) {
  x <- as.character(x)
  x <- trimws(x)
  x[x == ""] <- NA_character_
  x
}

# normalize_text() plus lower case and single spaces (for dictionary matching).
# Look-alike characters that "\\s" and "'" do not catch are unified first:
# non-breaking/figure/narrow spaces become a plain space and curly or modifier
# apostrophes become "'". Otherwise e.g. "anorectal<U+00A0>ulcer" or
# "dupuytren<U+2019>s contracture" look right but never match MedDRA.
# Input must be valid UTF-8 (02 repairs FAERS text; trimws() fails otherwise).
normalize_term <- function(x) {
  x <- normalize_text(x)
  x <- gsub("[\u00a0\u2007\u202f]", " ", x, perl = TRUE)
  x <- gsub("[\u2018\u2019\u02bc]", "'", x, perl = TRUE)
  x <- tolower(x)
  x <- gsub("\\s+", " ", x)
  trimws(x)
}

# normalize_term() for dictionary columns, where the literal "NA" written in
# the manual-fix CSVs means missing (read_delim_auto keeps it as a string).
normalize_dict_term <- function(x) {
  x <- normalize_term(x)
  x[x %in% "na"] <- NA_character_
  x
}

# Substance given by 04 to drugs whose name the dictionary does not translate.
UNTRANSLATED_DRUG <- "drug translation not found"

# Substances that do not say which drug was taken. They are kept in the data, but
# 05 does not compare them when it looks for duplicates.
UNINFORMATIVE_DRUGS <- c(UNTRANSLATED_DRUG, "unspecified")

# Unique non-missing values as normalized character.
safe_unique_char <- function(x) {
  unique(normalize_text(x[!is.na(x)]))
}

# Sortable integer for a 'YYQn' quarter (e.g. 18Q1 -> 20181); -1 if invalid.
quarter_rank <- function(qtr) {
  qtr <- toupper(normalize_text(qtr))
  out <- rep(-1L, length(qtr))

  ok <- !is.na(qtr) & grepl("^[0-9]{2}Q[1-4]$", qtr)
  if (any(ok)) {
    yy <- as.integer(substr(qtr[ok], 1, 2))
    qq <- as.integer(substr(qtr[ok], 4, 4))

    # Handles historic 2-digit years more safely than lexicographic ordering.
    yyyy <- ifelse(yy >= 60L, 1900L + yy, 2000L + yy)
    out[ok] <- yyyy * 10L + qq
  }

  out
}

# --------------------------- column type conversion -------------------------- #
# Each converts one column of `dt` in place (by reference) if it exists.

# Convert a column to an (unordered) factor.
convert_col_to_factor <- function(dt, col) {
  if (col %in% names(dt)) dt[, (col) := factor(as.character(dt[[col]]))]
}

# Convert a column to integer; unparseable values become NA.
convert_col_to_int <- function(dt, col) {
  if (col %in% names(dt)) {
    dt[, (col) := suppressWarnings(as.integer(as.character(dt[[col]])))]
  }
}

# Convert a column to numeric; unparseable values become NA.
convert_col_to_num <- function(dt, col) {
  if (col %in% names(dt)) {
    dt[, (col) := suppressWarnings(as.numeric(as.character(dt[[col]])))]
  }
}

# ------------------------------- dictionaries -------------------------------- #

# MedDRA PTs in dictionary order (used as ordered-factor levels for pt/indi_pt).
# Returns NULL if the file does not exist; stops if it has no 'pt' column.
load_meddra_pt_levels <- function(path) {
  if (!file.exists(path)) {
    return(NULL)
  }
  assert_dictionary_as_recorded(path)
  # sep auto-detected: older exports used ";", the Athena export uses ",".
  meddra <- fread(path,
    sep = "auto", na.strings = c("", "NA"), header = TRUE,
    encoding = "UTF-8"
  )
  setnames(meddra, tolower(trimws(names(meddra))))
  assert_has_cols(meddra, "pt", "MedDRA dictionary")
  # Normalize exactly like 03 (build_pt_dictionary), so that the levels match
  # the standardized PT values whatever the case/spacing of the export.
  lvls <- unique(normalize_term(meddra$pt))
  lvls[!is.na(lvls) & lvls != "null"]
}

# Ordered factor of PT values in MedDRA order. Values that are not MedDRA PTs
# (terms 03 could not resolve) are kept as extra levels after the MedDRA ones,
# sorted alphabetically, instead of silently becoming NA. With levels = NULL
# all values are sorted alphabetically.
pt_factor <- function(x, levels, label = "PT") {
  x <- as.character(x)
  extra <- sort(setdiff(unique(x[!is.na(x)]), levels))
  if (length(levels) && length(extra)) {
    message(sprintf(
      "  %s: %d value(s) not in MedDRA kept as extra levels (%d rows), e.g. %s",
      label, length(extra), sum(x %chin% extra), paste(head(extra, 3), collapse = "; ")
    ))
  }
  factor(x, levels = c(levels, extra), ordered = TRUE)
}

# ---------------------------- dictionary versions ---------------------------- #

# Path relative to CODE_DIR or DATA_DIR ("external/..."), as written in
# DICT_VERSIONS_CSV.
dict_rel_path <- function(path) {
  for (prefix in paste0(c(CODE_DIR, DATA_DIR), "/")) {
    path <- ifelse(startsWith(path, prefix), substring(path, nchar(prefix) + 1L), path)
  }
  sub("^\\./", "", path)
}

# sha256 checksum of each file.
file_sha256 <- function(paths) {
  vapply(paths, function(p) {
    con <- file(p, open = "rb")
    on.exit(close(con))
    as.character(openssl::sha256(con))
  }, character(1), USE.NAMES = FALSE)
}

# Current git commit of the package and whether tracked files of the pipeline
# (CODE_DIR) have uncommitted changes (NA when git is unavailable).
pipeline_git_state <- function() {
  git <- function(...) {
    tryCatch(
      suppressWarnings(system2("git", c("-C", CODE_DIR, ...), stdout = TRUE, stderr = FALSE)),
      error = function(e) character()
    )
  }
  commit <- git("rev-parse", "HEAD")
  commit <- if (length(commit) == 1L && nzchar(commit)) commit else NA_character_
  dirty <- if (is.na(commit)) NA else length(git("status", "--porcelain", "--untracked-files=no", "--", ".")) > 0L
  list(commit = commit, dirty = dirty)
}

# Record which dictionary files a run used: version information from
# versions_csv plus checksum, size and modification time of each file, and the
# pipeline git state. Writes out_csv and returns it as a data.table.
# Stops if a used file is not listed in versions_csv; warns when a version is
# blank, and when a file changed since the previous record while its version
# stayed the same (version "git" is exempt: the commit identifies it).
record_dictionary_versions <- function(paths, versions_csv = DICT_VERSIONS_CSV,
                                       out_csv = DICT_USED_CSV) {
  missing_files <- c(versions_csv, paths)[!file.exists(c(versions_csv, paths))]
  if (length(missing_files)) fail("File(s) not found: %s", paste(missing_files, collapse = ", "))

  versions <- fread(versions_csv,
    sep = ";", colClasses = "character",
    na.strings = "", header = TRUE
  )
  setnames(versions, normalize_names(names(versions)))
  assert_has_cols(
    versions, c("dictionary", "file", "version", "release_date", "source", "notes"),
    versions_csv
  )
  versions[, file := dict_rel_path(file)]

  rel <- dict_rel_path(paths)
  unlisted <- setdiff(rel, versions$file)
  if (length(unlisted)) {
    fail(
      "Dictionary file(s) used but not listed in %s: %s",
      versions_csv, paste(unlisted, collapse = ", ")
    )
  }

  rec <- versions[match(rel, file)]
  info <- file.info(paths)
  git_state <- pipeline_git_state()
  rec[, `:=`(
    sha256          = file_sha256(paths),
    size_bytes      = info$size,
    file_modified   = format(info$mtime, "%Y-%m-%d %H:%M:%S"),
    pipeline_commit = git_state$commit,
    pipeline_dirty  = git_state$dirty,
    recorded_at     = format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  )]

  blank <- rec[is.na(version) | !nzchar(trimws(version)), file]
  if (length(blank)) {
    warning(sprintf(
      "No version filled in %s for: %s", versions_csv,
      paste(blank, collapse = ", ")
    ), call. = FALSE)
  }

  if (file.exists(out_csv)) {
    prev <- fread(out_csv, colClasses = "character", na.strings = "")
    cmp <- merge(rec[, .(file, version, sha256)], prev[, .(file, version, sha256)],
      by = "file", suffixes = c("", "_prev")
    )
    changed <- cmp[sha256 != sha256_prev & version %chin% version_prev &
      !version %chin% "git", file]
    if (length(changed)) {
      warning(sprintf(
        "Dictionary file(s) changed since the last run but kept the same version in %s: %s",
        versions_csv, paste(changed, collapse = ", ")
      ), call. = FALSE)
    }
  }

  dir_create_safe(dirname(out_csv))
  fwrite(rec, out_csv)
  message(sprintf("Dictionary versions recorded: %s", out_csv))
  rec[]
}

# Stop if `path` is in the run record but its checksum no longer matches, i.e.
# a later step would use a different dictionary than 03 standardized with.
assert_dictionary_as_recorded <- function(path, record_csv = DICT_USED_CSV) {
  if (!file.exists(record_csv)) {
    warning(sprintf(
      "No dictionary record at %s (run 03 to create it); cannot verify %s.",
      record_csv, path
    ), call. = FALSE)
    return(invisible(FALSE))
  }
  rec <- fread(record_csv, colClasses = "character", na.strings = "")
  row <- rec[file == dict_rel_path(path)]
  if (!nrow(row)) {
    return(invisible(FALSE))
  }
  if (!identical(row$sha256[1], file_sha256(path))) {
    fail(
      "%s differs from the file 03 standardized with (see %s). Rerun 03 or restore the file.",
      path, record_csv
    )
  }
  invisible(TRUE)
}

# Copy the dictionary record next to a release's outputs.
copy_dictionary_record <- function(out_dir, record_csv = DICT_USED_CSV) {
  if (!file.exists(record_csv)) {
    warning(sprintf(
      "No dictionary record at %s; release will lack dictionary versions.",
      record_csv
    ), call. = FALSE)
    return(invisible(NULL))
  }
  dest <- file.path(out_dir, "dictionary_versions.csv")
  file.copy(record_csv, dest, overwrite = TRUE)
  message(sprintf("Dictionary versions copied to: %s", dest))
  invisible(dest)
}

# ------------------------------- manifests & logs ---------------------------- #
# Every step keeps CSV manifests/logs so runs can be resumed and audited. Their
# columns, types and key are declared once below, and read/updated with the
# generic load_manifest() / upsert_manifest().

# Build a CSV schema: `types` is a named vector column = type ("character",
# "integer", "numeric", "logical"); `key` identifies a row for upserts.
csv_spec <- function(types, key = character()) {
  list(cols = names(types), types = types, key = key)
}

# 01 download: one row per FDA zip file.
DOWNLOAD_MANIFEST_SPEC <- csv_spec(
  c(
    quarter_id = "character", zip_name = "character", url = "character",
    zip_path = "character", extract_dir = "character",
    downloaded = "logical", extracted = "logical", # action happened this run
    download_ok = "logical", extract_ok = "logical", # end state is OK
    download_time = "character", extract_time = "character",
    last_checked_time = "character", zip_bytes = "numeric",
    unzip_ok = "logical", # alias of extract_ok
    notes = "character"
  ),
  key = c("quarter_id", "zip_name", "url")
)

# 02 ingest: one row per staged table-quarter.
INGEST_MANIFEST_SPEC <- csv_spec(
  c(
    table_name = "character", quarter = "character", out_file = "character",
    n_source = "integer", n_rows = "integer", status = "character",
    timestamp = "character", notes = "character"
  ),
  key = c("table_name", "quarter", "out_file")
)

# 02 ingest log: unexpected/unauthorized columns found in source files.
SCHEMA_WARNINGS_SPEC <- csv_spec(
  c(
    timestamp = "character", file_path = "character", table_name = "character",
    quarter = "character", warning_type = "character", column_name = "character",
    notes = "character"
  )
)

# 02 ingest log: profiles (counts, example values) of those columns.
COLUMN_PROFILES_SPEC <- csv_spec(
  c(
    timestamp = "character", file_path = "character", table_name = "character",
    quarter = "character", stage = "character", column_name = "character",
    n_non_missing = "integer", n_unique_non_missing = "integer",
    example_values = "character"
  )
)

# 03 standardize: one row per cleaned table-quarter.
STANDARDIZE_MANIFEST_SPEC <- csv_spec(
  c(
    output_table = "character", quarter = "character", out_file = "character",
    n_rows = "integer", status = "character", timestamp = "character",
    notes = "character"
  ),
  key = c("output_table", "quarter", "out_file")
)

# 04 finalize and 05 dedup: one row per data_master table-quarter.
MASTER_MANIFEST_SPEC <- csv_spec(
  c(
    output_table = "character", quarter = "character", out_file = "character",
    source_rows = "integer", written_rows = "integer", status = "character",
    timestamp = "character", notes = "character"
  ),
  key = c("output_table", "quarter")
)

# 06 merge quarters: one row per consolidated output file.
CONSOLIDATE_MANIFEST_SPEC <- csv_spec(
  c(
    output_table = "character", format = "character", out_file = "character",
    source_files = "integer", source_rows = "integer", written_rows = "integer",
    status = "character", timestamp = "character", notes = "character"
  ),
  key = "out_file"
)

# Give a table exactly the columns (order and types) of `spec`.
coerce_manifest_types <- function(dt, spec) {
  dt <- as.data.table(copy(dt))

  # add missing columns (set() keeps an empty table at 0 rows; `:= NA` would
  # add a blank row to a table without columns)
  for (nm in spec$cols) {
    if (!nm %in% names(dt)) {
      set(dt, j = nm, value = rep(NA, nrow(dt)))
    }
  }

  # keep only expected columns, in expected order
  dt <- dt[, spec$cols, with = FALSE]

  # force stable types with set()
  for (nm in names(spec$types)) {
    target_type <- spec$types[[nm]]
    val <- dt[[nm]]

    if (target_type == "character") {
      val <- as.character(val)
    } else if (target_type == "integer") {
      val <- as.integer(val)
    } else if (target_type == "logical") {
      val <- as.logical(val)
    } else if (target_type == "numeric") {
      val <- as.numeric(val)
    } else {
      stop("Unsupported target type: ", target_type, call. = FALSE)
    }

    set(dt, j = nm, value = val)
  }

  dt[]
}

# Manifests and logs store paths relative to DATA_DIR ("./data_stage/..."), so
# they stay valid when the data folder moves and hold no personal paths. In R
# the same columns hold full paths.
PATH_COLS <- c("out_file", "zip_path", "extract_dir", "path", "file_path")

expand_data_paths <- function(dt) {
  dt <- copy(as.data.table(dt))
  for (col in intersect(PATH_COLS, names(dt))) {
    x <- as.character(dt[[col]])
    set(dt, j = col, value = ifelse(startsWith(x, "./"), paste0(DATA_DIR, substring(x, 2L)), x))
  }
  dt[]
}

shorten_data_paths <- function(dt) {
  dt <- copy(as.data.table(dt))
  prefix <- paste0(DATA_DIR, "/")
  for (col in intersect(PATH_COLS, names(dt))) {
    x <- as.character(dt[[col]])
    set(dt, j = col, value = ifelse(startsWith(x, prefix), paste0("./", substring(x, nchar(prefix) + 1L)), x))
  }
  dt[]
}

# Read a manifest/log CSV with the columns and types of `spec`; an empty table
# with those columns if the file does not exist yet.
load_manifest <- function(path, spec) {
  if (!file.exists(path)) {
    return(coerce_manifest_types(data.table(), spec))
  }

  dt <- fread(path, na.strings = c("", "NA"))
  expand_data_paths(coerce_manifest_types(dt, spec))
}

# Update the manifest rows whose spec$key matches a row of `rows` (in place)
# and append the others.
upsert_manifest <- function(manifest, rows, spec) {
  manifest <- coerce_manifest_types(manifest, spec)
  rows <- coerce_manifest_types(rows, spec)

  if (nrow(rows) == 0L) {
    return(manifest)
  }
  if (nrow(manifest) == 0L) {
    return(rows)
  }

  row_key <- function(dt) do.call(paste, c(dt[, spec$key, with = FALSE], sep = "\r"))
  idx <- match(row_key(rows), row_key(manifest))
  hit <- which(!is.na(idx))

  for (nm in spec$cols) {
    set(manifest, i = idx[hit], j = nm, value = rows[[nm]][hit])
  }

  rbindlist(list(manifest, rows[is.na(idx)]), use.names = TRUE)
}

# Write a manifest/log table to CSV.
save_manifest <- function(dt, path) {
  fwrite(shorten_data_paths(dt), path)
}

# Write a step-counts table to CSV.
write_counts <- function(count_dt, path) {
  fwrite(count_dt, path)
}
