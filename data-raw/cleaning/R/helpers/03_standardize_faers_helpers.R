# ------------------------------------------------------------------------------
# Helpers for 03_standardize_faers.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions
# that read settings (paths, overwrite flags, ...) defined in the script or in
# helpers/config.R say so; those must be defined before the function is called.
# ------------------------------------------------------------------------------

# Add any missing columns, filled with `fill` (by reference).
ensure_columns <- function(dt, cols, fill = NA_character_) {
  missing_cols <- setdiff(cols, names(dt))
  if (length(missing_cols)) {
    for (j in missing_cols) {
      dt[, (j) := fill]
    }
  }
  invisible(dt)
}

# Normalize a drug name for dictionary matching (lower case, single spaces, tidy
# brackets, no leading/trailing punctuation except "(" / ")"). The DiAna keys
# were built this way, e.g. "aspirin /00002701/" -> "aspirin /00002701".
# Runs of backslashes (FAERS's ingredient separator, e.g.
# "fluticasone \\ formoterol") become a single "\" with no spaces around it.
normalize_drugname <- function(x) {
  x <- normalize_term(x)
  x <- gsub("\\s*\\\\+\\s*", "\\\\", x)
  x <- gsub("(?:[^)[:^punct:]]|\\s)+$", "", x, perl = TRUE)
  x <- gsub("^(?:[^([:^punct:]]|\\s)+", "", x, perl = TRUE)
  x <- gsub("\\(\\s+", "(", x)
  x <- gsub("\\s+\\)", ")", x)
  x <- gsub("\\s+", " ", x)
  x <- trimws(x)
  x[x %in% ""] <- NA_character_
  x
}

# Read a dictionary CSV separated by ';' or ',' (whichever works); lower-case
# column names.
read_delim_auto <- function(path) {
  if (!file.exists(path)) stop("Missing file: ", path)

  dt <- tryCatch(
    fread(path, sep = ";", encoding = "UTF-8", na.strings = "", header = TRUE),
    error = function(e) NULL
  )

  if (is.null(dt) || ncol(dt) == 1L) {
    dt <- fread(path, sep = ",", encoding = "UTF-8", na.strings = "", header = TRUE)
  }

  setDT(dt)
  setnames(dt, normalize_names(names(dt)))
  dt
}

# Sorted quarters available for a table in the file index.
get_quarters <- function(file_index, tbl_name) {
  sort(unique(file_index[table_name == toupper(tbl_name)]$quarter))
}

# Path of the parquet file for a table-quarter in the file index, or NA.
get_parquet_file <- function(file_index, tbl_name, qtr_id) {
  x <- file_index[table_name == toupper(tbl_name) & quarter == toupper(qtr_id)]$path
  if (!length(x)) {
    return(NA_character_)
  }
  x[1L]
}

# Read one table-quarter listed in the file index; NULL if missing.
read_parquet_table <- function(file_index, tbl_name, qtr_id) {
  path <- get_parquet_file(file_index, tbl_name, qtr_id)
  if (is.na(path) || !file.exists(path)) {
    return(NULL)
  }
  dt <- as.data.table(read_parquet(path))
  setDT(dt)
  dt
}

# Path of a cleaned table-quarter.
# Uses script settings: CLEAN_ROOT.
clean_file <- function(tbl_name, qtr_id) {
  file.path(CLEAN_ROOT, tbl_name, sprintf("%s_%s.parquet", tbl_name, qtr_id))
}

# Write a cleaned table-quarter to data_clean/<TABLE>/.
# Uses script settings: CLEAN_ROOT, parquet_compression.
write_clean_table <- function(dt, tbl_name, qtr_id) {
  out_file <- clean_file(tbl_name, qtr_id)
  dir_create_safe(dirname(out_file))
  write_parquet(dt, out_file, compression = parquet_compression)
  out_file
}

# ------------------------------- skip unchanged ------------------------------ #

# Checksum of a dictionary or setting as used by the standardizers. The file is
# not used because 03b rewrites the drug dictionary at every run (counts), even
# when no translation changed.
content_hash <- function(x) {
  cols <- lapply(as.list(x), function(col) enc2utf8(as.character(col)))
  text <- c(paste(names(cols), collapse = "\r"), do.call(paste, c(unname(cols), sep = "\r")))
  as.character(openssl::sha256(charToRaw(paste(text, collapse = "\n"))))
}

# Checksum of the code of a function and of all pipeline functions it calls,
# directly or not. Comments and layout do not count.
code_hash <- function(fun) {
  code <- list(main = fun)
  todo <- list(fun)
  while (length(todo)) {
    called <- codetools::findGlobals(todo[[1]])
    todo <- todo[-1]
    for (name in setdiff(called, names(code))) {
      f <- get0(name, envir = environment(fun), mode = "function")
      if (is.null(f) || is.primitive(f) || isNamespace(environment(f))) next
      code[[name]] <- f
      todo <- c(todo, list(f))
    }
  }
  code <- code[order(names(code), method = "radix")]
  text <- vapply(code, function(f) {
    paste(deparse(f, control = c("keepNA", "keepInteger", "digits17")), collapse = "\n")
  }, "")
  as.character(openssl::sha256(paste(names(text), text, collapse = "\n")))
}

