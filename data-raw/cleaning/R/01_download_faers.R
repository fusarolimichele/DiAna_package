# ------------------------------------------------------------------------------
# Script: 01_download_faers.R
# Purpose:
#   Download FAERS ASCII zip files, unzip them.
#   Apply the three known historical line-break fixes to specific FAERS DRUG files.
#   Validate the FAERS download/extract stage (S1).
#
# Checks:
#   1. The FDA page still yields ASCII ZIP links.
#   2. Manifest row count matches scraped link count.
#      Every quarter was downloaded completely and extracted.
#   3. ZIP files referenced by manifest exist locally when status is OK.
#   4. Extract directories referenced by manifest exist locally when status is OK.
#   5. Extracted TXT file count is > 0.
#   6. DEMO18Q1.txt exists somewhere under 2018Q1 extraction.
#   7. DEMO18Q1_new.txt no longer exists under 2018Q1 extraction.
# ------------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(xml2)
  library(rvest)
  library(data.table)
})

# configuration ----------------------------------------------------------------
options(timeout = 1200)

FAERS_QDE_URL <- "https://fis.fda.gov/extensions/FPD-QDE-FAERS/FPD-QDE-FAERS.html"

# Run from the root of the DiAna package. Settings are in config.yaml, paths in
# R/helpers/config.R.
source(file.path("data-raw", "cleaning", "R", "helpers", "config.R"))
source(file.path(HELPERS_DIR, "utils.R"))
source(file.path(HELPERS_DIR, "01_download_faers_helpers.R"))

MANIFEST_PATH <- file.path(RAW_DIR, "faers_download_manifest.csv")

# main -------------------------------------------------------------------------
dir_create_safe(RAW_DIR)
dir_create_safe(ZIP_DIR)
dir_create_safe(ASCII_ROOT)

message("Scraping FAERS quarterly ASCII ZIP links...")
links_dt <- list_ascii_zip_links(FAERS_QDE_URL)

if (nrow(links_dt) == 0L) {
  stop("No ASCII ZIP links found on the FAERS QDE page.")
}

message(sprintf("Found %d ASCII ZIP link(s).", nrow(links_dt)))

if (!is.null(last_quarter)) {
  links_dt <- links_dt[up_to_last_quarter(quarter_id)]
  message(sprintf("Keeping the %d up to %s (last_quarter).", nrow(links_dt), last_quarter))
}

manifest <- load_manifest(MANIFEST_PATH, DOWNLOAD_MANIFEST_SPEC)

for (i in seq_len(nrow(links_dt))) {
  row <- links_dt[i]
  
  url <- row$url
  zip_name <- row$zip_name
  quarter_id <- row$quarter_id
  
  zip_path <- file.path(ZIP_DIR, zip_name)
  extract_dir <- file.path(
    ASCII_ROOT,
    ifelse(is.na(quarter_id), zip_stem(zip_name), quarter_id)
  )
  
  prev <- find_download_manifest_row(manifest, quarter_id, zip_name, url)
  now_chr <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  
  message("")
  message(sprintf("[%d/%d] %s", i, nrow(links_dt), zip_name))
  message(sprintf(" quarter: %s", ifelse(is.na(quarter_id), "NA", quarter_id)))
  
  redo <- sub("^20", "", quarter_id) %in% redo_quarters
  dl <- if (!redo && !file.exists(zip_path) && is_complete_quarter(extract_dir)) {
    # The zip is only needed to extract the files
    list(ok = TRUE, downloaded = FALSE, notes = "no zip, but already extracted")
  } else {
    download_zip(url, zip_path, overwrite = redo)
  }
  
  zip_bytes <- if (file.exists(zip_path)) file.info(zip_path)$size else NA_real_
  
  ex <- if (isTRUE(dl$ok)) {
    extract_zip(zip_path, extract_dir, overwrite = redo)
  } else {
    list(ok = FALSE, extracted = FALSE, notes = "download failed; extraction skipped")
  }
  
  notes <- paste(na.omit(c(dl$notes, ex$notes)), collapse = " | ")
  if (!nzchar(notes)) notes <- NA_character_
  
  download_time <- if (isTRUE(dl$downloaded)) {
    now_chr
  } else if (!is.null(prev)) {
    prev$download_time
  } else {
    NA_character_
  }
  
  extract_time <- if (isTRUE(ex$extracted)) {
    now_chr
  } else if (!is.null(prev)) {
    prev$extract_time
  } else {
    NA_character_
  }
  
  manifest_row <- data.table(
    quarter_id = quarter_id,
    zip_name = zip_name,
    url = url,
    zip_path = zip_path,
    extract_dir = extract_dir,
    
    downloaded = isTRUE(dl$downloaded),
    extracted = isTRUE(ex$extracted),
    
    download_ok = isTRUE(dl$ok),
    extract_ok = isTRUE(ex$ok),
    
    download_time = download_time,
    extract_time = extract_time,
    last_checked_time = now_chr,
    
    zip_bytes = zip_bytes,
    unzip_ok = isTRUE(ex$ok),  # backward-compatible alias
    notes = notes
  )
  
  manifest <- upsert_manifest(manifest, manifest_row, DOWNLOAD_MANIFEST_SPEC)
  save_manifest(manifest, MANIFEST_PATH)
}

