# ------------------------------------------------------------------------------
# Helpers for 05_deduplication.R
#
# Sourced by that script after helpers/config.R and helpers/utils.R. Functions
# that read settings (paths, overwrite flags, ...) defined in the script or in
# helpers/config.R say so; those must be defined before the function is called.
# ------------------------------------------------------------------------------

# Load all quarters of a data_master table (optionally only some columns; can
# add quarter from the file name).
# Uses script settings: MASTER_ROOT.
load_master_table <- function(tbl_name, cols = NULL, ensure_quarter = FALSE) {
  tbl_dir <- file.path(MASTER_ROOT, toupper(tbl_name))
  files <- list_quarter_files(tbl_dir, tbl_name, recursive = FALSE)
  
  parts <- vector("list", nrow(files))
  
  for (i in seq_len(nrow(files))) {
    dt <- read_parquet_dt(files$path[i], cols = cols)
    
    if (ensure_quarter && !("quarter" %in% names(dt))) {
      dt[, quarter := files$quarter[i]]
    }
    
    parts[[i]] <- dt
  }
  
  out <- rbindlist(parts, use.names = TRUE, fill = TRUE)
  setDT(out)
  out
}

# Make REAC$pt an ordered factor in MedDRA order, so order(pt) sorts like the
# old script.
# Uses script settings: MEDDRA_CSV, restore_pt_order_from_meddra.
restore_pt_order <- function(reac_dt) {
  assert_has_cols(reac_dt, c("primaryid", "pt"), "REAC")
  
  if (is.ordered(reac_dt$pt)) {
    return(reac_dt)
  }
  
  if (!restore_pt_order_from_meddra) {
    reac_dt[, pt := as.character(pt)]
    return(reac_dt)
  }
  
  if (!file.exists(MEDDRA_CSV)) {
    stop(
      "REAC$pt is not an ordered factor and MedDRA dictionary was not found at: ",
      MEDDRA_CSV,
      "\nEither provide the dictionary or set restore_pt_order_from_meddra <- FALSE.",
      call. = FALSE
    )
  }
  
  pt_levels <- load_meddra_pt_levels(MEDDRA_CSV)
  
  reac_dt[, pt := pt_factor(pt, pt_levels, "REAC pt")]
  reac_dt
}

# One row per report with the duplicate-detection fields: DEMO fields plus
# collapsed PTs and PS/SS/IC/suspected substances.
build_temp_table <- function(demo_view, reac_dt, drug_dt) {
  # Preserve the old ordering-and-collapse logic.
  temp_reac <- unique(
    reac_dt[order(pt)][
      ,
      .(pt = paste0(as.character(pt), collapse = "; ")),
      by = "primaryid"
    ]
  )
  
  temp_drug_PS <- unique(
    drug_dt[order(substance)][
      role_cod == "PS",
      .(PS = paste0(as.character(substance), collapse = "; ")),
      by = "primaryid"
    ]
  )
  
  temp_drug_SS <- unique(
    drug_dt[order(substance)][
      role_cod == "SS",
      .(SS = paste0(as.character(substance), collapse = "; ")),
      by = "primaryid"
    ]
  )
  
  temp_drug_IC <- unique(
    drug_dt[order(substance)][
      role_cod %in% c("I", "C"),
      .(IC = paste0(as.character(substance), collapse = "; ")),
      by = "primaryid"
    ]
  )
  
  temp_drug_suspected <- unique(
    drug_dt[order(substance)][
      role_cod %in% c("PS", "SS"),
      .(suspected = paste0(as.character(substance), collapse = "; ")),
      by = "primaryid"
    ]
  )
  
  setkey(demo_view, primaryid)
  setkey(temp_reac, primaryid)
  setkey(temp_drug_PS, primaryid)
  setkey(temp_drug_SS, primaryid)
  setkey(temp_drug_IC, primaryid)
  setkey(temp_drug_suspected, primaryid)
  
  temp <- temp_reac[
    temp_drug_suspected[
      temp_drug_IC[
        temp_drug_SS[
          temp_drug_PS[demo_view, on = "primaryid"],
          on = "primaryid"
        ],
        on = "primaryid"
      ],
      on = "primaryid"
    ],
    on = "primaryid"
  ]
  
  list(
    temp = temp[],
    counts = data.table(
      step = c(
        "temp_reac_primaryids",
        "temp_drug_PS_primaryids",
        "temp_drug_SS_primaryids",
        "temp_drug_IC_primaryids",
        "temp_drug_suspected_primaryids",
        "temp_rows"
      ),
      n_rows = c(
        nrow(temp_reac),
        nrow(temp_drug_PS),
        nrow(temp_drug_SS),
        nrow(temp_drug_IC),
        nrow(temp_drug_suspected),
        nrow(temp)
      )
    )
  )
}

# Flag reports that duplicate others on key_cols. Within each group the last
# report (by fda_dt) is kept (flag FALSE).
flag_duplicates <- function(temp, key_cols, flag_name) {
  assert_has_cols(temp, c("primaryid", "fda_dt", key_cols), paste0("temp for ", flag_name))
  
  # Preserve old behavior exactly:
  #   temp <- temp[order(fda_dt)]
  # This keeps base/data.table NA-last ordering semantics.
  temp <- copy(temp)
  temp <- temp[order(fda_dt)]
  
  # Preserve .GRP semantics, including grouping on NA values.
  temp_grouped <- temp[, DUP_ID := .GRP, by = key_cols]
  
  dup_sizes <- temp_grouped[, .N, by = "DUP_ID"]
  singlet_dup_ids <- dup_sizes[N == 1L, DUP_ID]
  
  singlets_pids <- temp_grouped[DUP_ID %in% singlet_dup_ids, primaryid]
  
  duplicates <- temp_grouped[!primaryid %chin% singlets_pids]
  
  duplicates_pids <- duplicates[
    duplicates[, .I[primaryid == last(primaryid)], by = "DUP_ID"]$V1,
    primaryid
  ]
  
  kept_pids <- c(singlets_pids, duplicates_pids)
  
  flags <- temp[, .(primaryid)]
  flags[, (flag_name) := !primaryid %chin% kept_pids]
  
  list(
    flags = flags[],
    counts = data.table(
      step = c(
        paste0(flag_name, "_groups"),
        paste0(flag_name, "_singlet_groups"),
        paste0(flag_name, "_duplicate_groups"),
        paste0(flag_name, "_singlet_primaryids"),
        paste0(flag_name, "_kept_duplicate_primaryids"),
        paste0(flag_name, "_flagged_true"),
        paste0(flag_name, "_flagged_false")
      ),
      n_rows = c(
        uniqueN(temp_grouped$DUP_ID),
        dup_sizes[N == 1L, .N],
        dup_sizes[N > 1L, .N],
        uniqueN(singlets_pids),
        uniqueN(duplicates_pids),
        sum(flags[[flag_name]]),
        sum(!flags[[flag_name]])
      )
    )
  )
}