# Standardize every staged quarter of a table, skipping those that are up to
# date, and return their reports (one element per quarter).
#   standardize  function(dt, qtr) returning list(tables = <cleaned tables, named
#                as in outputs>, reports = <named list of reports>)
#   depends_on   dictionaries and settings it uses
#   outputs      names of the cleaned tables it returns
#   other_input  function(qtr) giving another file it reads, if any; a quarter
#                without that file is left out
# What each quarter was made from is saved with its reports in STATUS_ROOT, so
# that a skipped quarter still counts in the reports.
# Uses script settings: MANIFEST_CSV, stage_index, standardize_scope, STATUS_ROOT.
standardize_table <- function(tbl_name, standardize, depends_on = list(),
                              outputs = tbl_name, other_input = NULL) {
  dir_create_safe(STATUS_ROOT)
  manifest <- load_manifest(MANIFEST_CSV, STANDARDIZE_MANIFEST_SPEC)
  method <- c(code_hash(standardize), vapply(depends_on, content_hash, ""))
  quarters <- get_quarters(stage_index, tbl_name)
  reports <- list()
  skipped <- failed <- character()

  for (qtr in quarters) {
    inputs <- get_parquet_file(stage_index, tbl_name, qtr)
    if (!is.null(other_input)) inputs <- c(inputs, other_input(qtr))
    if (!all(file.exists(inputs))) next

    made_from <- c(method, file_sha256(inputs))
    out_files <- vapply(outputs, clean_file, "", qtr_id = qtr)
    status_file <- file.path(STATUS_ROOT, sprintf("%s_%s.rds", tbl_name, qtr))
    status <- if (file.exists(status_file)) tryCatch(readRDS(status_file), error = function(e) NULL)

    up_to_date <- standardize_scope == "changed" && !is.null(status) &&
      identical(status$made_from, made_from) &&
      identical(status$out_sha256, if (all(file.exists(out_files))) file_sha256(out_files))

    if (up_to_date) {
      skipped <- c(skipped, qtr)
      note <- NA_character_
    } else {
      # Removed first, so that an interrupted quarter is redone
      unlink(status_file)
      res <- tryCatch(standardize(read_parquet_table(stage_index, tbl_name, qtr), qtr),
        error = function(e) e
      )
      if (inherits(res, "error")) {
        failed <- c(failed, qtr)
        status <- list(n_rows = NA_integer_)
        note <- conditionMessage(res)
      } else {
        for (out in outputs) write_clean_table(res$tables[[out]], out, qtr)
        status <- list(
          made_from  = made_from,
          out_sha256 = file_sha256(out_files),
          n_rows     = vapply(res$tables[outputs], nrow, 0L, USE.NAMES = FALSE),
          reports    = res$reports
        )
        saveRDS(status, status_file)
        note <- NA_character_
      }
      rm(res)
      gc()
    }

    reports[[qtr]] <- status$reports
    manifest <- upsert_manifest(manifest, data.table(
      output_table = outputs,
      quarter = qtr,
      out_file = out_files,
      n_rows = status$n_rows,
      status = if (qtr %in% failed) "error" else if (up_to_date) "skipped_existing" else "written",
      timestamp = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      notes = note
    ), STANDARDIZE_MANIFEST_SPEC)
    save_manifest(manifest, MANIFEST_CSV)
  }

  message(sprintf(
    "%s: %d quarter(s) standardized, %d unchanged and skipped", tbl_name,
    length(quarters) - length(skipped) - length(failed), length(skipped)
  ))
  if (length(failed)) {
    warning(sprintf(
      "%s failed for: %s. See notes in %s.", tbl_name,
      paste(failed, collapse = ", "), MANIFEST_CSV
    ), call. = FALSE)
  }
  reports
}

# Last day of a 'YYQn' quarter as integer YYYYMMDD (e.g. 18Q1 -> 20180331).
yyq_to_quarter_end <- function(yyq) {
  yy <- substr(yyq, 1, 2)
  q <- substr(yyq, 3, 4)
  yyyy <- paste0("20", yy)
  mmdd <- switch(q,
    Q1 = "0331",
    Q2 = "0630",
    Q3 = "0930",
    Q4 = "1231",
    "1231"
  )
  as.integer(paste0(yyyy, mmdd))
}

# Latest acceptable FAERS date: end of the latest quarter in the file index.
infer_global_max_date <- function(file_index) {
  qtrs <- unique(file_index$quarter)
  qtrs <- qtrs[grepl("^[0-9]{2}Q[1-4]$", qtrs)]
  if (!length(qtrs)) {
    return(20501231L)
  }
  yyq_to_quarter_end(sort(qtrs)[length(qtrs)])
}

# Keep YYYY / YYYYMM / YYYYMMDD dates between 1985 and max_date; everything else
# becomes NA.
validate_faers_date <- function(x, max_date) {
  x <- normalize_text(x)
  x[!grepl("^[0-9]{4}([0-9]{2}([0-9]{2})?)?$", x) & !is.na(x)] <- NA_character_

  n <- nchar(x)
  y4 <- as.integer(substr(x, 1, 4))

  bad <- rep(FALSE, length(x))
  bad <- bad | (n == 4 & (y4 < 1985L | y4 > as.integer(substr(as.character(max_date), 1, 4))))
  bad <- bad | (n == 6 & (as.integer(x) < 198500L | as.integer(x) > as.integer(substr(as.character(max_date), 1, 6))))
  bad <- bad | (n == 8 & (as.integer(x) < 19850000L | as.integer(x) > max_date))
  bad <- bad | (!n %in% c(4L, 6L, 8L) & !is.na(x))

  x[bad] <- NA_character_
  x
}

# Convert 8-digit YYYYMMDD strings to Date; partial dates become NA.
faers8_to_date <- function(x) {
  x <- normalize_text(x)
  out <- as.Date(rep(NA_character_, length(x)))
  idx <- !is.na(x) & nchar(x) == 8L
  if (any(idx)) {
    out[idx] <- suppressWarnings(ymd(x[idx]))
  }
  out
}

