# ------------------------------------------------------------------------------
# Script: 06_merge_quarters.R
# Purpose:
#   Consolidate quarter-partitioned master parquet tables into one file per table.
#   Supports RDS, parquet, or both output formats, controlled by output_format.
#
# Inputs:
#   - data_master/<TABLE>/<TABLE>_<YYQ#>.parquet
#
# Outputs (depending on output_format):
#   - data_rds/<TABLE>.rds              (output_format "rds" or "both")
#   - data_rds/<TABLE>.parquet          (output_format "parquet" or "both")
#   - data_rds/faers_master_db_index.rds
#   - data_rds/consolidate_manifest.csv
#   - data_rds/consolidate_counts.csv
#   - data_rds/dictionary_versions.csv  (copied from data_clean, written by 03)
#
# Notes:
#   - This script avoids building one giant in-memory database object.
#   - When output_format includes "rds", tables are materialised into R for type
#     restoration before saving; parquet output uses the Arrow path (no R heap).
#   - Tables in parquet_tables are never materialised into R; they are always
#     written as parquet regardless of output_format, and never as RDS.
#   - saveRDS(..., compress = FALSE) is the default to reduce memory pressure.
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
source(file.path(HELPERS_DIR, "06_merge_quarters_helpers.R"))

MANIFEST_CSV <- file.path(RDS_ROOT, "consolidate_manifest.csv")
COUNTS_CSV   <- file.path(RDS_ROOT, "consolidate_counts.csv")
DB_INDEX_RDS <- file.path(RDS_ROOT, "faers_master_db_index.rds")

# RDS-specific: strongly recommended FALSE for very large tables
compress_rds <- FALSE

# Optional lightweight DB index (always written as RDS; metadata only)
save_database_index <- TRUE

# Expected tables from the canonical master layer
TABLES <- c(
  "DEMO",
  "DELETED",
  "DRUG",
  "DRUG_INFO",
  "REAC",
  "INDI",
  "OUTC",
  "THER",
  "RPSR"
)

include_all_detected_tables <- TRUE

# Type restoration applied before RDS save; parquet preserves types natively
# so restore_ordered_factors has no effect when output_format is "parquet".
restore_ordered_factors <- TRUE

# Sorting can be expensive on very large tables. Keep FALSE unless needed.
sort_tables_before_save <- FALSE

# More expensive relational check; off by default for low-memory runs.
check_drug_druginfo_key_set <- FALSE

# Tables too large to materialise in R's heap. These are always written as
# parquet regardless of output_format, and are never written as RDS.
parquet_tables <- c("DRUG_INFO")

wants_rds     <- output_format %in% c("rds",  "both")
wants_parquet <- output_format %in% c("parquet", "both")

# ------------------------------- main ---------------------------------------- #

dir_create_safe(RDS_ROOT)

manifest    <- load_manifest(MANIFEST_CSV, CONSOLIDATE_MANIFEST_SPEC)
counts_list <- list()

tables <- resolve_tables()
if (!length(tables)) {
  stop("No table directories found under: ", MASTER_ROOT, call. = FALSE)
}

meddra_levels <- load_meddra_pt_levels(MEDDRA_CSV)

demo_primaryids  <- NULL
table_primaryids <- list()
drug_keys        <- NULL
drug_info_keys   <- NULL

