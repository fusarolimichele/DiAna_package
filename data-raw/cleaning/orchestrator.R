# ------------------------------------------------------------------------------
# Script: orchestrator.R
# Purpose:
#   Run the whole cleaning pipeline: each script in order, in its own R session,
#   stopping at the first one that fails. Review the settings in
#   config.yaml first.
#
# Usage (from the root of the DiAna package):
#   Rscript data-raw/cleaning/orchestrator.R [options]
#     --from 04   start from this step
#     --to 06b    stop after this step
#     --meddra    first rebuild the MedDRA table, for a new version
#     --plan      only show what would run
#
# Outputs (in logs/<date_time>/ of the data folder):
#   - <step>.log   messages of each script
#   - steps.csv    time and result of each step
#   - config.yaml  the settings used
#
# Notes:
#   - 03b runs twice: before 03 to apply the reviewed drug names, so that 03
#     uses them, and after it to refresh the counts and add the new names.
#   - 07 is skipped while there is only one production.
# ------------------------------------------------------------------------------

suppressPackageStartupMessages(library(data.table))
source(file.path("data-raw", "cleaning", "R", "helpers", "config.R"))
source(file.path(HELPERS_DIR, "utils.R"))

steps <- data.table(
  step = c("meddra", "01", "02", "03", "03", "03b", "04", "05", "06", "06b", "07"),
  script = c(
    "MedDRA_setup/meddra_from_msso.R", "R/01_download_faers.R", "R/02_ingest_faers.R",
    "R/03b_sync_drug_dictionary.R", "R/03_standardize_faers.R",
    "R/03b_sync_drug_dictionary.R", "R/04_finalize_faers.R", "R/05_deduplication.R",
    "R/06_merge_quarters.R", "R/06b_legacy_tables.R", "R/07_compare_productions.R"
  ),
  log = c("meddra", "01", "02", "03_before", "03", "03b", "04", "05", "06", "06b", "07")
)

# ------------------------------- options ------------------------------------- #

args <- commandArgs(trailingOnly = TRUE)
from <- "01"
to <- "07"
with_meddra <- plan_only <- FALSE
while (length(args)) {
  if (args[1] %in% c("--from", "--to")) {
    if (!args[2] %in% steps$step) {
      fail("%s needs a step: %s.", args[1], paste(unique(steps$step), collapse = ", "))
    }
    if (args[1] == "--from") from <- args[2] else to <- args[2]
    args <- args[-(1:2)]
  } else if (args[1] %in% c("--meddra", "--plan")) {
    if (args[1] == "--meddra") with_meddra <- TRUE else plan_only <- TRUE
    args <- args[-1]
  } else {
    fail("Unknown option %s. Use --from, --to, --meddra or --plan.", args[1])
  }
}
first <- match(from, steps$step)
last <- max(which(steps$step == to))
if (first > last) fail("--from %s comes after --to %s.", from, to)
todo <- steps[unique(c(if (with_meddra) 1L, first:last))]

# ------------------------------- checks -------------------------------------- #

# Later quarters left in the data folders would end up in this production
if (!is.null(last_quarter)) {
  found <- c(
    sub("^20", "", list.files(ASCII_ROOT)),
    unlist(lapply(c(STAGE_ROOT, CLEAN_ROOT), function(dir) {
      list_quarter_files(dir, allow_empty = TRUE)$quarter
    }))
  )
  later <- sort(unique(found[quarter_rank(found) > quarter_rank(last_quarter)]))
  if (length(later)) {
    fail(
      paste(
        "last_quarter is %s, but data_raw/faers_ascii, data_stage or data_clean",
        "also contain %s. Move those files away, or change last_quarter in %s."
      ),
      last_quarter, paste(later, collapse = ", "), CONFIG_PATH
    )
  }
}

message("Data folder: ", DATA_DIR)
message("Settings: ", CONFIG_PATH)
message("Last quarter: ", if (is.null(last_quarter)) "latest published" else last_quarter)
if (length(redo_quarters)) message("Quarters to redo: ", paste(redo_quarters, collapse = ", "))
message("Steps: ", paste(todo$script, collapse = "\n       "))

# ------------------------------- run ----------------------------------------- #

n_productions <- function() {
  length(grep("^[0-9]{2}Q[1-4]$", list.dirs(LEGACY_ROOT, full.names = FALSE, recursive = FALSE)))
}

# Run one script in a new R session, with its messages in log_file. Returns
# "ok", "ok, with warnings (see log)" or "failed".
run_script <- function(script, log_file) {
  code <- system2(file.path(R.home("bin"), "Rscript"), shQuote(file.path(CODE_DIR, script)),
    stdout = log_file, stderr = log_file
  )
  if (code != 0L) {
    return("failed")
  }
  text <- readLines(log_file, warn = FALSE)
  # Below "Warning message(s):", one warning per line, numbered if several
  warned <- unlist(lapply(grep("^Warning messages?:", text), function(i) {
    below <- text[seq_along(text) > i]
    if (startsWith(text[i], "Warning message:")) {
      return(below[1])
    }
    numbered <- grepl("^[0-9]+: |^ ", below)
    grep("^[0-9]+: ", below[cumsum(!numbered) == 0L], value = TRUE)
  }))
  if (any(!grepl("was built under R version", warned))) "ok, with warnings (see log)" else "ok"
}

if (!plan_only) {
  log_dir <- file.path(LOG_ROOT, format(Sys.time(), "%Y%m%d_%H%M%S"))
  dir_create_safe(log_dir)
  invisible(file.copy(CONFIG_PATH, file.path(log_dir, "config.yaml")))
  message("Logs: ", log_dir, "\n")

  # Ends by itself when this session ends
  if (Sys.info()[["sysname"]] == "Darwin") {
    system2("caffeinate", c("-i", "-w", Sys.getpid()), wait = FALSE)
  }

  done <- list()
  for (i in seq_len(nrow(todo))) {
    log_file <- file.path(log_dir, paste0(todo$log[i], ".log"))
    started <- Sys.time()
    message(sprintf("%s  %s", format(started, "%H:%M"), todo$script[i]))

    result <- if (todo$step[i] == "07" && n_productions() < 2L) {
      "skipped: only one production"
    } else {
      run_script(todo$script[i], log_file)
    }

    minutes <- round(as.numeric(difftime(Sys.time(), started, units = "mins")), 1)
    message(sprintf("       %s (%s min)", result, minutes))
    done[[i]] <- data.table(
      script = todo$script[i], started = format(started, "%Y-%m-%d %H:%M:%S"),
      minutes = minutes, result = result, log = basename(log_file)
    )
    fwrite(rbindlist(done), file.path(log_dir, "steps.csv"))

    if (result == "failed") {
      message("\nLast messages of ", todo$script[i], ":")
      message(paste0("  ", tail(readLines(log_file, warn = FALSE), 15L), collapse = "\n"))
      fail(
        "Stopped at %s. Full log: %s\nOnce fixed, resume with --from %s.",
        todo$script[i], log_file, todo$step[i]
      )
    }
  }

  # ------------------------------- what to look at --------------------------- #

  message("\nFinished.")
  if ("03" %in% todo$step) message("Terms to review: ", REPORT_ROOT)
  if (any(vapply(done, function(x) x$script == "R/07_compare_productions.R" && x$result != "skipped: only one production", NA))) {
    message(paste(tail(readLines(log_file, warn = FALSE), 2L), collapse = "\n"))
  }
}
