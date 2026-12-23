# ------------------------------------------------------------------------------
# Helpers for 06b_legacy_tables.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions
# that read settings (paths, overwrite flags, ...) defined in the script or in
# helpers/config.R say so; those must be defined before the function is called.
# ------------------------------------------------------------------------------

# Save a table as data_legacy/<YYQ#>/<TABLE>.rds and/or .parquet, depending on
# legacy_format. Each file is skipped if it exists, unless overwrite_results.
# Uses script settings: compress_legacy, LEGACY_DIR, legacy_format,
# overwrite_results, parquet_compression.
save_legacy <- function(dt, tbl_name) {
  formats   <- if (legacy_format == "both") c("rds", "parquet") else legacy_format
  out_files <- file.path(LEGACY_DIR, sprintf("%s.%s", toupper(tbl_name), formats))

  for (i in seq_along(formats)) {
    out_file <- out_files[i]

    if (file.exists(out_file) && !overwrite_results) {
      message(sprintf("Skipping existing %s", basename(out_file)))
      next
    }

    if (formats[i] == "rds") {
      saveRDS(dt, out_file, compress = compress_legacy)
    } else {
      write_parquet(dt, out_file, compression = parquet_compression)
    }
    message(sprintf(
      "Written: %-18s  %s rows",
      basename(out_file),
      format(nrow(dt), big.mark = ",")
    ))
  }
  invisible(out_files)
}

# Keep only the listed columns that exist in the table.
keep_cols <- function(dt, cols) {
  present <- intersect(cols, names(dt))
  dt[, ..present]
}
