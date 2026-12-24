# ------------------------------------------------------------------------------
# Helpers for 07_compare_productions.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions that read
# settings (thresholds, folders, ids) defined in the script say so.
# ------------------------------------------------------------------------------

# -------------------------------- productions -------------------------------- #

# The quarter of a production: 25Q4 for both 25Q4 and 25Q4_old.
production_quarter <- function(label) substr(label, 1L, 4L)

# The two productions to compare, oldest first. NULLs are filled with the two
# latest folders of LEGACY_ROOT, ignoring those with a suffix (e.g. 25Q4_old),
# which are compared only when named.
choose_productions <- function(previous, current) {
  available <- sort(grep("^[0-9]{2}Q[1-4](_.+)?$", list.dirs(LEGACY_ROOT, full.names = FALSE,
                                                             recursive = FALSE), value = TRUE))
  found <- available[available == production_quarter(available)]
  if (is.null(current)) current <- if (length(found)) max(found) else NA_character_
  if (is.null(previous)) {
    older <- found[found < current]
    previous <- if (length(older)) max(older) else NA_character_
  }
  missing <- setdiff(c(previous, current), available)
  if (length(missing)) {
    fail("Two productions are needed in %s, as folders named like 25Q4 or 25Q4_old. Found: %s.",
         LEGACY_ROOT, if (length(available)) paste(available, collapse = ", ") else "none")
  }
  if (previous == current) fail("%s cannot be compared with itself.", previous)
  if (production_quarter(previous) > production_quarter(current)) {
    fail("%s is not older than %s.", previous, current)
  }
  c(previous, current)
}

list_production_tables <- function(dir) {
  files <- list.files(dir, pattern = "\\.(rds|parquet)$", ignore.case = TRUE)
  sort(unique(toupper(tools::file_path_sans_ext(files))))
}

# Give access to a table one column at a time: get() the values, get_id() an id
# as a number (much lighter than text), get_na() only whether each value is
# missing. Parquet columns are read when asked for; an RDS has to be read whole.
open_table <- function(dir, tbl) {
  pq <- file.path(dir, paste0(tbl, ".parquet"))
  if (file.exists(pq)) {
    schema <- open_dataset(pq)$schema
    column <- function(col) read_parquet(pq, col_select = all_of(col), as_data_frame = FALSE)[[col]]
    return(list(
      cols   = schema$names,
      types  = vapply(schema$names, function(col) simple_type(schema$GetFieldByName(col)$type$ToString()), ""),
      get    = function(col) as.vector(column(col)),
      get_id = function(col) as.vector(column(col)$cast(float64())),
      get_na = function(col) as.vector(call_function("is_null", column(col)))
    ))
  }
  dt <- readRDS(file.path(dir, paste0(tbl, ".rds")))
  list(
    cols   = names(dt),
    types  = vapply(dt, function(x) simple_type(class(x)[1]), ""),
    get    = function(col) dt[[col]],
    get_id = function(col) as.numeric(as.character(dt[[col]])),
    get_na = function(col) is.na(dt[[col]])
  )
}

# text / number / logical, so that harmless differences (factor vs character,
# integer vs double) are not reported.
simple_type <- function(x) {
  if (grepl("^(dictionary|string|large_string|character|factor|ordered)", x)) return("text")
  if (grepl("^(int|uint|double|float|numeric)", x)) return("number")
  if (grepl("^(bool|logical)", x)) return("logical")
  x
}

# ---------------------------------- checks ----------------------------------- #

# Collects the result of every check, in order.
new_checks <- function() {
  env <- new.env()
  env$rows <- data.table(status = character(), area = character(),
                         check = character(), detail = character())
  env
}

# Record a check and print it. Updates script state: checks.
add_check <- function(status, area, check, detail = "") {
  stopifnot(status %in% c("PROBLEM", "CHECK", "OK", "INFO"))
  checks$rows <- rbindlist(list(checks$rows, data.table(
    status = status, area = area, check = check, detail = detail
  )))
  message(sprintf("  %-8s %s: %s%s", status, area, check,
                  if (nzchar(detail)) paste0(" - ", detail) else ""))
}