# rbind the non-empty report tables; empty data.table if there are none.
safe_rbind_reports <- function(lst) {
  lst <- Filter(function(x) !is.null(x) && nrow(x) > 0L, lst)
  if (!length(lst)) {
    return(data.table())
  }
  rbindlist(lst, fill = TRUE, use.names = TRUE)
}

# One-row summary (rows, distinct values, total count) of an unresolved-terms
# report.
summarize_unresolved_report <- function(dt, report_name, value_col = NULL) {
  if (is.null(dt) || nrow(dt) == 0L) {
    return(data.table(
      report_name = report_name,
      n_rows = 0L,
      n_distinct_values = 0L,
      total_count = 0L
    ))
  }

  total_count <- if ("N" %in% names(dt)) sum(dt$N, na.rm = TRUE) else as.integer(nrow(dt))

  n_distinct_values <- 0L
  if (!is.null(value_col) && value_col %in% names(dt)) {
    n_distinct_values <- uniqueN(dt[[value_col]][!is.na(dt[[value_col]])])
  }

  data.table(
    report_name = report_name,
    n_rows = as.integer(nrow(dt)),
    n_distinct_values = as.integer(n_distinct_values),
    total_count = as.integer(total_count)
  )
}

# Print the unresolved-terms summary table.
print_unresolved_summary <- function(summary_dt) {
  message("")
  message("Unresolved summary")
  message("------------------")

  for (i in seq_len(nrow(summary_dt))) {
    message(sprintf(
      "%-22s rows=%d | distinct=%d | total_count=%d",
      summary_dt$report_name[i],
      summary_dt$n_rows[i],
      summary_dt$n_distinct_values[i],
      summary_dt$total_count[i]
    ))
  }
}

# ------------------------------- dictionaries -------------------------------- #

# Build the PT lookup (raw term -> standard PT). Precedence (first match wins):
# pt_fixed.csv rows marked override = TRUE, exact MedDRA PTs, MedDRA LLTs
# (current before non-current), then the other pt_fixed.csv rows as a fallback.
build_pt_dictionary <- function(meddra_path, pt_fix_path) {
  meddra <- read_delim_auto(meddra_path)
  if (!("pt" %in% names(meddra))) stop("meddra.csv must contain a 'pt' column.")
  if (!("llt" %in% names(meddra))) stop("meddra.csv must contain a 'llt' column.")

  for (j in names(meddra)) {
    if (is.character(meddra[[j]]) || is.factor(meddra[[j]])) {
      set(meddra, j = j, value = normalize_term(meddra[[j]]))
    }
  }
  # The Athena export (MedDRA_setup/meddra_from_athena.sql, LEFT JOIN to LLTs) writes a
  # missing LLT as the text "null"; it must not become a lookup key.
  for (j in c("pt", "llt")) {
    set(meddra, i = which(meddra[[j]] %chin% "null"), j = j, value = NA_character_)
  }

  pt_exact <- unique(meddra[!is.na(pt), .(raw_term = pt, standard_pt = pt)])
  # Current LLTs first, then non-current ones (only in dictionaries built by
  # MedDRA_setup/meddra_from_msso.R; values normalized to "y"/"n" above), so a name
  # shared by both maps through the current LLT.
  llt_current <- if ("llt_current" %in% names(meddra)) meddra$llt_current else rep("y", nrow(meddra))
  llt_map <- unique(meddra[order(llt_current != "y")][
    !is.na(llt) & !is.na(pt), .(raw_term = llt, standard_pt = pt)
  ])

  pt_fix <- read_delim_auto(pt_fix_path)
  if (!all(c("pt", "standard_pt") %in% names(pt_fix))) {
    stop("pt_fixed.csv must contain columns 'pt' and 'standard_pt'.")
  }

  # Optional 'override' column (TRUE/FALSE, empty = FALSE): TRUE puts the fix
  # before MedDRA, for terms whose MedDRA link is wrong for FAERS (e.g.
  # "aplasia", a non-current LLT of "congenital aplasia", reported mostly for
  # chemotherapy-induced marrow aplasia).
  override_raw <- if ("override" %in% names(pt_fix)) toupper(trimws(as.character(pt_fix$override))) else NA_character_
  bad_override <- setdiff(unique(override_raw[!is.na(override_raw) & override_raw != ""]), c("TRUE", "FALSE"))
  if (length(bad_override)) {
    stop("pt_fixed.csv: 'override' must be TRUE, FALSE or empty; found: ",
      paste(bad_override, collapse = ", "),
      call. = FALSE
    )
  }
  pt_fix <- unique(pt_fix[, .(
    raw_term = normalize_term(pt),
    standard_pt = normalize_dict_term(standard_pt),
    override = override_raw %chin% "TRUE"
  )][!is.na(raw_term)])

  meddra_dict <- rbindlist(list(pt_exact, llt_map))[!is.na(raw_term)][!duplicated(raw_term)]
  pt_override <- pt_fix[override == TRUE, .(raw_term, standard_pt)]
  if (nrow(pt_override)) {
    ov <- meddra_dict[pt_override, on = "raw_term", .(raw_term, meddra_pt = x.standard_pt, override_pt = i.standard_pt)]
    for (i in seq_len(nrow(ov))) {
      message(sprintf(
        "  PT override: '%s' -> '%s' (MedDRA: %s)", ov$raw_term[i], ov$override_pt[i],
        if (is.na(ov$meddra_pt[i])) "not a MedDRA term, override not needed" else paste0("'", ov$meddra_pt[i], "'")
      ))
    }
  }

  # A newer MedDRA version replaces the non-override manual fixes.
  dict <- rbindlist(list(pt_override, meddra_dict, pt_fix[override == FALSE, .(raw_term, standard_pt)]),
    use.names = TRUE, fill = TRUE
  )
  dict <- dict[!is.na(raw_term)]
  dict <- dict[!duplicated(raw_term)]
  setkey(dict, raw_term)

  list(
    dict = dict,
    pt_levels = sort(unique(dict$standard_pt[!is.na(dict$standard_pt)]))
  )
}