message("")
message("Done.")
message(sprintf("Manifest written to: %s", MANIFEST_PATH))
message(sprintf("ZIP files stored in: %s", ZIP_DIR))
message(sprintf("Extracted files stored in: %s", ASCII_ROOT))

# patch files ------------------------------------------------------------------

# Known broken lines in the FDA files (left alone once repaired)
if (up_to_last_quarter("2011Q2")) correct_problematic_file(
  file.path(ASCII_ROOT, "2011Q2", "ascii", "DRUG11Q2.txt"),
  "$$$$$$7475791"
)

if (up_to_last_quarter("2011Q3")) correct_problematic_file(
  file.path(ASCII_ROOT, "2011Q3", "ascii", "DRUG11Q3.txt"),
  "$$$$$$7652730"
)

if (up_to_last_quarter("2011Q4")) correct_problematic_file(
  file.path(ASCII_ROOT, "2011Q4", "ascii", "DRUG11Q4.txt"),
  "021487$7941354"
)

if (up_to_last_quarter("2012Q1")) replace_literal_delimiter(
  file.path(ASCII_ROOT, "2012Q1", "ascii", "DEMO12Q1.TXT"),
  "JP-CUBIST-$E2B0000000182",
  "JP-CUBIST-__LITERAL_DOLLAR__E2B0000000182"
)

# Check S1----------------------------------------------------------------------
if (!file.exists(MANIFEST_PATH)) {
  fail("Manifest not found: %s", MANIFEST_PATH)
}

manifest <- expand_data_paths(fread(MANIFEST_PATH, na.strings = c("", "NA")))
setDT(manifest)

required_cols <- c(
  "quarter_id", "zip_name", "url", "zip_path", "extract_dir",
  "downloaded", "extracted", "download_ok", "extract_ok",
  "download_time", "extract_time", "last_checked_time",
  "zip_bytes", "unzip_ok", "notes"
)

missing_cols <- setdiff(required_cols, names(manifest))
if (length(missing_cols)) {
  fail("Manifest is missing required columns: %s", paste(missing_cols, collapse = ", "))
}

# Quarters after last_quarter may be in the manifest from earlier runs
manifest <- manifest[up_to_last_quarter(quarter_id)]
links_dt <- list_ascii_zip_links(FAERS_QDE_URL)[up_to_last_quarter(quarter_id)]

if (nrow(links_dt) == 0L) {
  fail("No ASCII ZIP links found on the FDA page.")
}
pass("OK: scraped %d ASCII ZIP links from FDA page.", nrow(links_dt))