for (tbl_name in tables) {
  message("Consolidating ", tbl_name, "...")

  # Use Arrow-only path when RDS output is not needed, or when the table is
  # too large to materialise. Arrow-only means parquet is always written.
  use_arrow_only <- !wants_rds || tbl_name %in% parquet_tables

  if (use_arrow_only && wants_rds && tbl_name %in% parquet_tables) {
    message(sprintf(
      "Note: %s is in parquet_tables and cannot be written as RDS; writing parquet only.",
      tbl_name
    ))
  }

  if (use_arrow_only) {
    obj <- read_partitioned_arrow(tbl_name)
    if (is.null(obj$data)) {
      message(sprintf("  No quarter files found for %s, skipping.", tbl_name))
      next
    }

    arrow_tbl <- obj$data
    col_names <- arrow_tbl$schema$names

    counts_list[[length(counts_list) + 1L]] <- data.table(
      step   = c(
        paste0(tbl_name, "_source_files"), paste0(tbl_name, "_source_rows"),
        paste0(tbl_name, "_final_rows"),   paste0(tbl_name, "_final_cols")
      ),
      n_rows = c(
        obj$source_files, obj$source_rows,
        as.integer(arrow_tbl$num_rows), as.integer(arrow_tbl$num_columns)
      )
    )

    if ("primaryid" %in% col_names) {
      pids <- unique(as.character(as.vector(arrow_tbl[["primaryid"]])))
      pids <- pids[!is.na(pids)]
      table_primaryids[[tbl_name]] <- pids
      counts_list[[length(counts_list) + 1L]] <- data.table(
        step = paste0(tbl_name, "_unique_primaryids"), n_rows = length(pids)
      )
    }

    if (check_drug_druginfo_key_set &&
        all(c("primaryid", "drug_seq") %in% col_names)) {
      drug_info_keys <- unique(data.table(
        primaryid = as.character(as.vector(arrow_tbl[["primaryid"]])),
        drug_seq  = as.character(as.vector(arrow_tbl[["drug_seq"]]))
      ))
    }

    res_list <- list(save_table_parquet(arrow_tbl, tbl_name))
    rm(arrow_tbl)

  } else {
    # R path: materialise into data.table for type restoration, then write
    # RDS and/or parquet from the in-memory table.
    obj <- read_partitioned_table(tbl_name, meddra_levels = meddra_levels)
    if (is.null(obj$data)) {
      message(sprintf("  No quarter files found for %s, skipping.", tbl_name))
      next
    }

    dt <- obj$data

    counts_list[[length(counts_list) + 1L]] <- data.table(
      step   = c(
        paste0(tbl_name, "_source_files"), paste0(tbl_name, "_source_rows"),
        paste0(tbl_name, "_final_rows"),   paste0(tbl_name, "_final_cols")
      ),
      n_rows = c(obj$source_files, obj$source_rows, nrow(dt), ncol(dt))
    )

    if ("primaryid" %in% names(dt)) {
      pids <- safe_unique_char(dt$primaryid)
      table_primaryids[[tbl_name]] <- pids
      counts_list[[length(counts_list) + 1L]] <- data.table(
        step = paste0(tbl_name, "_unique_primaryids"), n_rows = length(pids)
      )

      if (tbl_name == "DEMO") {
        demo_primaryids <- pids
        if (uniqueN(dt$primaryid) != nrow(dt)) {
          stop("DEMO is not unique by primaryid", call. = FALSE)
        }
        counts_list[[length(counts_list) + 1L]] <- data.table(
          step = "DEMO_primaryid_unique_check", n_rows = 1L
        )
      }
    }

    if (check_drug_druginfo_key_set && tbl_name %in% c("DRUG", "DRUG_INFO")) {
      if (all(c("primaryid", "drug_seq") %in% names(dt))) {
        key_dt <- unique(dt[, .(
          primaryid = as.character(primaryid),
          drug_seq  = as.character(drug_seq)
        )])
        if (tbl_name == "DRUG") drug_keys <- key_dt else drug_info_keys <- key_dt
      }
    }

    res_list <- list()
    if (wants_rds)     res_list <- c(res_list, list(save_table_rds(dt, tbl_name)))
    if (wants_parquet) res_list <- c(res_list, list(save_table_parquet(dt, tbl_name)))

    rm(dt)
  }

  for (res in res_list) {
    manifest_row <- data.table(
      output_table = tbl_name,
      format       = res$format,
      out_file     = res$out_file,
      source_files = obj$source_files,
      source_rows  = obj$source_rows,
      written_rows = res$written_rows,
      status       = res$status,
      timestamp    = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      notes        = res$notes
    )
    manifest <- upsert_manifest(manifest, manifest_row, CONSOLIDATE_MANIFEST_SPEC)
  }

  save_manifest(manifest, MANIFEST_CSV)

  rm(obj, res_list)
  gc()
}

# --------------------------- post-hoc relational checks ---------------------- #

message("Running lightweight relational checks...")

if (!is.null(demo_primaryids)) {
  child_tables <- intersect(
    c("DRUG", "DRUG_INFO", "REAC", "INDI", "OUTC", "THER", "RPSR"),
    names(table_primaryids)
  )

  for (tbl in child_tables) {
    missing_pids <- setdiff(table_primaryids[[tbl]], demo_primaryids)

    counts_list[[length(counts_list) + 1L]] <- data.table(
      step   = paste0(tbl, "_primaryids_not_in_demo"),
      n_rows = length(missing_pids)
    )

    if (length(missing_pids)) {
      stop(
        "Table ", tbl, " contains primaryids not present in DEMO: ",
        paste(head(missing_pids, 10), collapse = ", "),
        if (length(missing_pids) > 10) " ..." else "",
        call. = FALSE
      )
    }
  }
}

if (check_drug_druginfo_key_set && !is.null(drug_keys) && !is.null(drug_info_keys)) {
  same_keys <- setequal(drug_keys, drug_info_keys)

  counts_list[[length(counts_list) + 1L]] <- data.table(
    step   = "DRUG_DRUG_INFO_key_set_equal",
    n_rows = as.integer(same_keys)
  )

  if (!same_keys) {
    stop("DRUG and DRUG_INFO do not share the same primaryid+drug_seq set.", call. = FALSE)
  }
}

# --------------------------- save lightweight DB index ----------------------- #

if (save_database_index) {
  db_index <- list(
    root                    = RDS_ROOT,
    tables                  = tables,
    output_format           = output_format,
    created_at              = Sys.time(),
    compress_rds            = compress_rds,
    parquet_compression     = parquet_compression,
    restore_ordered_factors = restore_ordered_factors,
    sort_tables_before_save = sort_tables_before_save,
    dictionary_versions     = if (file.exists(DICT_USED_CSV)) fread(DICT_USED_CSV) else NULL
  )

  if (file.exists(DB_INDEX_RDS) && overwrite_results) unlink(DB_INDEX_RDS, force = TRUE)

  if (!file.exists(DB_INDEX_RDS) || overwrite_results) {
    saveRDS(db_index, DB_INDEX_RDS, compress = compress_rds)
  }
}

counts_dt <- rbindlist(counts_list, fill = TRUE, use.names = TRUE)
write_counts(counts_dt, COUNTS_CSV)

copy_dictionary_record(RDS_ROOT)

message("")
message("Done.")
message("Output root: ", RDS_ROOT)
message("Format:      ", output_format)
message("Manifest:    ", MANIFEST_CSV)
message("Counts:      ", COUNTS_CSV)
if (save_database_index) {
  message("DB index:    ", DB_INDEX_RDS)
}