fmt_n <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)
fmt_pct <- function(x) paste0(format(round(x, 2), nsmall = 2, trim = TRUE), "%")
some <- function(x, n = 10L) {
  paste0(paste(head(x, n), collapse = ", "), if (length(x) > n) sprintf(" and %d more", length(x) - n) else "")
}

# Things (tables, columns) that are in only one of the productions.
compare_sets <- function(area, what, prev, curr) {
  gone <- setdiff(prev, curr)
  new  <- setdiff(curr, prev)
  if (length(gone)) add_check("PROBLEM", area, paste(what, "missing in the current production"), some(gone))
  if (length(new))  add_check("CHECK", area, paste(what, "new in the current production"), some(new))
  if (!length(gone) && !length(new)) add_check("OK", area, paste("all", what, "are in both"))
}

# -------------------------------- dictionaries ------------------------------- #

compare_dictionaries <- function(prev_dir, curr_dir) {
  paths <- file.path(c(prev_dir, curr_dir), "dictionary_versions.csv")
  if (!all(file.exists(paths))) {
    add_check("INFO", "dictionaries", "not compared", "dictionary_versions.csv is not in both productions")
    return(invisible(NULL))
  }
  both <- lapply(paths, fread, colClasses = "character", na.strings = "")
  cmp <- merge(both[[1]][, .(dictionary, version, sha256)],
               both[[2]][, .(dictionary, version, sha256)],
               by = "dictionary", all = TRUE, suffixes = c("_prev", "_curr"))
  changed <- cmp[is.na(sha256_prev) | is.na(sha256_curr) | sha256_prev != sha256_curr]
  if (nrow(changed)) {
    changed[, label := dictionary]
    changed[version_prev != version_curr,
            label := sprintf("%s (%s to %s)", dictionary, version_prev, version_curr)]
    add_check("INFO", "dictionaries", "changed, so some standardized values will differ",
              some(changed$label))
  } else {
    add_check("INFO", "dictionaries", "unchanged")
  }
  invisible(changed)
}

# ----------------------------- quarters and reports -------------------------- #

# One row per report: primaryid, caseid and quarter.
load_report_keys <- function(prev_dir, curr_dir) {
  load_one <- function(dir) {
    supp <- open_table(dir, "DEMO_SUPP")
    if (!all(c("caseid", "quarter") %in% supp$cols)) fail("DEMO_SUPP in %s has no caseid or quarter.", dir)
    dt <- data.table(primaryid = supp$get_id("primaryid"), caseid = supp$get_id("caseid"),
                     quarter = as.character(supp$get("quarter")))
    dt <- dt[!duplicated(primaryid)]
    # caseid can be missing (one report of 04Q1 has none)
    if (anyNA(dt$primaryid) || anyNA(dt$quarter)) fail("Some reports in %s have no primaryid or quarter.", dir)
    dt
  }
  list(prev = load_one(prev_dir), curr = load_one(curr_dir))
}

# Which of the reports `gone` have a manufacturer report number (mfr_num and
# mfr_sndr) that another report of the current production has.
# Uses script settings: CURR_DIR, PREV_DIR.
same_mfr_report <- function(gone_ids) {
  prev <- open_table(PREV_DIR, "DEMO_SUPP")
  curr <- open_table(CURR_DIR, "DEMO_SUPP")
  if (!length(gone_ids) || !all(c("mfr_num", "mfr_sndr") %in% intersect(prev$cols, curr$cols))) {
    return(rep(FALSE, length(gone_ids)))
  }
  row <- match(gone_ids, prev$get_id("primaryid"))
  num <- prev$get("mfr_num")[row]
  sender <- prev$get("mfr_sndr")[row]
  curr_num <- curr$get("mfr_num")
  hit <- which(!is.na(curr_num) & curr_num %chin% num)
  curr_key <- paste(curr_num[hit], curr$get("mfr_sndr")[hit], sep = "\r")
  !is.na(num) & !is.na(sender) & paste(num, sender, sep = "\r") %chin% curr_key
}

