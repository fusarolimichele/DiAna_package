# ------------------------------------------------------------------------------
# Helpers for 03b_sync_drug_dictionary.R
#
# The DiAna files are read and written as plain text (every column character,
# the literal "NA" kept as written) so that rows the sync does not touch come
# out byte-identical and the git diff shows only real changes.
# ------------------------------------------------------------------------------

# Read a ';'-separated DiAna-style CSV with every column as character and "NA"
# kept as the string "NA". The unnamed first column of drugnames_standardized
# (its row number) comes back as "V1".
read_dict_text <- function(path) {
  if (!file.exists(path)) stop("Missing file: ", path)
  # Base read.table, not fread: names can hold a literal '"' (written doubled
  # inside quotes) and trailing spaces, which fread can misread or trim.
  dt <- utils::read.table(
    path,
    sep = ";", quote = "\"", header = TRUE, colClasses = "character",
    na.strings = character(), strip.white = FALSE, comment.char = "",
    check.names = FALSE, fileEncoding = "UTF-8-BOM", encoding = "UTF-8",
    blank.lines.skip = FALSE
  )
  setDT(dt)
  if (names(dt)[1] == "") setnames(dt, 1, "V1")
  dt
}

# Quote a field the way the DiAna files do: only when it holds ';' or '"'.
quote_dict_field <- function(x) {
  x[is.na(x)] <- "NA"
  x <- gsub("\"", "\"\"", x, fixed = TRUE)
  ifelse(grepl("[;\"]", x), paste0("\"", x, "\""), x)
}

# Write dt as a ';'-separated CSV with CRLF line ends (the DiAna files'
# format). Column "V1" is written with an empty header, as in
# drugnames_standardized.csv. bom = TRUE prefixes a UTF-8 byte-order mark, as
# in DiAna_dictionary.csv.
write_dict_text <- function(dt, path, bom = FALSE) {
  header <- names(dt)
  header[header == "V1"] <- ""
  body <- if (nrow(dt)) do.call(paste, c(lapply(dt, quote_dict_field), sep = ";")) else character()
  txt <- paste0(paste(c(paste(header, collapse = ";"), body), collapse = "\r\n"), "\r\n")
  tmp <- paste0(path, ".tmp")
  con <- file(tmp, "wb")
  if (bom) writeBin(as.raw(c(0xef, 0xbb, 0xbf)), con)
  writeBin(charToRaw(enc2utf8(txt)), con)
  close(con)
  if (!file.rename(tmp, path)) stop("Could not replace ", path)
  invisible(path)
}

# Write dt as an Excel copy of a DiAna file. The columns in num_cols become
# numbers (decimal comma accepted, "NA" becomes an empty cell); all others stay
# text, exactly as in the CSV. A table longer than an Excel sheet allows is
# split over several sheets, each with the header.
write_dict_xlsx <- function(dt, path, num_cols = character(), max_rows = 1048575L) {
  dt <- copy(dt)
  for (col in intersect(num_cols, names(dt))) {
    x <- dt[[col]]
    x[x %in% c("NA", "")] <- NA_character_
    set(dt, j = col, value = as.numeric(sub(",", ".", x, fixed = TRUE)))
  }
  sheet_no <- (seq_len(nrow(dt)) - 1L) %/% max_rows + 1L
  n_sheets <- max(1L, sheet_no)
  sheets <- lapply(seq_len(n_sheets), function(i) as.data.frame(dt[sheet_no == i]))
  names(sheets) <- paste0("Sheet", seq_len(n_sheets))
  tmp <- paste0(path, ".tmp")
  writexl::write_xlsx(sheets, tmp)
  if (!file.rename(tmp, path)) stop("Could not replace ", path)
  invisible(path)
}

# Canonical form of a substance cell: normalized like the pipeline does,
# components trimmed, de-duplicated and sorted, joined with ';' (the DiAna
# convention). Empty or "na" becomes NA.
canonical_substance <- function(x) {
  x <- normalize_dict_term(x)
  out <- rep(NA_character_, length(x))
  ok <- !is.na(x)
  out[ok] <- vapply(strsplit(x[ok], ";", fixed = TRUE), function(p) {
    p <- unique(trimws(p))
    paste(sort(p[nzchar(p)]), collapse = ";")
  }, character(1))
  out[out %in% ""] <- NA_character_
  out
}

# TRUE for "TRUE"/"true"/"T"/"1"; FALSE otherwise (including NA and empty).
is_true_flag <- function(x) {
  toupper(trimws(ifelse(is.na(x), "", x))) %chin% c("TRUE", "T", "1")
}

# Format the freq column like the existing file: percent, decimal comma.
format_freq <- function(x) {
  out <- formatC(x, digits = 9, format = "g", decimal.mark = ",")
  out <- trimws(out)
  out[is.na(x)] <- "NA"
  out
}