# Build the drugname -> substance lookup from the DiAna dictionary.
build_drug_dictionary <- function(diana_path) {
  diana <- read_delim_auto(diana_path)

  if (!("drugname" %in% names(diana))) {
    stop("Drug dictionary must contain a 'drugname' column.")
  }
  if (!("substance" %in% names(diana))) {
    stop("Drug dictionary must contain a 'substance' column.")
  }

  dict <- unique(diana[, .(
    drugname = normalize_drugname(drugname),
    substance = normalize_dict_term(substance)
  )])

  dict <- dict[!is.na(drugname)]
  # Keys that normalize to the same name: keep the one with a substance.
  dict <- dict[order(is.na(substance))][!duplicated(drugname)]
  setkey(dict, drugname)
  dict
}

# Map combination names written "a\b\c" (FAERS's ingredient separator),
# "a + b" or "a; b" (reporters' own) by looking up each ingredient in the drug
# dictionary; separators may be mixed in one name. Returns, per element of x,
# the ingredients' substances sorted and joined with ";" (the DiAna
# convention), with ", trial" appended if any ingredient is a trial drug; NA
# when x has no separator or any ingredient has no substance, so a name split
# in the wrong place (e.g. "vitamins [ascorbic acid;...") stays unmapped.
map_combination_drugnames <- function(x, drug_dict) {
  sep_re <- "\\s*[\\\\+;]\\s*"
  out <- rep(NA_character_, length(x))
  has_sep <- !is.na(x) & grepl(sep_re, x)
  if (!any(has_sep)) {
    return(out)
  }

  ux <- unique(x[has_sep])
  parts <- strsplit(ux, sep_re)
  flat <- data.table(
    id = rep(seq_along(ux), lengths(parts)),
    part = normalize_drugname(unlist(parts, use.names = FALSE))
  )[!is.na(part)]
  flat[, substance := drug_dict$substance[match(part, drug_dict$drugname)]]

  res <- flat[,
    {
      if (.N < 2L || anyNA(substance)) {
        list(substance = NA_character_)
      } else {
        is_trial <- grepl(", trial$", substance)
        subs <- sub(", trial$", "", substance)
        subs <- sort(unique(trimws(unlist(strsplit(subs, ";", fixed = TRUE)))))
        list(substance = paste0(paste(subs, collapse = ";"), if (any(is_trial)) ", trial" else ""))
      }
    },
    by = id
  ]

  out[has_sep] <- res$substance[match(match(x[has_sep], ux), res$id)]
  out
}

# Map names with "?", which FDA writes for every non-ASCII character (mostly a
# hyphen, "®"/"™" or a curly apostrophe: "co?careldopa", "proactiv?md",
# "senna?s"). Each replacement for "?" is tried in turn, on all "?" of the name
# at once, and the first variant with a substance wins, matched as a whole name
# or, failing that, as a "a\b" combination. NA when no variant maps; accented
# letters ("solu??o") cannot be recovered this way.
map_question_mark_drugnames <- function(x, drug_dict,
                                        replacements = c("-", " ", "'", "")) {
  out <- rep(NA_character_, length(x))
  has_q <- !is.na(x) & grepl("?", x, fixed = TRUE)
  if (!any(has_q)) {
    return(out)
  }

  ux <- unique(x[has_q])
  sub_ux <- rep(NA_character_, length(ux))
  for (r in replacements) {
    todo <- which(is.na(sub_ux))
    if (!length(todo)) break
    variant <- normalize_drugname(gsub("?", r, ux[todo], fixed = TRUE))
    found <- drug_dict$substance[match(variant, drug_dict$drugname)]
    miss <- is.na(found)
    if (any(miss)) found[miss] <- map_combination_drugnames(variant[miss], drug_dict)
    sub_ux[todo] <- found
  }

  out[has_q] <- sub_ux[match(x[has_q], ux)]
  out
}

# Build the raw country -> standard country-name lookup.
load_country_map <- function(path) {
  dt <- read_delim_auto(path)

  if (!("country" %in% names(dt))) {
    stop("countries.csv must contain column 'country'.")
  }

  target_col <- if ("country_name" %in% names(dt)) {
    "country_name"
  } else if ("countryname" %in% names(dt)) {
    "countryname"
  } else {
    stop("countries.csv must contain 'country_name' or 'countryname'.")
  }

  out <- unique(dt[, .(
    country = normalize_term(country),
    country_std = normalize_dict_term(get(target_col))
  )])

  setkey(out, country)
  out
}

# Build a source -> target lookup from two columns of a dictionary CSV.
load_simple_map <- function(path, source_col, target_col) {
  dt <- read_delim_auto(path)
  if (!all(c(source_col, target_col) %in% names(dt))) {
    stop("Missing expected columns in ", path, ": ", source_col, ", ", target_col)
  }

  out <- unique(dt[, .(
    source = normalize_dict_term(get(source_col)),
    target = normalize_dict_term(get(target_col))
  )])

  setkey(out, source)
  out
}