# All quarters from one to another, e.g. 25Q3, 25Q4, 26Q1.
quarter_sequence <- function(from, to) {
  number <- function(q) 4L * as.integer(substr(q, 1, 2)) + as.integer(substr(q, 4, 4)) - 1L
  i <- seq(number(from), number(to))
  sprintf("%02dQ%d", i %/% 4L, i %% 4L + 1L)
}

# Uses script settings: max_new_quarter_diff, max_quarter_gain, max_quarter_loss.
compare_quarters <- function(prev, curr, previous, current) {
  q <- merge(prev[, .(reports_previous = .N), by = quarter],
             curr[, .(reports_current = .N), by = quarter], by = "quarter", all = TRUE)
  setnafill(q, fill = 0L, cols = c("reports_previous", "reports_current"))
  q[, change_pct := fifelse(reports_previous > 0L,
                            round(100 * (reports_current - reports_previous) / reports_previous, 2), NA_real_)]
  setorder(q, quarter)

  for (side in c("previous", "current")) {
    label <- if (side == "previous") previous else current
    have <- q[get(paste0("reports_", side)) > 0L, quarter]
    last <- production_quarter(label)
    gaps <- setdiff(quarter_sequence(min(have), last), have)
    if (length(gaps)) {
      add_check("PROBLEM", "quarters", sprintf("missing in %s", label), some(gaps, 20L))
    } else {
      add_check("OK", "quarters", sprintf("%s has every quarter from %s to %s", label, min(have), last))
    }
    later <- have[have > last]
    if (length(later)) add_check("PROBLEM", "quarters", sprintf("%s contains later quarters", label), some(later))
  }

  previous_quarter <- production_quarter(previous)
  lost <- q[reports_previous > 0L & reports_current == 0L, quarter]
  if (length(lost)) add_check("PROBLEM", "quarters", "in the previous production but not in the current one", some(lost, 20L))
  late <- q[reports_previous == 0L & quarter <= previous_quarter, quarter]
  if (length(late)) {
    add_check("CHECK", "quarters", "older quarters added", paste0(some(late, 20L), ": the previous production was incomplete"))
  }

  old <- q[reports_previous > 0L & reports_current > 0L]
  shrunk <- old[change_pct < -max_quarter_loss]
  grown  <- old[change_pct > max_quarter_gain]
  if (nrow(shrunk)) {
    add_check("CHECK", "quarters", sprintf("lost more than %s%% of their reports", max_quarter_loss),
              some(shrunk[order(change_pct), sprintf("%s (%s%%)", quarter, change_pct)]))
  }
  if (nrow(grown)) {
    add_check("CHECK", "quarters", "older quarters gained reports",
              some(grown[order(-change_pct), sprintf("%s (+%s%%)", quarter, change_pct)]))
  }
  if (!nrow(shrunk) && !nrow(grown)) add_check("OK", "quarters", "older quarters changed as expected")

  added <- q[quarter > previous_quarter & reports_current > 0L]
  reference <- median(tail(q[quarter <= previous_quarter & reports_previous > 0L, reports_previous], 4L))
  for (i in seq_len(nrow(added))) {
    diff <- 100 * (added$reports_current[i] - reference) / reference
    add_check(if (abs(diff) > max_new_quarter_diff) "CHECK" else "OK", "quarters",
              sprintf("%s added", added$quarter[i]),
              sprintf("%s reports, %s%s vs the median of the last quarters",
                      fmt_n(added$reports_current[i]), if (diff >= 0) "+" else "", fmt_pct(diff)))
  }
  q[]
}