if (nrow(manifest) != nrow(links_dt)) {
  fail(
    "Manifest row count (%d) does not match scraped link count (%d).",
    nrow(manifest), nrow(links_dt)
  )
}
pass("OK: manifest row count matches scraped link count (%d).", nrow(manifest))

# Check uniqueness of manifest keys
dup_keys <- manifest[, .N, by = .(quarter_id, zip_name, url)][N > 1L]
if (nrow(dup_keys) > 0L) {
  fail("Manifest contains duplicate key rows.")
}
pass("OK: manifest keys are unique.")

# Check that all expected links are represented
missing_links <- fsetdiff(
  links_dt[, .(quarter_id, zip_name, url)],
  manifest[, .(quarter_id, zip_name, url)]
)

if (nrow(missing_links) > 0L) {
  fail("Some scraped links are missing from the manifest.")
}
pass("OK: every scraped link is represented in the manifest.")

# Every quarter must be downloaded and extracted: later steps process whatever
# they find, so a failed quarter would silently be missing from the final data.
failed <- manifest[!(download_ok %in% TRUE & extract_ok %in% TRUE)]
if (nrow(failed) > 0L) {
  fail(
    "%d quarter(s) could not be downloaded or extracted: %s. Run this script again before continuing; see the notes in %s.",
    nrow(failed), paste(failed$quarter_id, collapse = ", "), MANIFEST_PATH
  )
}
pass("OK: every quarter was downloaded and extracted.")

# Extract directory existence where extract_ok is TRUE
extract_missing <- manifest[extract_ok == TRUE & !dir.exists(extract_dir)]
if (nrow(extract_missing) > 0L) {
  fail("Some manifest rows have extract_ok=TRUE but extract_dir is missing locally.")
}
pass("OK: extract directory presence agrees with manifest status.")

no_zip <- manifest[!file.exists(zip_path), .N]
if (no_zip > 0L) message(sprintf("%d quarter(s) are extracted but have no zip, which is fine.", no_zip))

# TXT count > 0
txt_files <- list.files(
  path = ASCII_ROOT,
  recursive = TRUE,
  pattern = "\\.TXT$|\\.txt$",
  full.names = TRUE,
  ignore.case = TRUE
)

if (length(txt_files) == 0L) {
  fail("No extracted TXT files found under: %s", ASCII_ROOT)
}
pass("OK: found %d extracted TXT file(s).", length(txt_files))

# 2018Q1 rename checks
if (up_to_last_quarter("2018Q1")) {
  q2018_dir <- file.path(ASCII_ROOT, "2018Q1")

  demo18q1_ok <- length(list.files(
    path = q2018_dir,
    recursive = TRUE,
    pattern = "^DEMO18Q1\\.txt$",
    full.names = TRUE,
    ignore.case = TRUE
  )) > 0L

  demo18q1_new_still_exists <- length(list.files(
    path = q2018_dir,
    recursive = TRUE,
    pattern = "^DEMO18Q1_new\\.txt$",
    full.names = TRUE,
    ignore.case = TRUE
  )) > 0L

  if (!demo18q1_ok) {
    fail("DEMO18Q1.txt was not found under %s", q2018_dir)
  }
  pass("OK: DEMO18Q1.txt exists under 2018Q1 extraction.")

  if (demo18q1_new_still_exists) {
    fail("DEMO18Q1_new.txt still exists under %s", q2018_dir)
  }
  pass("OK: DEMO18Q1_new.txt is absent after normalization.")
}

# Quarter-level table presence summary -----------------------------------------

required_tables <- c("DEMO", "INDI", "DRUG", "REAC", "THER", "OUTC", "RPSR")

# only check quarters that the manifest says extracted successfully
quarter_dirs <- unique(
  manifest[extract_ok == TRUE & !is.na(quarter_id),
           .(quarter_id, extract_dir)]
)

if (nrow(quarter_dirs) == 0L) {
  fail("No extracted quarter directories available for table presence checks.")
}

