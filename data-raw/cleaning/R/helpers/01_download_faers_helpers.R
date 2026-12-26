# ------------------------------------------------------------------------------
# Helpers for 01_download_faers.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions
# that read settings (paths, overwrite flags, ...) defined in the script or in
# helpers/config.R say so; those must be defined before the function is called.
# ------------------------------------------------------------------------------

# Resolve a (possibly relative) href against the page URL; NA for empty links.
normalize_url <- function(href, base_url) {
  if (is.na(href) || !nzchar(href)) {
    return(NA_character_)
  }
  xml2::url_absolute(href, base_url)
}

# Extract the quarter id as 'YYYYQn' (e.g. 2018Q1) from a file name or URL; NA
# if absent.
extract_quarter_id <- function(x) {
  x <- basename(tolower(x))
  m <- regexpr("(19|20)[0-9]{2}q[1-4]", x, perl = TRUE)
  if (m[1] == -1L) {
    return(NA_character_)
  }
  toupper(regmatches(x, m))
}

# Whether each quarter ("2025Q4") is within last_quarter; unrecognized ones are.
# Uses script settings: last_quarter.
up_to_last_quarter <- function(quarter_id) {
  if (is.null(last_quarter)) {
    return(rep(TRUE, length(quarter_id)))
  }
  quarter_rank(sub("^20", "", quarter_id)) <= quarter_rank(last_quarter)
}

# File name of a download URL, without any query string.
extract_archive_name <- function(url) {
  basename(sub("\\?.*$", "", url))
}

# Zip file name without the .zip extension (fallback name for the extract
# folder).
zip_stem <- function(zip_filename) {
  sub("\\.zip$", "", zip_filename, ignore.case = TRUE)
}

# Previous download-manifest row for this zip (same quarter_id, zip_name, url),
# or NULL.
find_download_manifest_row <- function(manifest, quarter_id_value, zip_name_value, url_value) {
  if (nrow(manifest) == 0L) {
    return(NULL)
  }

  out <- manifest[
    quarter_id == quarter_id_value &
      zip_name == zip_name_value &
      url == url_value
  ]

  if (nrow(out) == 0L) {
    return(NULL)
  }
  out[1]
}

# Scrape the FDA FAERS page: one row per ASCII zip link (url, zip_name,
# quarter_id).
list_ascii_zip_links <- function(page_url) {
  pg <- read_html(page_url)
  hrefs <- html_attr(html_elements(pg, "a"), "href")
  hrefs <- unique(stats::na.omit(hrefs))
  hrefs <- vapply(hrefs, normalize_url, character(1), base_url = page_url)

  hrefs <- hrefs[
    grepl("\\.zip($|\\?)", hrefs, ignore.case = TRUE) &
      grepl("ascii", hrefs, ignore.case = TRUE)
  ]

  hrefs <- unique(hrefs)

  data.table(
    url = hrefs,
    zip_name = vapply(hrefs, extract_archive_name, character(1)),
    quarter_id = vapply(hrefs, extract_quarter_id, character(1))
  )[order(quarter_id, zip_name)]
}

# TRUE if the file is a complete zip. The list of contents is at the end of a
# zip, so it cannot be read when a download was cut off.
is_complete_zip <- function(path) {
  contents <- tryCatch(
    suppressWarnings(unzip(path, list = TRUE)),
    error = function(e) NULL
  )
  !is.null(contents) && nrow(contents) > 0L
}

# TRUE if an extracted quarter has every table and no file is cut off (FDA files
# end with a line break).
is_complete_quarter <- function(extract_dir) {
  files <- list.files(extract_dir,
    pattern = "\\.txt$", recursive = TRUE,
    full.names = TRUE, ignore.case = TRUE
  )
  tables <- c("DEMO", "DRUG", "REAC", "INDI", "OUTC", "THER", "RPSR")
  table_of <- toupper(substr(basename(files), 1, 4))
  files <- files[table_of %in% tables]
  if (!all(tables %in% table_of)) {
    return(FALSE)
  }

  ends_with_break <- function(path) {
    size <- file.size(path)
    if (is.na(size) || size == 0) {
      return(FALSE)
    }
    con <- file(path, open = "rb")
    on.exit(close(con))
    seek(con, size - 1)
    identical(readBin(con, "raw", 1L), as.raw(0x0a))
  }
  all(vapply(files, ends_with_break, NA))
}

# Download a zip, unless a complete copy exists already. The file only gets its
# final name once it is complete, so an interrupted download is never mistaken
# for a good one.
download_zip <- function(url, destfile, overwrite = FALSE) {
  if (file.exists(destfile) && !overwrite) {
    if (is_complete_zip(destfile)) {
      return(list(
        ok = TRUE,
        downloaded = FALSE,
        notes = "zip already present"
      ))
    }
    message("  incomplete zip found, downloading it again: ", basename(destfile))
  }

  part_file <- paste0(destfile, ".part")
  on.exit(unlink(part_file), add = TRUE)

  tryCatch(
    {
      download.file(url, part_file, mode = "wb", quiet = FALSE)
      if (!is_complete_zip(part_file)) stop("downloaded zip is incomplete")
      if (!file.rename(part_file, destfile)) stop("could not save ", destfile)
      list(ok = TRUE, downloaded = TRUE, notes = NA_character_)
    },
    error = function(e) {
      list(ok = FALSE, downloaded = FALSE, notes = conditionMessage(e))
    }
  )
}