# Follow the reports of the previous production. Returns those that are gone
# without a known reason. A few always remain: their new version was dropped by
# 04 because it has no valid drug or reaction.
# Uses script settings: max_unexplained; and data_rds/DELETED when available.
compare_reports <- function(prev, curr) {
  gone <- prev[!primaryid %in% curr$primaryid]
  gone[, reason := NA_character_]
  gone[!is.na(caseid) & caseid %in% curr$caseid, reason := "newer version of the same case"]

  deleted <- load_table_file(RDS_ROOT, "DELETED")
  if (!is.null(deleted)) {
    gone[is.na(reason) & !is.na(caseid) & caseid %in% as.numeric(as.character(deleted$caseid)), reason := "deleted by FDA"]
  }
  open_i <- which(is.na(gone$reason))
  gone[open_i[same_mfr_report(gone$primaryid[open_i])], reason := "same manufacturer report number"]

  add_check("INFO", "reports", "in the previous production", fmt_n(nrow(prev)))
  add_check("INFO", "reports", "in the current production", fmt_n(nrow(curr)))
  counts <- gone[!is.na(reason), .N, by = reason][order(-N)]
  for (i in seq_len(nrow(counts))) {
    add_check("INFO", "reports", paste("gone:", counts$reason[i]), fmt_n(counts$N[i]))
  }
  left <- gone[is.na(reason)]
  pct <- 100 * nrow(left) / nrow(prev)
  add_check(if (pct > max_unexplained) "CHECK" else "OK", "reports", "gone without a known reason",
            sprintf("%s (%s)%s", fmt_n(nrow(left)), fmt_pct(pct),
                    if (is.null(deleted)) "; data_rds/DELETED not found, so deleted cases are counted here" else ""))
  left[, !"reason"]
}

# ----------------------------------- tables ---------------------------------- #

# Number of rows per value. unique()/match() rather than data.table grouping:
# free-text columns have millions of distinct values, which are slow to sort.
count_values <- function(x) {
  if (is.factor(x)) {
    n <- tabulate(x, nlevels(x))
    out <- data.table(value = c(levels(x), NA_character_), N = c(n, sum(is.na(x))))
    return(out[N > 0L])
  }
  if (is.numeric(x)) x <- signif(as.numeric(x), 10L)  # ignore rounding noise
  value <- unique(x)
  data.table(value = as.character(value), N = tabulate(match(x, value), length(value)))
}

# Values whose number of rows differs between x and y, with both numbers.
changed_values <- function(x, y) {
  a <- count_values(x)
  b <- count_values(y)
  in_b <- match(a$value, b$value)
  only_b <- setdiff(seq_len(nrow(b)), in_b)
  out <- data.table(
    value      = c(a$value, b$value[only_b]),
    N_previous = c(a$N, integer(length(only_b))),
    N_current  = c(fcoalesce(b$N[in_b], 0L), b$N[only_b])
  )
  out[, difference := N_current - N_previous]
  out[difference != 0L]
}

pct_missing <- function(x) if (length(x)) round(100 * mean(is.na(x)), 2) else NA_real_