quarter_table_summary <- rbindlist(
  lapply(seq_len(nrow(quarter_dirs)), function(i) {
    qid <- quarter_dirs$quarter_id[i]
    qdir <- quarter_dirs$extract_dir[i]
    
    # default empty result
    present_required <- setNames(rep(FALSE, length(required_tables)), required_tables)
    delete_present <- FALSE
    txt_n_ascii <- NA_integer_
    
    if (dir.exists(qdir)) {
      # 1) core files: search all TXT files under the quarter, but ignore DELETED subtree
      all_txt <- list.files(
        path = qdir,
        recursive = TRUE,
        full.names = TRUE,
        ignore.case = TRUE
      )
      all_txt <- all_txt[grepl("\\.txt$", all_txt, ignore.case = TRUE)]
      
      # exclude files located under a DELETED directory for the core-table scan
      core_txt <- all_txt[!grepl("(^|[/\\\\])DELETED([/\\\\]|$)", all_txt, ignore.case = TRUE)]
      core_txt_base <- basename(core_txt)
      txt_n_ascii <- length(core_txt_base)
      
      present_required <- vapply(
        required_tables,
        function(tb) any(grepl(paste0("^", tb), core_txt_base, ignore.case = TRUE)),
        logical(1)
      )
      
      # 2) optional DELETE files: specifically search inside DELETED subtree
      deleted_txt <- all_txt[grepl("(^|[/\\\\])DELETED([/\\\\]|$)", all_txt, ignore.case = TRUE)]
      deleted_txt_base <- basename(deleted_txt)
      
      delete_present <- any(grepl("^DELETE", deleted_txt_base, ignore.case = TRUE))
    }
    
    data.table(
      quarter_id = qid,
      extract_dir = qdir,
      txt_file_count_core = txt_n_ascii,
      DEMO = unname(present_required["DEMO"]),
      INDI = unname(present_required["INDI"]),
      DRUG = unname(present_required["DRUG"]),
      REAC = unname(present_required["REAC"]),
      THER = unname(present_required["THER"]),
      OUTC = unname(present_required["OUTC"]),
      RPSR = unname(present_required["RPSR"]),
      DELETE = delete_present
    )
  }),
  fill = TRUE
)[order(quarter_id)]

message("")
message("Quarter table presence summary")
message("----------------------------")
print(quarter_table_summary)

# optional: save summary table
quarter_summary_path <- file.path(RAW_DIR, "faers_quarter_table_summary.csv")
fwrite(quarter_table_summary, quarter_summary_path)
message(sprintf("Quarter summary written to: %s", quarter_summary_path))

# fail if any required tables are missing
missing_required <- quarter_table_summary[
  !(DEMO & INDI & DRUG & REAC & THER & OUTC & RPSR)
]

if (nrow(missing_required) > 0L) {
  fail(
    "Some quarters are missing one or more required tables. See summary: %s",
    quarter_summary_path
  )
}

pass("OK: every extracted quarter contains all required tables; optional DELETE tracked separately.")

# summary counts----------------------------------------------------------------
n_downloaded_this_run <- sum(manifest$downloaded == TRUE, na.rm = TRUE)
n_extracted_this_run <- sum(manifest$extracted == TRUE, na.rm = TRUE)
n_download_ok <- sum(manifest$download_ok == TRUE, na.rm = TRUE)
n_extract_ok <- sum(manifest$extract_ok == TRUE, na.rm = TRUE)

message("")
message("Summary")
message("-------")
message(sprintf("Manifest rows        : %d", nrow(manifest)))
message(sprintf("ZIP files on disk    : %d", length(list.files(ZIP_DIR, pattern = "\\.zip$", ignore.case = TRUE))))
message(sprintf("TXT files extracted  : %d", length(txt_files)))
message(sprintf("downloaded == TRUE   : %d", n_downloaded_this_run))
message(sprintf("extracted == TRUE    : %d", n_extracted_this_run))
message(sprintf("download_ok == TRUE  : %d", n_download_ok))
message(sprintf("extract_ok == TRUE   : %d", n_extract_ok))

message("")
message("All S1 download checks passed.")