# Build the (dose_form_st, route_st) -> final route lookup. route_plus is the
# route reconciled from both: route_st when given, the dose form's route when not.
load_route_form_map <- function(path) {
  dt <- read_delim_auto(path)
  if (!all(c("dose_form_st", "route_st", "route_plus") %in% names(dt))) {
    stop("route_form_st.csv must contain 'dose_form_st', 'route_st' and 'route_plus'.")
  }

  out <- unique(dt[, .(
    dose_form_st = normalize_dict_term(dose_form_st),
    route_st = normalize_dict_term(route_st),
    route_plus = normalize_dict_term(route_plus)
  )])
  out <- out[!duplicated(out[, .(dose_form_st, route_st)])]

  setkey(out, dose_form_st, route_st)
  out
}

# ------------------------------- standardizers ------------------------------- #

# Map a PT column to standard MedDRA PTs. Terms missing from the dictionary are
# kept as-is; terms mapped to NA become NA. Both are returned as a report, with
# reason "not_in_dict" or "mapped_to_na".
standardize_pt_column <- function(dt, col_name, pt_dict, qtr_id, tbl_name) {
  raw <- normalize_term(dt[[col_name]])
  idx <- match(raw, pt_dict$raw_term)
  mapped <- pt_dict$standard_pt[idx]

  unresolved <- data.table(
    quarter = qtr_id,
    table_name = tbl_name,
    variable = col_name,
    raw_term = raw,
    reason = fifelse(is.na(idx), "not_in_dict", "mapped_to_na"),
    resolved = !is.na(mapped)
  )[!is.na(raw_term) & !resolved,
    .N,
    by = .(quarter, table_name, variable, raw_term, reason)
  ][order(-N)]

  set(dt, j = col_name, value = fifelse(!is.na(idx), mapped, raw))
  list(data = dt, unresolved = unresolved)
}

# Clean one DEMO quarter: sex, age in days and age group, weight in kg,
# countries, codes, dates.
standardize_demo <- function(dt, country_map, max_date, qtr_id) {
  setDT(dt)
  dt <- unique(dt)

  for (j in names(dt)) {
    set(dt, j = j, value = normalize_text(dt[[j]]))
  }

  if ("sex" %in% names(dt)) {
    dt[, sex := toupper(sex)]
    dt[!sex %chin% c("F", "M"), sex := NA_character_]
  }

  age_factor_days <- c(
    DEC = 3650,
    YR  = 365,
    MON = 30.4375,
    WK  = 7,
    DY  = 1,
    HR  = 1 / 24,
    MIN = 1 / (24 * 60),
    SEC = 1 / (24 * 60 * 60)
  )

  dt[, age_num := suppressWarnings(as.numeric(age))]
  dt[, age_unit := toupper(fifelse(is.na(age_cod), "YR", age_cod))]
  dt[, age_in_days := round(abs(age_num) * unname(age_factor_days[age_unit]))]
  dt[is.na(age_unit) | !(age_unit %chin% names(age_factor_days)), age_in_days := NA_real_]
  dt[age_in_days > 122 * 365, age_in_days := NA_real_]
  dt[, age_in_years := round(age_in_days / 365)]

  dt[, age_grp_std := NA_character_]
  dt[!is.na(age_in_years), age_grp_std := "E"]
  dt[!is.na(age_in_years) & age_in_years < 65, age_grp_std := "A"]
  dt[!is.na(age_in_years) & age_in_years < 18, age_grp_std := "T"]
  dt[!is.na(age_in_years) & age_in_years < 12, age_grp_std := "C"]
  dt[!is.na(age_in_years) & age_in_years < 2, age_grp_std := "I"]
  dt[!is.na(age_in_days) & age_in_days < 28, age_grp_std := "N"]

  dt[, wt_num := suppressWarnings(as.numeric(wt))]
  dt[, wt_unit := toupper(wt_cod)]
  dt[, wt_corrector := NA_real_]
  dt[wt_unit %chin% c("LBS", "IB"), wt_corrector := 0.453592]
  dt[wt_unit %chin% c("KG", "KGS"), wt_corrector := 1]
  dt[wt_unit == "GMS", wt_corrector := 0.001]
  dt[wt_unit == "MG", wt_corrector := 1e-06]
  dt[is.na(wt_unit) & !is.na(wt_num), wt_corrector := 1]
  dt[, wt_in_kgs := round(abs(wt_num) * wt_corrector)]
  dt[wt_in_kgs > 635, wt_in_kgs := NA_real_]

  country_reports <- list()

  for (cc in c("occr_country", "reporter_country")) {
    if (cc %in% names(dt)) {
      raw_vals <- normalize_term(dt[[cc]])
      idx <- match(raw_vals, country_map$country)
      mapped_vals <- country_map$country_std[idx]

      rep_dt <- data.table(
        quarter = qtr_id,
        table_name = "DEMO",
        variable = cc,
        raw_value = raw_vals,
        in_dict = !is.na(idx)
      )[!is.na(raw_value) & !in_dict,
        .N,
        by = .(quarter, table_name, variable, raw_value)
      ][order(-N)]

      country_reports[[length(country_reports) + 1L]] <- rep_dt
      set(dt, j = cc, value = fifelse(!is.na(idx), mapped_vals, raw_vals))
    }
  }

  if ("occp_cod" %in% names(dt)) {
    dt[, occp_cod := toupper(occp_cod)]
    dt[!occp_cod %chin% c("MD", "CN", "OT", "PH", "HP", "LW", "RN"), occp_cod := NA_character_]
  }

  if ("rept_cod" %in% names(dt)) {
    dt[, rept_cod := toupper(rept_cod)]
    dt[rept_cod %chin% c("30DAY", "5DAY"), rept_cod := "EXP"]
  }

  for (col_name in intersect(c("fda_dt", "rept_dt", "mfr_dt", "init_fda_dt", "event_dt"), names(dt))) {
    set(dt, j = col_name, value = validate_faers_date(dt[[col_name]], max_date))
  }

  drop_cols <- intersect(
    c(
      "age", "age_cod", "age_grp", "age_num", "age_unit",
      "wt", "wt_cod", "wt_num", "wt_unit", "wt_corrector"
    ),
    names(dt)
  )
  if (length(drop_cols)) dt[, (drop_cols) := NULL]

  if ("age_grp_std" %in% names(dt)) setnames(dt, "age_grp_std", "age_grp")

  list(
    data = unique(dt),
    country_unresolved = safe_rbind_reports(country_reports)
  )
}

