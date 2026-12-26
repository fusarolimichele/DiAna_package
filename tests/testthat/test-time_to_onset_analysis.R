test_that("Time to onset analysis works", {
  expect_equal(time_to_onset_analysis("skin care", "acne",
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther
  )$Q2, 13)
  expect_equal(time_to_onset_analysis("skin care",
    list("skin affection" = list("erythema", "skin irritation", "dry skin")),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1
  )$Q1, 8)
})

test_that("The AD test compares the cases with both reference groups", {
  res <- time_to_onset_analysis("adalimumab", "drug ineffective",
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1
  )
  # only the statistic is compared: the p-value comes from random permutations
  statistic <- function(x, y) twosamples::ad_test(x, y)[[1]]
  expect_equal(res$D_event[[1]], statistic(res$D_E[[1]], res$nD_E[[1]]))
  expect_equal(res$D_drug[[1]], statistic(res$D_E[[1]], res$D_nE[[1]]))
  expect_false(isTRUE(all.equal(res$D_drug[[1]], res$D_event[[1]])))
})

test_that("Time to onset analysis accepts complex queries", {
  expect_equal(time_to_onset_analysis(list("potential anti-acneic" = list("skin care", "adapalene")),
    list("skin irritated" = list("erythema", "skin irritation", "dry skin"), "acne" = "acne"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1
  )$Q2, list(15, 13))
})

test_that("Time to onset analysis works when the restriction parameter is specified", {
  expect_equal(time_to_onset_analysis(list("potential anti-acneic" = list("skin care", "adapalene")),
    list("skin irritated" = list("erythema", "skin irritation", "dry skin"), "acne" = "acne"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1,
    restriction = sample_Demo[sex == "F"]$primaryid
  )$Q2, list(13, 15))
})

test_that("Time to onset analysis works when using the KS test", {
  expect_equal(suppressWarnings(time_to_onset_analysis(list("potential anti-acneic" = list("skin care", "adapalene")),
    list("skin irritated" = list("erythema", "skin irritation", "dry skin"), "acne" = "acne"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1, test = "KS",
    restriction = sample_Demo[sex == "F"]$primaryid
  )$Q2), list(13, 15))
})

test_that("Time to onset analysis works when changing the max tto", {
  expect_equal(time_to_onset_analysis(list("potential anti-acneic" = list("skin care", "adapalene")),
    list("skin irritated" = list("erythema", "skin irritation", "dry skin"), "acne" = "acne"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1, max_TTO = 20,
    restriction = sample_Demo[sex == "F"]$primaryid
  )$Q2, list(15, 13))
})


test_that("Plot KS works", {
  expect_snapshot(t <- plot_KS(time_to_onset_analysis(list("potential anti-acneic" = list("skin care", "adapalene")),
    list("skin irritated" = list("erythema", "skin irritation", "dry skin")),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1, max_TTO = 20,
    restriction = sample_Demo[sex == "F"]$primaryid
  )))
})

test_that("Render TTO works", {
  expect_snapshot(t <- render_tto(time_to_onset_analysis(list("potential anti-acneic" = list("skin care", "adapalene")),
    list("skin irritated" = list("erythema", "skin irritation", "dry skin")),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_ther = sample_Ther, minimum_cases = 1,
    restriction = sample_Demo[sex == "F"]$primaryid
  )))
})

test_that("render_tto() nested and faceted plots build without errors", {
  pdf(NULL)
  on.exit(dev.off(), add = TRUE)
  tto <- time_to_onset_analysis(list("skin care", "adapalene"),
    list("erythema", "dry skin", "skin irritation"),
    temp_drug = sample_Drug, temp_reac = sample_Reac, temp_ther = sample_Ther
  )
  tto2 <- rbind(data.table::copy(tto)[, analysis := "a"], data.table::copy(tto)[, analysis := "b"])
  plots <- list(
    render_tto(tto2, nested = "analysis"),
    render_tto(tto2, nested = "analysis", nested_colors = c("black", "red"), facet_h = "event"),
    render_tto(tto, facet_v = "event")
  )
  for (p in plots) {
    expect_s3_class(p, "ggplot")
    expect_no_error(ggplot2::ggplot_build(p))
  }
})

test_that("The AD test is missing when there are no other reports to compare with", {
  # drug a: only with event a; event b: only with drug b
  drug <- data.table::data.table(primaryid = 1:8, drug_seq = 1, substance = rep(c("drug a", "drug b"), each = 4))
  reac <- data.table::data.table(primaryid = 1:8, pt = rep(c("event a", "event b"), c(6, 2)))
  ther <- data.table::data.table(primaryid = 1:8, drug_seq = 1, time_to_onset = c(1, 2, 3, 4, 50, 60, 70, 80))
  run <- function(d, r) {
    time_to_onset_analysis(d, r, temp_drug = drug, temp_reac = reac, temp_ther = ther, minimum_cases = 1)
  }
  res <- run("drug a", "event a")
  expect_true(is.na(res$D_drug[[1]]) && is.na(res$p_drug[[1]]))
  expect_false(is.na(res$p_event[[1]]))
  res <- run("drug b", "event b")
  expect_true(is.na(res$D_event[[1]]) && is.na(res$p_event[[1]]))
  expect_false(is.na(res$p_drug[[1]]))
})

test_that("render_tto() colors by the p-values that are available", {
  df <- data.frame(substance = letters[1:5], Q2 = 2, min = 1, max = 3)
  df$p_event <- list(0.01, 0.01, 0.01, 0.5, NA)
  df$p_drug <- list(0.01, 0.5, NA, NA, NA)
  expect_equal(render_tto(df)$data$color, c("red", "orange", "orange", "gray", "gray"))
})
