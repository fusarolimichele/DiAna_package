# ------------------------------------------------------------------------------
# Script: MedDRA_setup/meddra_from_msso.R
# Purpose:
#   Build external/MedDRA/meddra.csv from the MedDRA ASCII distribution downloaded
#   from MSSO (the MedAscii folder). Run by hand when a new MedDRA version is
#   adopted, not as part of the quarterly pipeline.
#
# Usage:
#   Rscript data-raw/cleaning/MedDRA_setup/meddra_from_msso.R [path/to/MedAscii]
#   (default: the MedAscii folder found in external/MedDRA/ of the data folder,
#   also inside the folder of a release)
#
#   To prepare the file only for import_MedDRA(), without the cleaning pipeline
#   (no data folder or settings needed), give also the file to write:
#   Rscript meddra_from_msso.R path/to/MedAscii path/to/external_sources/meddra.csv
#
# Inputs (MedAscii/, '$'-separated, no header):
#   soc.asc       soc_code $ soc_name $ ...
#   soc_hlgt.asc  soc_code $ hlgt_code
#   hlgt.asc      hlgt_code $ hlgt_name $ ...
#   hlgt_hlt.asc  hlgt_code $ hlt_code
#   hlt.asc       hlt_code $ hlt_name $ ...
#   hlt_pt.asc    hlt_code $ pt_code
#   pt.asc        pt_code $ pt_name $ null_field $ pt_soc_code (primary SOC) $ ...
#   llt.asc       llt_code $ llt_name $ pt_code $ (6 legacy code fields) $
#                 llt_currency (Y/N) $ ...
#   mdhier.asc (optional)  pt_code $ hlt_code $ hlgt_code $ soc_code $ ...
#                 (used only to cross-check the joined hierarchy)
#   meddra_release.asc (optional) version $ language $ ...
#
# Output (';'-separated, one row per SOC-HLGT-HLT-PT-LLT path):
#   external/MedDRA/meddra.csv with columns
#     soc_code, soc, hlgt_code, hlgt, hlt_code, hlt, pt_code, pt, primary_soc,
#     llt_code, llt, llt_current
#   The previous meddra.csv is kept as meddra_<timestamp>.csv.bak.
#   If meddra_release.asc gives a version, the MedDRA row of
#   external/dictionary_versions.csv is updated.
#
# Notes:
#   - All SOC paths of a PT are kept (multi-axiality); primary_soc flags the
#     PT's primary SOC (soc_code == pt_soc_code).
#   - Non-current LLTs are kept (llt_current = "N"): FAERS reports coded with
#     older MedDRA versions still use them, and MedDRA keeps them linked to a
#     current PT. 03 prefers current LLTs when names collide.
#   - Names keep MSSO capitalization; every reader normalizes (normalize_term).
#   - Rows are ordered by SOC, HLGT, HLT, PT, LLT name, which sets the order of
#     the PT factor levels, as in the previous Athena export.
# ------------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(data.table)
})

args <- commandArgs(trailingOnly = TRUE)
standalone <- length(args) == 2L    # both input and output given

if (standalone) {
  fail <- function(...) stop(sprintf(...), call. = FALSE)
} else {
  # Run from the root of the DiAna package. Settings are in config.yaml, paths in
  # R/helpers/config.R.
  source(file.path("data-raw", "cleaning", "R", "helpers", "config.R"))
  source(file.path(HELPERS_DIR, "utils.R"))
}

if (length(args)) {
  MSSO_DIR <- args[1]
} else {
  found <- dirname(list.files(MSSO_ROOT, pattern = "^soc\\.asc$", recursive = TRUE, full.names = TRUE))
  if (!length(found)) fail("No MedAscii folder (with soc.asc) found in %s.", MSSO_ROOT)
  if (length(found) > 1L) {
    fail("Several MedDRA releases found:\n  %s\nKeep only one there, or give the path of the one to use to MedDRA_setup/meddra_from_msso.R.",
         paste(found, collapse = "\n  "))
  }
  MSSO_DIR <- found
}
OUT_CSV <- if (standalone) args[2] else MEDDRA_CSV
if (!dir.exists(dirname(OUT_CSV))) fail("The folder %s does not exist.", dirname(OUT_CSV))

# ------------------------------- helpers ------------------------------------- #