# Clean one REAC quarter: standardize pt and drug_rec_act, drop rows without pt.
standardize_reac <- function(dt, pt_dict, qtr_id) {
  setDT(dt)
  dt <- unique(dt)

  out1 <- standardize_pt_column(dt, "pt", pt_dict, qtr_id, "REAC")
  dt <- out1$data

  pt_reports <- list(out1$unresolved)

  if ("drug_rec_act" %in% names(dt)) {
    out2 <- standardize_pt_column(dt, "drug_rec_act", pt_dict, qtr_id, "REAC")
    dt <- out2$data
    pt_reports[[length(pt_reports) + 1L]] <- out2$unresolved
  }

  dt <- dt[!is.na(pt)]
  list(data = unique(dt), pt_unresolved = safe_rbind_reports(pt_reports))
}

# Clean one INDI quarter: standardize indi_pt, drop rows without it.
standardize_indi <- function(dt, pt_dict, qtr_id) {
  setDT(dt)
  dt <- unique(dt)

  out <- standardize_pt_column(dt, "indi_pt", pt_dict, qtr_id, "INDI")
  dt <- out$data[!is.na(indi_pt)]

  list(data = unique(dt), pt_unresolved = out$unresolved)
}

# Clean one OUTC quarter: upper-case outc_cod, drop rows without it.
standardize_outc <- function(dt) {
  setDT(dt)
  dt <- unique(dt)

  if ("outc_cod" %in% names(dt)) {
    dt[, outc_cod := toupper(normalize_text(outc_cod))]
  }

  unique(dt[!is.na(outc_cod)])
}

# Clean one RPSR quarter: upper-case rpsr_cod.
standardize_rpsr <- function(dt) {
  setDT(dt)
  dt <- unique(dt)

  if ("rpsr_cod" %in% names(dt)) {
    dt[, rpsr_cod := toupper(normalize_text(rpsr_cod))]
  }

  unique(dt)
}

# Clean one DELETED quarter: normalized, non-missing caseids.
standardize_deleted <- function(dt) {
  setDT(dt)
  dt <- unique(dt)
  if ("caseid" %in% names(dt)) dt[, caseid := normalize_text(caseid)]
  unique(dt[!is.na(caseid)])
}

