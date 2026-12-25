# The three functions that take `restriction` as report IDs, on the sample data
run_da <- function(...) {
  disproportionality_analysis("oxycodone", "overdose",
    temp_drug = sample_Drug, temp_reac = sample_Reac, ...
  )
}
run_trend <- function(...) {
  disproportionality_trend("oxycodone", "overdose",
    temp_drug = sample_Drug, temp_reac = sample_Reac, temp_demo = sample_Demo,
    temp_demo_supp = sample_Demo_Supp, ...
  )
}
run_tto <- function(...) {
  time_to_onset_analysis("skin care", "acne",
    temp_drug = sample_Drug, temp_reac = sample_Reac, temp_ther = sample_Ther,
    minimum_cases = 1, ...
  )
}

test_that("By default there is no restriction: the entire database is analyzed", {
  everyone <- unique(sample_Demo$primaryid)
  expect_equal(run_da(), run_da(restriction = "none"))
  expect_equal(run_da(), run_da(restriction = everyone))
  expect_equal(run_da()[, D + nD_E + nD_nE], length(everyone))
  for (granularity in c("year", "quarter", "month")) {
    default <- run_trend(time_granularity = granularity)
    expect_equal(default, run_trend(time_granularity = granularity, restriction = "none"))
    expect_equal(default$TOT[nrow(default)], length(everyone))
  }
  # not the p-values, which come from random permutations
  cols <- c("D_E", "D_nE", "nD_E", "D_event", "D_drug")
  expect_equal(run_tto()[, ..cols], run_tto(restriction = "none")[, ..cols])
  expect_equal(run_tto()[, ..cols], run_tto(restriction = everyone)[, ..cols])
})

test_that("A restriction to a single report is applied", {
  case <- intersect(
    sample_Drug[substance == "oxycodone"]$primaryid,
    sample_Reac[pt == "overdose"]$primaryid
  )[1]
  expect_equal(unlist(run_da(restriction = case)[, .(D_E, D, E, nD_nE)], use.names = FALSE), c(1, 1, 1, 0))
  for (granularity in c("year", "quarter", "month")) {
    expect_equal(run_trend(restriction = case, time_granularity = granularity)$TOT, 1)
  }
  tto_case <- intersect(
    sample_Drug[substance == "skin care"][sample_Ther[!is.na(time_to_onset)], on = c("primaryid", "drug_seq"), nomatch = NULL]$primaryid,
    sample_Reac[pt == "acne"]$primaryid
  )[1]
  res <- run_tto(restriction = tto_case)
  expect_equal(res$n_cases_with_tto[[1]], 1)
  expect_length(res$D_nE[[1]], 0)
})

test_that("An empty or invalid restriction is an error", {
  empty <- sample_Demo[sex == "Male"]$primaryid # the codes are "M" and "F"
  for (run in list(run_da, run_trend, run_tto)) {
    expect_error(run(restriction = empty), "contains no reports")
    expect_error(run(restriction = NULL), "contains no reports")
    expect_error(run(restriction = NA), "contains no reports")
    expect_error(run(restriction = "None"), "must be \"none\" or a vector of report IDs")
  }
})