# Read one MSSO .asc file and keep the first fields under the given names.
read_asc <- function(name, cols, required = TRUE) {
  path <- file.path(MSSO_DIR, name)
  if (!file.exists(path)) {
    if (required) fail("MSSO file not found: %s", path)
    return(NULL)
  }
  dt <- fread(path, sep = "$", header = FALSE, quote = "", colClasses = "character",
              na.strings = "", strip.white = TRUE, fill = TRUE, encoding = "UTF-8")
  if (ncol(dt) < length(cols)) {
    fail("%s has %d field(s), expected at least %d (%s).",
         path, ncol(dt), length(cols), paste(cols, collapse = ", "))
  }
  dt <- dt[, seq_along(cols), with = FALSE]
  setnames(dt, cols)
  # Same rule as ingest (02): text that is not valid UTF-8 is read as Latin-1.
  for (j in names(dt)) {
    bad <- which(!validUTF8(dt[[j]]))
    if (length(bad)) set(dt, i = bad, j = j, value = iconv(dt[[j]][bad], "latin1", "UTF-8"))
  }
  message(sprintf("  %-14s %7d rows", name, nrow(dt)))
  dt
}

assert_codes <- function(dt, cols, file) {
  for (j in cols) {
    bad <- dt[is.na(get(j)) | !grepl("^[0-9]{8}$", get(j))]
    if (nrow(bad)) {
      fail("%s: %d row(s) with a %s that is not an 8-digit MedDRA code, e.g. '%s'. Is this the MedAscii folder?",
           file, nrow(bad), j, bad[[j]][1])
    }
  }
}

# ------------------------------- read ---------------------------------------- #

message("Reading MSSO MedAscii files from: ", MSSO_DIR)

soc      <- read_asc("soc.asc",      c("soc_code", "soc"))
soc_hlgt <- read_asc("soc_hlgt.asc", c("soc_code", "hlgt_code"))
hlgt     <- read_asc("hlgt.asc",     c("hlgt_code", "hlgt"))
hlgt_hlt <- read_asc("hlgt_hlt.asc", c("hlgt_code", "hlt_code"))
hlt      <- read_asc("hlt.asc",      c("hlt_code", "hlt"))
hlt_pt   <- read_asc("hlt_pt.asc",   c("hlt_code", "pt_code"))
pt       <- read_asc("pt.asc",       c("pt_code", "pt", "null_field", "pt_soc_code"))
llt      <- read_asc("llt.asc",      c("llt_code", "llt", "pt_code",
                                       "llt_whoart_code", "llt_harts_code", "llt_costart_sym",
                                       "llt_icd9_code", "llt_icd9cm_code", "llt_icd10_code",
                                       "llt_currency"))
release  <- read_asc("meddra_release.asc", c("version", "language"), required = FALSE)

assert_codes(soc, "soc_code", "soc.asc")
assert_codes(hlgt, "hlgt_code", "hlgt.asc")
assert_codes(hlt, "hlt_code", "hlt.asc")
assert_codes(pt, c("pt_code", "pt_soc_code"), "pt.asc")
assert_codes(llt, c("llt_code", "pt_code"), "llt.asc")

if (!all(llt$llt_currency %chin% c("Y", "N"))) {
  fail("llt.asc: llt_currency (10th field) should be Y or N; found: %s",
       paste(head(setdiff(unique(llt$llt_currency), c("Y", "N")), 5), collapse = ", "))
}

# ------------------------------- join ---------------------------------------- #

# An HLT can sit under several HLGTs (and a PT under several HLTs), so these
# joins fan out by design (multi-axiality): allow.cartesian.
hier <- soc[soc_hlgt, on = "soc_code", nomatch = 0L, allow.cartesian = TRUE]
hier <- hlgt[hier, on = "hlgt_code", nomatch = 0L, allow.cartesian = TRUE]
hier <- hier[hlgt_hlt, on = "hlgt_code", nomatch = 0L, allow.cartesian = TRUE]
hier <- hlt[hier, on = "hlt_code", nomatch = 0L, allow.cartesian = TRUE]
hier <- hier[hlt_pt, on = "hlt_code", nomatch = 0L, allow.cartesian = TRUE]
hier <- pt[, .(pt_code, pt, pt_soc_code)][hier, on = "pt_code", nomatch = 0L, allow.cartesian = TRUE]
hier[, primary_soc := soc_code == pt_soc_code]

