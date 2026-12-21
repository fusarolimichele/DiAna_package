test_that("DiAna imports PVomega using its declared package name", {
  imports <- strsplit(packageDescription("DiAna", fields = "Imports"), ",")[[1]]
  packages <- sub("[[:space:]]*[(].*$", "", trimws(imports))
  expect_true("PVomega" %in% packages)
  expect_false("pvOmega" %in% packages)
})

test_that("omega_analysis agrees with PVomega for a joint exposure with events", {
  # Eight reports cover all combinations of two drugs and one event.
  drugs <- data.frame(
    primaryid = c(1, 2, 3, 4, 1, 2, 5, 6),
    substance = rep(c("drug_a", "drug_b"), each = 4)
  )
  reactions <- data.frame(
    primaryid = 1:8,
    pt = rep(c("event", "other"), 4)
  )

  result <- omega_analysis(
    "drug_a", "drug_b", "event",
    temp_drug = drugs, temp_reac = reactions
  )
  expected <- PVomega::omega_from_counts(
    n111 = 1, n11. = 2, n1.1 = 2, n.11 = 2,
    n1.. = 4, n.1. = 4, n..1 = 4, n... = 8
  )

  expect_equal(result$n111, 1)
  expect_equal(result$omega, expected$omega)
  expect_equal(result$omega_lower, expected$omega_lower)
  expect_equal(result$omega_upper, expected$omega_upper)
})
