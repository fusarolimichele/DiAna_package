# ------------------------------------------------------------------------------
# Shared configuration, sourced first by every script: reads and checks the
# settings of config.yaml, and defines every folder and dictionary path and the
# code levels used by more than one script.
#
# Two locations:
#   CODE_DIR  data-raw/cleaning (scripts, manual_fix tables), tracked in git
#   DATA_DIR  the data and large dictionaries, outside the repository; set it
#             once per computer in ~/.Renviron (see README.md):
#               DIANA_CLEANING_DATA=/path/to/data
#
# Technical settings that only matter to one step (limits, manifest names, ...)
# stay in that step's script.
# ------------------------------------------------------------------------------

# --------------------------------- locations --------------------------------- #

# Scripts are run from the root of the DiAna package (where DiAna.Rproj is).
CODE_DIR    <- file.path("data-raw", "cleaning")
HELPERS_DIR <- file.path(CODE_DIR, "R", "helpers")

# To use other settings without editing config.yaml, set CONFIG_PATH to another
# file with the same settings.
CONFIG_PATH <- Sys.getenv("CONFIG_PATH", unset = "")
if (!nzchar(CONFIG_PATH)) CONFIG_PATH <- file.path(CODE_DIR, "config.yaml")

DATA_DIR <- sub("/+$", "", path.expand(Sys.getenv("DIANA_CLEANING_DATA")))
if (!nzchar(DATA_DIR)) {
  stop("DIANA_CLEANING_DATA is not set. Add the line\n",
       "  DIANA_CLEANING_DATA=/path/to/data\n",
       "to ~/.Renviron (usethis::edit_r_environ() opens it) and restart R.",
       call. = FALSE)
}
if (!dir.exists(DATA_DIR)) {
  stop("The data folder set in DIANA_CLEANING_DATA does not exist: ", DATA_DIR,
       call. = FALSE)
}

# --------------------------------- settings ---------------------------------- #

if (!file.exists(CONFIG_PATH)) stop("Settings file not found: ", CONFIG_PATH, call. = FALSE)
settings <- yaml::read_yaml(CONFIG_PATH)

local({
  # A misspelled or missing setting must not silently fall back to a default
  expected <- c("last_quarter", "redo_quarters", "check_scope", "standardize_scope",
                "overwrite_results", "output_format", "legacy_format", "compare_productions")
  unknown <- setdiff(names(settings), expected)
  absent  <- setdiff(expected, names(settings))
  problems <- c(
    if (length(unknown)) paste("unknown setting:", unknown),
    if (length(absent)) paste("missing setting:", absent)
  )

  is_quarter <- function(x) is.character(x) & grepl("^[0-9]{2}Q[1-4]$", x)
  one_of <- function(x, choices) is.character(x) && length(x) == 1L && x %in% choices
  check <- function(ok, message) if (!isTRUE(ok)) problems <<- c(problems, message)
  s <- settings
  if (!length(absent)) {
    check(is.null(s$last_quarter) || (length(s$last_quarter) == 1L && is_quarter(s$last_quarter)),
          "last_quarter must be null or a quarter like 25Q4")
    check(!length(s$redo_quarters) || all(is_quarter(s$redo_quarters)),
          "redo_quarters must be a list of quarters like [19Q3], or []")
    check(one_of(s$check_scope, c("new", "all", "none")) ||
            (length(s$check_scope) > 0L && all(is_quarter(s$check_scope))),
          "check_scope must be new, all, none or a list of quarters like [26Q1]")
    check(one_of(s$standardize_scope, c("changed", "all")), "standardize_scope must be changed or all")
    check(isTRUE(s$overwrite_results) || isFALSE(s$overwrite_results),
          "overwrite_results must be true or false")
    for (name in c("output_format", "legacy_format")) {
      check(one_of(s[[name]], c("rds", "parquet", "both")), paste(name, "must be rds, parquet or both"))
    }
    check(is.null(s$compare_productions) ||
            (length(s$compare_productions) == 2L && all(is_quarter(s$compare_productions))),
          "compare_productions must be null or two quarters like [25Q4, 26Q1]")
  }
  if (length(problems)) {
    stop("Check ", CONFIG_PATH, ":\n  ", paste(problems, collapse = "\n  "), call. = FALSE)
  }
})

last_quarter        <- settings$last_quarter
redo_quarters       <- as.character(settings$redo_quarters)
check_scope         <- settings$check_scope
standardize_scope   <- settings$standardize_scope
overwrite_results   <- settings$overwrite_results
output_format       <- settings$output_format
legacy_format       <- settings$legacy_format
compare_productions <- settings$compare_productions