# Clean one staged DRUG quarter and split it into DRUG (substance, role_cod,
# trial flag) and DRUG_INFO (route, dose, dechal/rechal, lot, ...).
standardize_drug_and_info <- function(dt, drug_dict, route_map, dose_form_map, dose_freq_map,
                                      route_form_map, max_exp_date, qtr_id) {
  setDT(dt)
  dt <- unique(dt)

  expected_cols <- c(
    "primaryid", "drug_seq", "role_cod", "drugname", "prod_ai", "val_vbm", "route",
    "dose_vbm", "dechal", "rechal", "lot_num", "nda_num", "exp_dt", "dose_form",
    "dose_freq", "cum_dose_unit", "cum_dose_chr", "dose_amt", "dose_unit", "quarter"
  )
  missing_cols <- setdiff(expected_cols, names(dt))
  if (length(missing_cols)) {
    message(sprintf(
      "DRUG %s missing columns: %s",
      qtr_id,
      paste(missing_cols, collapse = ", ")
    ))
    for (j in missing_cols) dt[, (j) := NA_character_]
  }
  ensure_columns(dt, expected_cols, fill = NA_character_)

  dt[, quarter := fifelse(is.na(quarter) | quarter == "", qtr_id, quarter)]

  for (j in intersect(
    c(
      "primaryid", "drug_seq", "role_cod", "drugname", "prod_ai", "val_vbm", "route",
      "dose_vbm", "dechal", "rechal", "lot_num", "nda_num", "exp_dt", "dose_form",
      "dose_freq", "cum_dose_unit", "cum_dose_chr", "dose_amt", "dose_unit", "quarter"
    ),
    names(dt)
  )) {
    set(dt, j = j, value = normalize_text(dt[[j]]))
  }

  dt[, drugname := normalize_drugname(drugname)]
  idx_drug <- match(dt$drugname, drug_dict$drugname)
  dt[, substance_raw := drug_dict$substance[idx_drug]]

  # Names the dictionary leaves without a substance: combination names ("a\b",
  # "a + b", "a; b") map each ingredient; then names with FDA's "?"
  # placeholder try plausible replacements.
  no_sub <- which(is.na(dt$substance_raw))
  if (length(no_sub)) {
    combo <- map_combination_drugnames(dt$drugname[no_sub], drug_dict)
    set(dt, i = no_sub, j = "substance_raw", value = combo)
  }
  no_sub <- which(is.na(dt$substance_raw))
  if (length(no_sub)) {
    qmark <- map_question_mark_drugnames(dt$drugname[no_sub], drug_dict)
    set(dt, i = no_sub, j = "substance_raw", value = qmark)
  }

  # Unresolved: any drugname left without a substance, whether it is missing
  # from the dictionary or listed there without one.
  drug_unresolved <- data.table(
    quarter = qtr_id,
    table_name = "DRUG",
    raw_drugname = dt$drugname,
    reason = fifelse(is.na(idx_drug), "not_in_dict", "no_substance"),
    resolved = !is.na(dt$substance_raw)
  )[
    !is.na(raw_drugname) & !resolved,
    .N,
    by = .(quarter, table_name, raw_drugname, reason)
  ][order(-N)]

  drugname_counts <- dt[!is.na(drugname), .N, by = drugname][, quarter := qtr_id]

  dt[, trial := grepl(", trial$", substance_raw)]
  dt[, substance_raw := sub(", trial$", "", substance_raw)]
  dt[, substance_raw := normalize_term(substance_raw)]

  if ("role_cod" %in% names(dt)) {
    dt[, role_cod := toupper(role_cod)]
    dt[!role_cod %chin% c("PS", "SS", "C", "I"), role_cod := NA_character_]
  }

  route_unresolved <- data.table()
  if ("route" %in% names(dt)) {
    raw_route <- normalize_term(dt$route)
    idx_route <- match(raw_route, route_map$source)
    dt[, route_st := route_map$target[idx_route]]

    route_unresolved <- data.table(
      quarter = qtr_id,
      table_name = "DRUG_INFO",
      variable = "route",
      raw_value = raw_route,
      in_dict = !is.na(idx_route)
    )[
      !is.na(raw_value) & !in_dict,
      .N,
      by = .(quarter, table_name, variable, raw_value)
    ][order(-N)]
  } else {
    dt[, route_st := NA_character_]
  }

  dose_form_unresolved <- data.table()
  if ("dose_form" %in% names(dt)) {
    raw_df <- normalize_term(dt$dose_form)
    idx_df <- match(raw_df, dose_form_map$source)
    dt[, dose_form_st := dose_form_map$target[idx_df]]

    dose_form_unresolved <- data.table(
      quarter = qtr_id,
      table_name = "DRUG_INFO",
      variable = "dose_form",
      raw_value = raw_df,
      in_dict = !is.na(idx_df)
    )[
      !is.na(raw_value) & !in_dict,
      .N,
      by = .(quarter, table_name, variable, raw_value)
    ][order(-N)]
  } else {
    dt[, dose_form_st := NA_character_]
  }

  dose_freq_unresolved <- data.table()
  if ("dose_freq" %in% names(dt)) {
    raw_dq <- normalize_term(dt$dose_freq)
    idx_dq <- match(raw_dq, dose_freq_map$source)
    dt[, dose_freq_st := dose_freq_map$target[idx_dq]]

    dose_freq_unresolved <- data.table(
      quarter = qtr_id,
      table_name = "DRUG_INFO",
      variable = "dose_freq",
      raw_value = raw_dq,
      in_dict = !is.na(idx_dq)
    )[
      !is.na(raw_value) & !in_dict,
      .N,
      by = .(quarter, table_name, variable, raw_value)
    ][order(-N)]
  } else {
    dt[, dose_freq_st := NA_character_]
  }

  # Final route: route_plus for a known (dose form, route) combination;
  # otherwise route_st, or the dose form's route when route_st is missing.
  route_key <- fifelse(dt$route_st %chin% "unknown", NA_character_, dt$route_st)
  if (nrow(route_form_map) > 0L) {
    rf_key <- paste(route_form_map$dose_form_st, route_form_map$route_st, sep = "\r")
    idx_combo <- match(paste(dt$dose_form_st, route_key, sep = "\r"), rf_key)
    idx_form <- match(paste(dt$dose_form_st, NA_character_, sep = "\r"), rf_key)
    route_form_only <- route_form_map$route_plus[idx_form]
    dt[, route_clean := fifelse(
      !is.na(idx_combo),
      route_form_map$route_plus[idx_combo],
      fcoalesce(route_key, route_form_only)
    )]
  } else {
    dt[, route_clean := route_key]
  }

  for (cc in intersect(c("dechal", "rechal"), names(dt))) {
    dt[, (cc) := toupper(get(cc))]
    dt[!get(cc) %chin% c("Y", "N", "D"), (cc) := NA_character_]
  }

  if ("exp_dt" %in% names(dt)) {
    dt[, exp_dt := validate_faers_date(exp_dt, max_exp_date)]
  }

  drug_info <- dt[, .(
    primaryid, drug_seq, val_vbm,
    route = route_clean,
    dose_vbm, cum_dose_unit, cum_dose_chr, dose_amt, dose_unit,
    dose_form = dose_form_st, dose_freq = dose_freq_st,
    dechal, rechal, lot_num, nda_num, exp_dt, quarter
  )]
  drug_info <- unique(drug_info)

  drug_core <- dt[, .(
    primaryid, drug_seq, role_cod, drugname, prod_ai,
    substance_raw, trial, quarter
  )]

  multi <- drug_core[!is.na(substance_raw) & grepl(";", substance_raw, fixed = TRUE)]
  one <- drug_core[is.na(substance_raw) | !grepl(";", substance_raw, fixed = TRUE)]

  if (nrow(multi) > 0L) {
    multi <- multi[, .(
      substance = trimws(unlist(strsplit(substance_raw, ";", fixed = TRUE)))
    ), by = .(primaryid, drug_seq, role_cod, drugname, prod_ai, trial, quarter)]
  } else {
    multi <- data.table(
      primaryid = character(), drug_seq = character(), role_cod = character(),
      drugname = character(), prod_ai = character(), trial = logical(),
      quarter = character(), substance = character()
    )
  }

  if (nrow(one) > 0L) {
    one <- one[, .(
      primaryid, drug_seq, role_cod, drugname, prod_ai, trial, quarter,
      substance = substance_raw
    )]
  } else {
    one <- data.table(
      primaryid = character(), drug_seq = character(), role_cod = character(),
      drugname = character(), prod_ai = character(), trial = logical(),
      quarter = character(), substance = character()
    )
  }

  drug_clean <- rbindlist(list(multi, one), fill = TRUE, use.names = TRUE)
  drug_clean[, substance := normalize_term(substance)]
  drug_clean <- unique(drug_clean)

  list(
    drug = drug_clean,
    drug_info = drug_info,
    drug_unresolved = drug_unresolved,
    drugname_counts = drugname_counts,
    route_unresolved = route_unresolved,
    dose_form_unresolved = dose_form_unresolved,
    dose_freq_unresolved = dose_freq_unresolved
  )
}