# Cross-check against mdhier.asc, MSSO's own precomputed hierarchy
# (pt_code $ hlt_code $ hlgt_code $ soc_code $ ...), when present.
mdhier <- read_asc("mdhier.asc", c("pt_code", "hlt_code", "hlgt_code", "soc_code"), required = FALSE)
if (!is.null(mdhier)) {
  key_cols <- c("soc_code", "hlgt_code", "hlt_code", "pt_code")
  ours <- unique(hier[, ..key_cols])
  theirs <- unique(mdhier[, ..key_cols])
  n_only_ours <- nrow(fsetdiff(ours, theirs))
  n_only_theirs <- nrow(fsetdiff(theirs, ours))
  if (n_only_ours || n_only_theirs) {
    fail("Hierarchy differs from mdhier.asc: %d path(s) only in the joined files, %d only in mdhier.asc.",
         n_only_ours, n_only_theirs)
  }
  message(sprintf("  Hierarchy matches mdhier.asc (%d SOC-HLGT-HLT-PT paths).", nrow(ours)))
}

missing_pts <- setdiff(pt$pt_code, hier$pt_code)
if (length(missing_pts)) {
  fail("%d PT(s) in pt.asc are not reached through soc_hlgt/hlgt_hlt/hlt_pt, e.g. %s.",
       length(missing_pts), paste(head(missing_pts, 3), collapse = ", "))
}
no_primary <- hier[, .(ok = any(primary_soc)), by = pt_code][ok == FALSE]
if (nrow(no_primary)) {
  warning(sprintf("%d PT(s) have no path through their primary SOC.", nrow(no_primary)),
          call. = FALSE)
}

orphan_llts <- llt[!pt_code %chin% pt$pt_code]
if (nrow(orphan_llts)) {
  fail("%d LLT(s) in llt.asc point to a PT code missing from pt.asc, e.g. %s.",
       nrow(orphan_llts), orphan_llts$llt_code[1])
}

out <- llt[, .(llt_code, llt, pt_code, llt_current = llt_currency)][hier, on = "pt_code",
                                                                     allow.cartesian = TRUE]
setcolorder(out, c("soc_code", "soc", "hlgt_code", "hlgt", "hlt_code", "hlt",
                   "pt_code", "pt", "primary_soc", "llt_code", "llt", "llt_current"))
out <- unique(out[, !"pt_soc_code"])
setorder(out, soc, hlgt, hlt, pt, llt)

# ------------------------------- write --------------------------------------- #

if (file.exists(OUT_CSV)) {
  bak <- sub("\\.csv$", format(Sys.time(), "_%Y%m%d_%H%M%S.csv.bak"), OUT_CSV)
  file.rename(OUT_CSV, bak)
  message("Previous dictionary kept as: ", bak)
}
fwrite(out, OUT_CSV, sep = ";")

message("")
message(sprintf("Written %s: %d rows | %d SOC | %d HLGT | %d HLT | %d PT | %d LLT (%d non-current)",
                OUT_CSV, nrow(out), uniqueN(out$soc_code), uniqueN(out$hlgt_code),
                uniqueN(out$hlt_code), uniqueN(out$pt_code), uniqueN(out$llt_code),
                uniqueN(out[llt_current == "N", llt_code])))

if (standalone) {
  message("Next: load it with import_MedDRA(). MedDRA is licensed: do not share this file.")
  quit(save = "no")
}

# ------------------------------- version ------------------------------------- #

release_version <- if (!is.null(release) && nrow(release)) release$version[1] else NA_character_
if (!is.na(release_version) && grepl("^[0-9]+\\.[0-9]+$", release_version)) {
  versions <- fread(DICT_VERSIONS_CSV, sep = ";", colClasses = "character", na.strings = "")
  row <- which(dict_rel_path(versions$file) == dict_rel_path(OUT_CSV))
  if (length(row) == 1L) {
    versions[row, `:=`(version = release_version,
                       source = paste("MedDRA MSSO, MedAscii", release$language[1]))]
    fwrite(versions, DICT_VERSIONS_CSV, sep = ";", na = "")
    message(sprintf("MedDRA version %s written to %s.", release_version, DICT_VERSIONS_CSV))
  }
} else {
  message("No usable meddra_release.asc: fill in the MedDRA version in ", DICT_VERSIONS_CSV, " by hand.")
}

message("Next: rerun 03_standardize_faers.R (05/06/06b refuse to run until 03 has used this file).")