# Apply the audited one-off rename DEMO18Q1_new.txt -> DEMO18Q1.txt after
# extraction.
normalize_extracted_filenames <- function(extract_dir) {
  # Preserve the audited one-off rename exactly:
  # DEMO18Q1_new.txt -> DEMO18Q1.txt
  old_path <- list.files(
    extract_dir,
    pattern = "^DEMO18Q1_new\\.txt$",
    full.names = TRUE,
    recursive = TRUE,
    ignore.case = TRUE
  )

  if (!length(old_path)) {
    return(invisible(NULL))
  }

  for (src in old_path) {
    dst <- sub("_new(\\.txt)$", "\\1", src, ignore.case = TRUE)
    if (!file.exists(dst)) {
      file.rename(src, dst)
    }
  }

  invisible(NULL)
}

# Unzip into extract_dir (skips a quarter that is already complete, unless
# overwrite). Files are extracted next to the zip first and moved only if all
# went well, so a failed extraction leaves no partial quarter behind.
extract_zip <- function(zip_path, extract_dir, overwrite = FALSE) {
  if (!overwrite && is_complete_quarter(extract_dir)) {
    return(list(
      ok = TRUE,
      extracted = FALSE,
      notes = "already extracted"
    ))
  }

  part_dir <- paste0(zip_path, "_extracting")
  unlink(part_dir, recursive = TRUE)
  on.exit(unlink(part_dir, recursive = TRUE), add = TRUE)

  tryCatch(
    {
      dir_create_safe(part_dir)
      # unzip() only warns when it fails
      withCallingHandlers(
        unzip(zip_path, exdir = part_dir),
        warning = function(w) stop("unzip: ", conditionMessage(w), call. = FALSE)
      )
      normalize_extracted_filenames(part_dir)
      dir_create_safe(dirname(extract_dir))
      unlink(extract_dir, recursive = TRUE)
      if (!file.rename(part_dir, extract_dir)) stop("could not create ", extract_dir)
      list(ok = TRUE, extracted = TRUE, notes = NA_character_)
    },
    error = function(e) {
      list(ok = FALSE, extracted = FALSE, notes = conditionMessage(e))
    }
  )
}

# patch files ------------------------------------------------------------------

# Fix a known broken FAERS record: split the line before old_line's trailing
# record id. Validates the result.
correct_problematic_file <- function(file_path, old_line) {
  if (!file.exists(file_path)) {
    stop(sprintf("File not found: %s", file_path), call. = FALSE)
  }

  pre_lines <- readLines(file_path, warn = FALSE)

  if (!any(grepl(old_line, pre_lines, fixed = TRUE))) {
    message(sprintf("Pattern not found, leaving file unchanged: %s | %s", file_path, old_line))
    return(invisible(FALSE))
  }

  post_lines <- unlist(strsplit(
    gsub(
      old_line,
      gsub("([0-9]+)$", "SePaRaToR\\1", old_line),
      pre_lines,
      fixed = TRUE
    ),
    "SePaRaToR"
  ))

  writeLines(post_lines, con = file_path)

  # validation
  final_lines <- readLines(file_path, warn = FALSE)

  if (any(grepl(old_line, final_lines, fixed = TRUE))) {
    stop(sprintf("Patch failed; corrupt pattern still present: %s", file_path), call. = FALSE)
  }

  if (length(final_lines) != length(pre_lines) + 1L) {
    warning(sprintf(
      "Unexpected line-count change in %s: before=%d after=%d (expected +1)",
      file_path, length(pre_lines), length(final_lines)
    ), call. = FALSE)
  }

  message(sprintf(
    "Patched: %s | lines before=%d after=%d",
    file_path, length(pre_lines), length(final_lines)
  ))

  invisible(TRUE)
}

# Replace a literal '$' inside a field (bad_text -> safe_text) so '$'-delimited
# parsing works.
replace_literal_delimiter <- function(file_path, bad_text, safe_text) {
  if (!file.exists(file_path)) {
    stop(sprintf("File not found: %s", file_path), call. = FALSE)
  }

  lines <- readLines(file_path, warn = FALSE, encoding = "UTF-8")
  n_before <- sum(grepl(bad_text, lines, fixed = TRUE))

  if (n_before == 0L) {
    message(sprintf("Pattern not found, leaving file unchanged: %s | %s", file_path, bad_text))
    return(invisible(FALSE))
  }

  lines2 <- gsub(bad_text, safe_text, lines, fixed = TRUE)
  n_after_bad <- sum(grepl(bad_text, lines2, fixed = TRUE))
  n_after_safe <- sum(grepl(safe_text, lines2, fixed = TRUE))

  if (n_after_bad != 0L) {
    stop(sprintf("Replacement failed for file: %s", file_path), call. = FALSE)
  }

  writeLines(lines2, con = file_path, useBytes = TRUE)

  message(sprintf(
    "Patched literal delimiter in %s | occurrences replaced: %d",
    file_path, n_after_safe
  ))

  invisible(TRUE)
}