# -------------------------------- data folders ------------------------------- #
# Each step reads the previous step's folder and writes its own.

RAW_DIR     <- file.path(DATA_DIR, "data_raw")             # 01: downloads
ZIP_DIR     <- file.path(RAW_DIR, "faers_zip")             # 01: FAERS zip files
ASCII_ROOT  <- file.path(RAW_DIR, "faers_ascii")           # 01: unzipped ASCII files
STAGE_ROOT  <- file.path(DATA_DIR, "data_stage")           # 02: staged parquet
CLEAN_ROOT  <- file.path(DATA_DIR, "data_clean")           # 03: standardized parquet
STATUS_ROOT <- file.path(CLEAN_ROOT, "status")             # 03: what each quarter was made from
REPORT_ROOT <- file.path(CLEAN_ROOT, "reports")            # 03, 03b: terms to review
MASTER_ROOT <- file.path(DATA_DIR, "data_master")          # 04-05: canonical layer
RDS_ROOT    <- file.path(DATA_DIR, "data_rds")             # 06: one file per table
LEGACY_ROOT <- file.path(DATA_DIR, "data_legacy")          # 06b: tables read by DiAna, one folder per production
COMPARE_DIR <- file.path(DATA_DIR, "comparison_productions") # 07: comparison reports
LOG_ROOT    <- file.path(DATA_DIR, "logs")                 # orchestrator: one folder per run

# Files written by 03 and read by later steps
STANDARDIZE_MANIFEST_CSV <- file.path(CLEAN_ROOT, "faers_standardize_manifest.csv")
DRUG_COUNTS_CSV          <- file.path(REPORT_ROOT, "drugname_counts_cumulative.csv")

# ---------------------- dictionaries tracked in git -------------------------- #

MANUAL_FIX_DIR    <- file.path(CODE_DIR, "external", "manual_fix")
PT_FIX_PATH       <- file.path(MANUAL_FIX_DIR, "pt_fixed.csv")
COUNTRIES_PATH    <- file.path(MANUAL_FIX_DIR, "countries.csv")
ROUTE_ST_PATH     <- file.path(MANUAL_FIX_DIR, "route_st.csv")
DOSE_FORM_ST_PATH <- file.path(MANUAL_FIX_DIR, "dose_form_st.csv")
DOSE_FREQ_ST_PATH <- file.path(MANUAL_FIX_DIR, "dose_freq_st.csv")
ROUTE_FORM_PATH   <- file.path(MANUAL_FIX_DIR, "route_form_st.csv")

# ---------------------- dictionaries in the data folder ---------------------- #

# MedDRA dictionary (';'-separated, with at least 'pt' and 'llt' columns), built
# by MedDRA_setup/meddra_from_msso.R from the MedAscii folder. Licensed: never put it in the repository.
MEDDRA_CSV <- file.path(DATA_DIR, "external", "MedDRA", "meddra.csv")
MSSO_ROOT  <- file.path(DATA_DIR, "external", "MedDRA")    # holds the MSSO release

# DiAna drug dictionary (published on OSF)
DIANA_DIR         <- file.path(DATA_DIR, "external", "DiAna_dictionary")
DIANA_PATH        <- file.path(DIANA_DIR, "drugnames_standardized.csv")
DIANA_EXPORT      <- file.path(DIANA_DIR, "DiAna_dictionary.csv")
DIANA_PATH_XLSX   <- file.path(DIANA_DIR, "drugnames_standardized.xlsx")
DIANA_EXPORT_XLSX <- file.path(DIANA_DIR, "DiAna_dictionary.xlsx")

# Working list of drug names under review (optional, see 03b)
DRUG_FIX_PATH <- file.path(DATA_DIR, "external", "manual_fix", "drug_fixed.csv")

# ----------------------------- dictionary versions --------------------------- #

# Hand-maintained list (one row per dictionary file, kept in git) and the
# record of what a run actually used, written by 03 with file checksums and
# copied into the release by 06/06b.
DICT_VERSIONS_CSV <- file.path(CODE_DIR, "external", "dictionary_versions.csv")
DICT_USED_CSV     <- file.path(CLEAN_ROOT, "dictionary_versions_used.csv")

# ------------------------------- shared settings ----------------------------- #

parquet_compression <- "zstd"

# Ordered factor levels (lowest to highest priority) used in the RDS outputs.
ROLE_COD_LEVELS <- c("C", "I", "SS", "PS")
OUTC_LEVELS     <- c("OT", "CA", "HO", "RI", "DS", "LT", "DE")