# Compare one table: columns, link to DEMO, values on the reports that are in
# both productions, and completeness of the latest quarter. Columns are read one
# at a time to keep memory low.
# Uses script settings: CURR_DIR, free_text_columns, ids, max_missing_change, max_value_change,
# n_top_values, PREV_DIR.
compare_table <- function(tbl) {
  message(tbl)
  prev <- open_table(PREV_DIR, tbl)
  curr <- open_table(CURR_DIR, tbl)
  compare_sets(tbl, "columns", prev$cols, curr$cols)

  cols <- setdiff(intersect(prev$cols, curr$cols), c("primaryid", "drug_seq", "quarter"))
  retyped <- cols[prev$types[cols] != curr$types[cols]]
  if (length(retyped)) {
    add_check("PROBLEM", tbl, "column type changed",
              some(sprintf("%s (%s to %s)", retyped, prev$types[retyped], curr$types[retyped])))
  }

  # Rows as positions in ids, so that ids are matched only once
  prev_row <- match(prev$get_id("primaryid"), ids$primaryid)
  curr_row <- match(curr$get_id("primaryid"), ids$primaryid)
  n_reports <- function(row) sum(tabulate(row, nrow(ids)) > 0L)
  size <- data.table(table = tbl,
                     rows_previous = length(prev_row), rows_current = length(curr_row),
                     reports_previous = n_reports(prev_row), reports_current = n_reports(curr_row))
  if (tbl == "DEMO" && size$rows_current != size$reports_current) {
    add_check("PROBLEM", tbl, "more than one row per report", fmt_n(size$rows_current - size$reports_current))
  }
  orphans <- sum(!(ids$in_curr[curr_row] %in% TRUE))
  if (orphans) add_check("PROBLEM", tbl, "rows of reports that are not in DEMO_SUPP", fmt_n(orphans))

  prev_common <- which(ids$in_prev[prev_row] & ids$in_curr[prev_row])
  curr_common <- which(ids$in_prev[curr_row] & ids$in_curr[curr_row])
  prev_last   <- which(ids$prev_latest[prev_row])
  curr_last   <- which(ids$curr_latest[curr_row])
  rm(prev_row, curr_row)

  values <- list()
  missing <- list()
  for (col in cols) {
    if (col %in% free_text_columns) {
      missing[[col]] <- data.table(table = tbl, column = col,
                                   missing_pct_previous = round(100 * mean(prev$get_na(col)[prev_last]), 2),
                                   missing_pct_current  = round(100 * mean(curr$get_na(col)[curr_last]), 2))
      next
    }
    x <- prev$get(col)
    y <- curr$get(col)
    missing[[col]] <- data.table(table = tbl, column = col,
                                 missing_pct_previous = pct_missing(x[prev_last]),
                                 missing_pct_current  = pct_missing(y[curr_last]))
    cmp <- changed_values(x[prev_common], y[curr_common])
    rm(x, y)
    # Rows that lost their value or gained one, whichever is larger: at least
    # this many rows changed.
    changed <- max(cmp[difference > 0L, sum(difference)], -cmp[difference < 0L, sum(difference)])
    pct <- 100 * changed / max(length(prev_common), 1L)
    if (changed > 0L) {
      top <- head(cmp[order(-abs(difference))], n_top_values)
      values[[col]] <- data.table(table = tbl, column = col, column_changed_pct = round(pct, 3), top)
    }
    # New reports can turn older ones into duplicates, so these flags do change
    if (pct > max_value_change && !startsWith(col, "RB_duplicates")) {
      add_check("CHECK", tbl, sprintf("%s changed on reports in both productions", col),
                sprintf("at least %s of the rows; largest: %s", fmt_pct(pct),
                        some(top[, sprintf("%s (%+d)", substr(value, 1, 40), difference)], 3L)))
    }
  }

  missing <- rbindlist(missing)
  odd <- missing[abs(missing_pct_current - missing_pct_previous) > max_missing_change]
  if (nrow(odd)) {
    add_check("CHECK", tbl, "completeness of the latest quarter differs from the previous latest one",
              some(odd[, sprintf("%s missing %s%% to %s%%", column, missing_pct_previous, missing_pct_current)]))
  }
  flagged <- checks$rows[area == tbl & status %in% c("PROBLEM", "CHECK"), .N]
  if (!flagged) add_check("OK", tbl, "values and completeness are stable")
  invisible(gc())
  list(size = size, values = rbindlist(values), missing = missing)
}

# ----------------------------------- report ---------------------------------- #

write_comparison_report <- function(rows, previous, current, out_dir) {
  fwrite(rows, file.path(out_dir, "checks.csv"))
  n <- function(s) rows[status == s, .N]
  section <- function(title, dt) {
    if (!nrow(dt)) return(character())
    c("", title, strrep("-", nchar(title)),
      dt[, sprintf("%s: %s%s", area, check, ifelse(nzchar(detail), paste0(" - ", detail), ""))])
  }
  verdict <- if (n("PROBLEM")) {
    sprintf("%d problem(s) to fix before releasing %s.", n("PROBLEM"), current)
  } else if (n("CHECK")) {
    sprintf("No problems; %d point(s) to check before releasing %s.", n("CHECK"), current)
  } else {
    sprintf("No problems found: %s is consistent with %s.", current, previous)
  }
  lines <- c(
    sprintf("Production %s compared with %s", current, previous),
    format(Sys.time(), "%Y-%m-%d %H:%M"), "", verdict,
    section("Problems", rows[status == "PROBLEM"]),
    section("To check", rows[status == "CHECK"]),
    section("As expected", rows[status == "OK"]),
    section("For information", rows[status == "INFO"])
  )
  writeLines(lines, file.path(out_dir, "report.txt"), useBytes = TRUE)
  message("\n", verdict, "\nReport: ", file.path(out_dir, "report.txt"))
  invisible(lines)
}