# Clean one THER quarter: validate dates, compute duration, fill missing
# start/end dates, compute time_to_onset from DEMO event_dt.
standardize_ther <- function(dt, demo_dt, max_date) {
  setDT(dt)
  dt <- unique(dt)

  for (j in intersect(c("primaryid", "drug_seq", "start_dt", "end_dt", "dur", "dur_cod", "quarter"), names(dt))) {
    set(dt, j = j, value = normalize_text(dt[[j]]))
  }

  dt[, start_dt := validate_faers_date(start_dt, max_date)]
  dt[, end_dt := validate_faers_date(end_dt, max_date)]

  dt[, dur_num := suppressWarnings(as.numeric(dur))]
  dt[, dur_code := toupper(dur_cod)]

  dur_factor <- c(
    YR = 365,
    MON = 30.41667,
    WK = 7,
    DAY = 1,
    HR = 1 / 24,
    MIN = 1 / (24 * 60),
    SEC = 1 / (24 * 60 * 60)
  )

  dt[, dur_in_days_from_unit := abs(dur_num) * unname(dur_factor[dur_code])]
  dt[!(dur_code %chin% names(dur_factor)), dur_in_days_from_unit := NA_real_]
  dt[dur_in_days_from_unit > 50 * 365, dur_in_days_from_unit := NA_real_]

  start_d <- faers8_to_date(dt$start_dt)
  end_d <- faers8_to_date(dt$end_dt)

  dur_from_dates <- as.numeric(end_d - start_d) + 1
  dur_from_dates[dur_from_dates < 0] <- NA_real_

  dt[, dur_in_days := fifelse(!is.na(dur_from_dates), dur_from_dates, dur_in_days_from_unit)]

  fill_start_idx <- is.na(dt$start_dt) & !is.na(dt$end_dt) & nchar(dt$end_dt) == 8L & !is.na(dt$dur_in_days)
  if (any(fill_start_idx)) {
    dur_fill <- as.integer(round(dt$dur_in_days[fill_start_idx]))
    new_start <- as.character(format(end_d[fill_start_idx] - (dur_fill - 1L), "%Y%m%d"))
    dt[fill_start_idx, start_dt := new_start]
  }

  fill_end_idx <- is.na(dt$end_dt) & !is.na(dt$start_dt) & nchar(dt$start_dt) == 8L & !is.na(dt$dur_in_days)
  if (any(fill_end_idx)) {
    dur_fill <- as.integer(round(dt$dur_in_days[fill_end_idx]))
    start_d2 <- faers8_to_date(dt$start_dt[fill_end_idx])
    new_end <- as.character(format(start_d2 + (dur_fill - 1L), "%Y%m%d"))
    dt[fill_end_idx, end_dt := new_end]
  }

  event_map <- unique(demo_dt[, .(primaryid, event_dt)])
  setkey(event_map, primaryid)
  setkey(dt, primaryid)
  dt <- event_map[dt]

  event_d <- faers8_to_date(dt$event_dt)
  start_d3 <- faers8_to_date(dt$start_dt)

  dt[, time_to_onset := as.numeric(event_d - start_d3) + 1]
  dt[is.na(time_to_onset), time_to_onset := NA_real_]
  dt[time_to_onset <= 0 & !is.na(event_dt) & as.integer(event_dt) <= 20121231L, time_to_onset := NA_real_]

  drop_cols <- intersect(c("dur", "dur_cod", "dur_num", "dur_code", "dur_in_days_from_unit"), names(dt))
  if (length(drop_cols)) dt[, (drop_cols) := NULL]

  unique(dt)
}

# ------------------------------- reports ------------------------------------- #

# Write an unresolved-terms report sorted by frequency (an empty file if there
# is nothing to report).
write_report <- function(dt, path) {
  if (is.null(dt) || nrow(dt) == 0L) {
    file.create(path)
  } else {
    fwrite(dt[order(-N)], path)
  }
  invisible(path)
}

# Collapse a quarter-level unresolved-terms report across quarters: N is summed
# over all quarters, with the number of quarters and the first/last quarter in
# which each term appears.
cumulate_report <- function(dt) {
  if (is.null(dt) || nrow(dt) == 0L) {
    return(data.table())
  }
  by_cols <- setdiff(names(dt), c("quarter", "N"))
  dt[, .(
    N = sum(N),
    n_quarters = uniqueN(quarter),
    first_quarter = min(quarter),
    last_quarter = max(quarter)
  ), by = by_cols]
}
