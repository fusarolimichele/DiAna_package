test_that("Basic disproportionality on numbers work", {
  t <- disproportionality_comparison(100, 50, 3, 20000, print_results = FALSE)
  expect_equal(t$ROR, "13.05 (2.55-41.67)")
  expect_equal(t$PRR, "12.7 (4.02-40.14)")
  expect_equal(t$RRR, "12 (3.81-37.84)")
  expect_equal(t$IC, "2.22 (0.15-3.42)")
  expect_equal(t$IC_gamma, "2.08 (0.17-3.42)")
})

test_that("Errors in input to disproportionality comparison are correctly identified", {
  expect_error(disproportionality_comparison(100, 50, 1000, 20000), "The count of reports recording a drug cannot be lower than the count of reports recording the drug and the event. Please check the provided counts.")
  expect_error(disproportionality_comparison(10000, 50, 1000, 20000), "The count of reports recording an event cannot be lower than the count of reports recording the drug and the event. Please check the provided counts.")
  expect_error(disproportionality_comparison(100000, 50, 10, 20000), "The count of total reports cannot be lower than any other provided count. Please check the provided counts.")
})

test_that("Disproportionality on databases works on lists", {
  expect_equal(disproportionality_analysis("paracetamol", "nausea", sample_Drug, sample_Reac)$label_ROR, "1.57 (0.17-6.64) [2]")
  expect_equal(disproportionality_analysis(list("paracetamol", "infliximab"), "nausea", sample_Drug, sample_Reac)$label_ROR, c("1.57 (0.17-6.64) [2]", "0 (0-12.88) [0]"))
  expect_equal(disproportionality_analysis(list("paracetamol", "infliximab"), list("nausea", "injection site pain"), sample_Drug, sample_Reac)$label_ROR, c("1.57 (0.17-6.64) [2]", "0 (0-12.88) [0]", "0 (0-7.55) [0]", "0 (0-33.62) [0]"))
})
test_that("Disproportionality on databases works on lists of lists", {
  expect_equal(disproportionality_analysis(list("TNF-alpha inhibitors" = list("infliximab", "etanercept", "adalimumab")), list("nausea", "injection site pain"), sample_Drug, sample_Reac)$label_ROR, c("1.32 (0.25-4.53) [3]", "12.85 (3.19-54.43) [6]"))
  expect_equal(disproportionality_analysis(list("infliximab", "etanercept", "adalimumab"), list("malaise" = list("nausea", "vomiting", "abdominal discomfort", "malaise")), sample_Drug, sample_Reac)$label_ROR, c("2.8 (0.29-13.29) [2]", "1.96 (0.58-5.26) [5]", "1.31 (0.25-4.35) [3]"))
  expect_equal(disproportionality_analysis(list("TNF-alpha inhibitors" = list("infliximab", "etanercept", "adalimumab")), list("malaise" = list("nausea", "vomiting", "abdominal discomfort", "malaise")), sample_Drug, sample_Reac)$label_ROR, c("1.54 (0.61-3.41) [8]"))
})

test_that("Disproportionality on databases works with heterogeneous input in drug (and reac) selected", {
  t1 <- disproportionality_analysis(list("TNF-alpha inhibitors" = list("adalimumab", "etanercept", "infliximab"), "analgesics" = list("morphine", "paracetamol")), list("nausea", "injection site pain"), sample_Drug, sample_Reac)
  t2 <- disproportionality_analysis(list("adalimumab", "etanercept", "infliximab"), list("nausea", "injection site pain"), sample_Drug, sample_Reac)
  expect_equal(
    disproportionality_analysis(drug_selected = c("TNF-alpha inhibitors" = list("adalimumab", "etanercept", "infliximab"), "analgesics" = list("morphine", "paracetamol")), reac_selected = list("nausea", "injection site pain"), temp_d = sample_Drug, temp_r = sample_Reac),
    t1
  )
  expect_equal(
    disproportionality_analysis(drug_selected = c("TNF-alpha inhibitors" = list("adalimumab", "etanercept", "infliximab"), "analgesics" = c("morphine", "paracetamol")), reac_selected = list("nausea", "injection site pain"), temp_d = sample_Drug, temp_r = sample_Reac),
    t1
  )
  expect_equal(
    disproportionality_analysis(drug_selected = c("TNF-alpha inhibitors" = c("adalimumab", "etanercept", "infliximab"), "analgesics" = list("morphine", "paracetamol")), reac_selected = list("nausea", "injection site pain"), temp_d = sample_Drug, temp_r = sample_Reac),
    t1
  )
  expect_equal(
    disproportionality_analysis(drug_selected = c("TNF-alpha inhibitors" = list("adalimumab", "etanercept", "infliximab"), "analgesics" = c("morphine", "paracetamol")), reac_selected = list("nausea", "injection site pain"), temp_d = sample_Drug, temp_r = sample_Reac),
    t1
  )
  expect_equal(
    disproportionality_analysis(drug_selected = list("TNF-alpha inhibitors" = c("adalimumab", "etanercept", "infliximab"), "analgesics" = c("morphine", "paracetamol")), reac_selected = list("nausea", "injection site pain"), temp_d = sample_Drug, temp_r = sample_Reac),
    t1
  )
  expect_equal(
    disproportionality_analysis(drug_selected = c("adalimumab", "etanercept", "infliximab"), reac_selected = list("nausea", "injection site pain"), temp_d = sample_Drug, temp_r = sample_Reac),
    t2
  )
})


test_that("Disproportionality trend works", {
  expect_equal(
    disproportionality_trend("adalimumab", "injection site pain", temp_d = sample_Drug, temp_r = sample_Reac, temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp)$label_ROR,
    c(
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-961.99) [0]",
      "0 (0-149.6) [0]", "0 (0-118.09) [0]", "0 (0-44.13) [0]", "0 (0-48.96) [0]",
      "6 (0.11-78.2) [1]", "3.09 (0.06-27.03) [1]", "2.77 (0.05-22.81) [1]",
      "5.18 (0.51-27.54) [2]", "5.13 (0.51-27.07) [2]", "5.58 (0.55-29.36) [2]",
      "5.52 (0.55-28.9) [2]", "4.87 (0.49-24.59) [2]"
    )
  )
})

test_that("Disproportionality trend works with customized queries", {
  expect_equal(
    disproportionality_trend(list("adalimumab", "etanercept", "infliximab"), "injection site pain",
      temp_drug = sample_Drug, temp_reac = sample_Reac,
      temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp
    )$label_ROR,
    c(
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "Inf (0.22-Inf) [1]",
      "Inf (1.56-Inf) [2]", "Inf (1.32-Inf) [2]", "Inf (2.89-Inf) [3]",
      "Inf (3.05-Inf) [3]", "Inf (4.85-Inf) [4]", "9.93 (1.63-69.49) [4]",
      "13.44 (2.54-88.59) [5]", "13.32 (3.07-65.86) [6]", "13.97 (3.23-68.9) [6]",
      "15.52 (3.59-76.44) [6]", "15.99 (3.7-78.65) [6]", "12.85 (3.19-54.43) [6]"
    )
  )
  expect_equal(
    disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
      list("injection site pain", "injection site reaction", "injection site discomfort"),
      temp_drug = sample_Drug, temp_reac = sample_Reac,
      temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp
    )$label_ROR,
    c(
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "Inf (1.09-Inf) [2]", "Inf (1.27-Inf) [2]",
      "Inf (1.51-Inf) [2]", "Inf (1.6-Inf) [2]", "Inf (1.9-Inf) [2]",
      "Inf (3.86-Inf) [3]", "Inf (5.95-Inf) [4]", "Inf (4.89-Inf) [4]",
      "Inf (8.86-Inf) [6]", "Inf (9.24-Inf) [6]", "Inf (11.16-Inf) [7]",
      "18.25 (4.03-112.45) [7]", "22.5 (5.23-135.12) [8]", "20.87 (5.63-95.39) [9]",
      "21.8 (5.9-99.36) [9]", "19.33 (5.65-75.4) [9]", "19.87 (5.82-77.38) [9]",
      "16.62 (5.13-58.28) [9]"
    )
  )
})

test_that("Disproportionality trend works also in a incidental way", {
  expect_equal(
    disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
      list("injection site pain", "injection site reaction", "injection site discomfort"),
      temp_drug = sample_Drug, temp_reac = sample_Reac,
      temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp,
      cumulative = FALSE
    )$label_ROR,
    c(
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "Inf (0.6-Inf) [2]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "Inf (0.16-Inf) [1]",
      "Inf (0.16-Inf) [1]", "0 (0-Inf) [0]", "Inf (1.24-Inf) [2]",
      "0 (0-Inf) [0]", "Inf (0.16-Inf) [1]", "0 (0-18.33) [0]", "Inf (0.33-Inf) [1]",
      "23.23 (0.25-2115.95) [1]", "0 (0-Inf) [0]", "0 (0-1416.99) [0]",
      "0 (0-Inf) [0]", "0 (0-584.99) [0]"
    )
  )
})

test_that("Quarterly, monthly and yearly trends have the same final cumulative counts", {
  last_counts <- function(granularity, restriction) {
    res <- disproportionality_trend("oxycodone", "overdose",
      temp_drug = sample_Drug, temp_reac = sample_Reac,
      temp_demo = sample_Demo,
      temp_demo_supp = sample_Demo_Supp[, .(primaryid, quarter)],
      restriction = restriction, time_granularity = granularity
    )
    unlist(res[.N, .(TOT, D_E, D, E, nD_nE)])
  }
  males <- sample_Demo[sex == "M"]$primaryid
  for (restriction in list("none", males)) {
    by_year <- last_counts("year", restriction)
    expect_equal(by_year[["TOT"]], if (length(restriction) > 1) length(males) else nrow(sample_Demo))
    expect_equal(last_counts("quarter", restriction), by_year)
    expect_equal(last_counts("month", restriction), by_year)
  }
})

test_that("Quarterly trends do not modify the table passed as temp_demo_supp", {
  supp <- data.table::copy(sample_Demo_Supp)
  disproportionality_trend("oxycodone", "overdose",
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_demo = sample_Demo, temp_demo_supp = supp, time_granularity = "quarter"
  )
  expect_equal(names(supp), names(sample_Demo_Supp))
})

test_that("Disproportionality trend works also using quarters and months", {
  expect_equal(
    disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
      list("injection site pain", "injection site reaction", "injection site discomfort"),
      temp_drug = sample_Drug, temp_reac = sample_Reac,
      temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp,
      time_granularity = "quarter"
    )$label_ROR,
    c(
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "Inf (1.35-Inf) [2]",
      "Inf (1.52-Inf) [2]", "Inf (1.56-Inf) [2]", "Inf (1.77-Inf) [2]",
      "Inf (1.51-Inf) [2]", "Inf (1.62-Inf) [2]", "Inf (1.76-Inf) [2]",
      "Inf (1.6-Inf) [2]", "Inf (1.74-Inf) [2]", "Inf (1.8-Inf) [2]",
      "Inf (1.98-Inf) [2]", "Inf (1.89-Inf) [2]", "Inf (1.8-Inf) [2]",
      "Inf (1.7-Inf) [2]", "Inf (1.78-Inf) [2]", "Inf (1.98-Inf) [2]",
      "Inf (2.1-Inf) [2]", "Inf (1.99-Inf) [2]", "Inf (2.04-Inf) [2]",
      "Inf (2.17-Inf) [2]", "Inf (4.08-Inf) [3]", "Inf (6.35-Inf) [4]",
      "Inf (6.71-Inf) [4]", "Inf (6.14-Inf) [4]", "Inf (6.46-Inf) [4]",
      "Inf (5.66-Inf) [4]", "Inf (5.67-Inf) [4]", "Inf (5.12-Inf) [4]",
      "Inf (4.9-Inf) [4]", "Inf (6.1-Inf) [5]", "Inf (6.11-Inf) [5]",
      "Inf (6.35-Inf) [5]", "Inf (8.55-Inf) [6]", "Inf (8.21-Inf) [6]",
      "Inf (8.39-Inf) [6]", "Inf (9.08-Inf) [6]", "Inf (9.07-Inf) [6]",
      "Inf (11-Inf) [7]", "Inf (11.43-Inf) [7]", "Inf (11.23-Inf) [7]",
      "Inf (10.9-Inf) [7]", "55.33 (6.88-2542.55) [7]",
      "55.35 (6.89-2541.81) [7]", "57.78 (7.19-2653.14) [7]",
      "26.79 (4.94-270.45) [7]", "17.8 (3.93-109.55) [7]",
      "18.23 (4.03-112.18) [7]", "19.35 (4.28-119.02) [7]",
      "22.44 (5.21-134.77) [8]", "25.83 (6.23-152.25) [9]",
      "20.22 (5.45-92.54) [9]", "20.89 (5.63-95.56) [9]",
      "21.06 (5.68-96.27) [9]", "20.89 (5.64-95.37) [9]",
      "21.27 (5.75-97.08) [9]", "21.61 (5.84-98.6) [9]",
      "21.55 (5.84-98.23) [9]", "21.93 (5.94-99.92) [9]",
      "22.72 (6.16-103.48) [9]", "23.46 (6.36-106.81) [9]",
      "19.19 (5.6-74.84) [9]", "19.29 (5.64-75.21) [9]",
      "19.46 (5.69-75.85) [9]", "19.88 (5.81-77.44) [9]",
      "19.81 (5.8-77.12) [9]", "16.62 (5.13-58.28) [9]"
    )
  )
  expect_equal(
    disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
      list("injection site pain", "injection site reaction", "injection site discomfort"),
      temp_drug = sample_Drug, temp_reac = sample_Reac,
      temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp,
      time_granularity = "month"
    )$label_ROR,
    c(
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]", "0 (0-Inf) [0]",
      "0 (0-Inf) [0]", "0 (0-Inf) [0]", "Inf (1.09-Inf) [2]", "Inf (1.16-Inf) [2]",
      "Inf (1.23-Inf) [2]", "Inf (1.27-Inf) [2]", "Inf (1.3-Inf) [2]",
      "Inf (1.44-Inf) [2]", "Inf (1.24-Inf) [2]", "Inf (1.27-Inf) [2]",
      "Inf (1.3-Inf) [2]", "Inf (1.33-Inf) [2]", "Inf (1.36-Inf) [2]",
      "Inf (1.39-Inf) [2]", "Inf (1.42-Inf) [2]", "Inf (1.48-Inf) [2]",
      "Inf (1.54-Inf) [2]", "Inf (1.6-Inf) [2]", "Inf (1.38-Inf) [2]",
      "Inf (1.41-Inf) [2]", "Inf (1.46-Inf) [2]", "Inf (1.51-Inf) [2]",
      "Inf (1.53-Inf) [2]", "Inf (1.56-Inf) [2]", "Inf (1.66-Inf) [2]",
      "Inf (1.68-Inf) [2]", "Inf (1.71-Inf) [2]", "Inf (1.74-Inf) [2]",
      "Inf (1.84-Inf) [2]", "Inf (1.66-Inf) [2]", "Inf (1.75-Inf) [2]",
      "Inf (1.6-Inf) [2]", "Inf (1.66-Inf) [2]", "Inf (1.54-Inf) [2]",
      "Inf (1.56-Inf) [2]", "Inf (1.61-Inf) [2]", "Inf (1.7-Inf) [2]",
      "Inf (1.72-Inf) [2]", "Inf (1.79-Inf) [2]", "Inf (1.83-Inf) [2]",
      "Inf (1.85-Inf) [2]", "Inf (1.9-Inf) [2]", "Inf (1.78-Inf) [2]",
      "Inf (1.8-Inf) [2]", "Inf (1.82-Inf) [2]", "Inf (1.85-Inf) [2]",
      "Inf (1.88-Inf) [2]", "Inf (1.9-Inf) [2]", "Inf (1.91-Inf) [2]",
      "Inf (2-Inf) [2]", "Inf (4.01-Inf) [3]", "Inf (3.61-Inf) [3]",
      "Inf (3.86-Inf) [3]", "Inf (3.72-Inf) [3]", "Inf (5.95-Inf) [4]",
      "Inf (6.08-Inf) [4]", "Inf (6.24-Inf) [4]", "Inf (6.32-Inf) [4]",
      "Inf (6.41-Inf) [4]", "Inf (6.11-Inf) [4]", "Inf (5.95-Inf) [4]",
      "Inf (6.02-Inf) [4]", "Inf (5.74-Inf) [4]", "Inf (5.88-Inf) [4]",
      "Inf (5.95-Inf) [4]", "Inf (5.85-Inf) [4]", "Inf (5.49-Inf) [4]",
      "Inf (5.37-Inf) [4]", "Inf (5.51-Inf) [4]", "Inf (5.39-Inf) [4]",
      "Inf (5.42-Inf) [4]", "Inf (5.53-Inf) [4]", "Inf (5.56-Inf) [4]",
      "Inf (5.15-Inf) [4]", "Inf (4.95-Inf) [4]", "Inf (4.84-Inf) [4]",
      "Inf (4.89-Inf) [4]", "Inf (5-Inf) [4]", "Inf (5.09-Inf) [4]",
      "Inf (6.35-Inf) [5]", "Inf (6.43-Inf) [5]", "Inf (6.54-Inf) [5]",
      "Inf (6.43-Inf) [5]", "Inf (6.54-Inf) [5]", "Inf (6.62-Inf) [5]",
      "Inf (6.7-Inf) [5]", "Inf (6.78-Inf) [5]", "Inf (8.72-Inf) [6]",
      "Inf (8.86-Inf) [6]", "Inf (8.96-Inf) [6]", "Inf (8.91-Inf) [6]",
      "Inf (8.59-Inf) [6]", "Inf (8.55-Inf) [6]", "Inf (8.48-Inf) [6]",
      "Inf (8.6-Inf) [6]", "Inf (8.66-Inf) [6]", "Inf (8.93-Inf) [6]",
      "Inf (9.23-Inf) [6]", "Inf (9.41-Inf) [6]", "Inf (9.53-Inf) [6]",
      "Inf (9.24-Inf) [6]", "Inf (8.92-Inf) [6]", "Inf (11.1-Inf) [7]",
      "Inf (11.27-Inf) [7]", "Inf (11.53-Inf) [7]", "Inf (11.66-Inf) [7]",
      "Inf (11.92-Inf) [7]", "Inf (11.99-Inf) [7]", "Inf (11.75-Inf) [7]",
      "Inf (11.5-Inf) [7]", "Inf (11.41-Inf) [7]", "Inf (11.27-Inf) [7]",
      "Inf (11.16-Inf) [7]", "Inf (11.02-Inf) [7]", "55.61 (6.91-2555.42) [7]",
      "56.17 (6.98-2581.17) [7]", "55.48 (6.9-2548.48) [7]", "28.63 (5.26-289.82) [7]",
      "28.34 (5.21-286.82) [7]", "28.62 (5.26-289.55) [7]", "28.47 (5.24-287.96) [7]",
      "28.94 (5.32-292.64) [7]", "18.87 (4.16-116.42) [7]", "18.37 (4.05-113.22) [7]",
      "18.25 (4.03-112.45) [7]", "17.8 (3.93-109.55) [7]", "17.95 (3.96-110.51) [7]",
      "18.11 (4-111.47) [7]", "18.38 (4.06-113.15) [7]", "18.43 (4.07-113.36) [7]",
      "18.66 (4.12-114.78) [7]", "18.96 (4.19-116.66) [7]", "19.31 (4.27-118.78) [7]",
      "19.45 (4.3-119.6) [7]", "22.12 (5.14-132.83) [8]", "22.29 (5.18-133.84) [8]",
      "22.5 (5.23-135.12) [8]", "22.8 (5.3-136.9) [8]", "25.66 (6.2-151.19) [9]",
      "26.09 (6.3-153.67) [9]", "19.9 (5.36-91.05) [9]", "20.29 (5.47-92.82) [9]",
      "20.43 (5.51-93.47) [9]", "20.43 (5.51-93.41) [9]", "20.67 (5.58-94.52) [9]",
      "20.74 (5.6-94.84) [9]", "20.56 (5.55-93.98) [9]", "20.7 (5.59-94.61) [9]",
      "20.87 (5.63-95.39) [9]", "20.93 (5.65-95.61) [9]", "20.79 (5.62-94.92) [9]",
      "20.68 (5.59-94.4) [9]", "20.61 (5.57-94.04) [9]", "21.03 (5.69-95.95) [9]",
      "20.89 (5.65-95.28) [9]", "21.24 (5.75-96.88) [9]", "21.43 (5.8-97.75) [9]",
      "21.56 (5.83-98.33) [9]", "21.88 (5.92-99.77) [9]", "22.17 (6-101.08) [9]",
      "21.8 (5.9-99.36) [9]", "21.69 (5.87-98.81) [9]", "22.09 (5.98-100.62) [9]",
      "22.24 (6.02-101.31) [9]", "22.51 (6.1-102.56) [9]", "22.54 (6.11-102.66) [9]",
      "22.94 (6.22-104.44) [9]", "23.27 (6.31-105.95) [9]", "23.51 (6.37-107.04) [9]",
      "23.61 (6.4-107.49) [9]", "23.88 (6.48-108.7) [9]", "19.21 (5.61-74.94) [9]",
      "19.33 (5.65-75.4) [9]", "19.2 (5.61-74.85) [9]", "19.29 (5.64-75.21) [9]",
      "19.48 (5.69-75.95) [9]", "19.32 (5.65-75.3) [9]", "19.53 (5.71-76.12) [9]",
      "19.76 (5.78-77.02) [9]", "19.97 (5.84-77.83) [9]", "19.92 (5.83-77.62) [9]",
      "20.01 (5.85-77.97) [9]", "20.2 (5.91-78.69) [9]", "19.83 (5.8-77.21) [9]",
      "19.87 (5.82-77.38) [9]", "16.4 (5.07-57.51) [9]", "16.51 (5.1-57.9) [9]",
      "16.62 (5.13-58.28) [9]"
    )
  )
})

test_that("Render forest works as usual", {
  expect_snapshot(t <- render_forest(disproportionality_analysis("paracetamol", "nausea", sample_Drug, sample_Reac)))
})

test_that("Plot disproportionality trend works as usual", {
  expect_snapshot(t <- plot_disproportionality_trend(disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
    list("injection site pain", "injection site reaction", "injection site discomfort"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp,
    time_granularity = "quarter"
  )))
  expect_snapshot(t <- plot_disproportionality_trend(disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
    list("injection site pain", "injection site reaction", "injection site discomfort"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp,
    time_granularity = "month"
  ), time_granularity = "month"))
  expect_snapshot(t <- plot_disproportionality_trend(disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
    list("injection site pain", "injection site reaction", "injection site discomfort"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp,
    time_granularity = "quarter"
  ), metric = "ROR", time_granularity = "quarter"))
  expect_snapshot(t <- plot_disproportionality_trend(disproportionality_trend(list("adalimumab", "etanercept", "infliximab"),
    list("injection site pain", "injection site reaction", "injection site discomfort"),
    temp_drug = sample_Drug, temp_reac = sample_Reac,
    temp_demo = sample_Demo, temp_demo_supp = sample_Demo_Supp,
    time_granularity = "month"
  ), metric = "ROR", time_granularity = "month"))
})

test_that("disproportionality_analysis() accepts factors, e.g. a column of Drug", {
  drugs <- factor(c("paracetamol", "ibuprofen"))
  expect_equal(
    disproportionality_analysis(drugs, "overdose", temp_drug = sample_Drug, temp_reac = sample_Reac),
    disproportionality_analysis(c("paracetamol", "ibuprofen"), "overdose", temp_drug = sample_Drug, temp_reac = sample_Reac)
  )
})

test_that("ROR and IC helpers match the scalar formulas", {
  tab <- matrix(c(5, 10, 45, 940), nrow = 2)
  ft <- stats::fisher.test(tab)
  ror <- ror_fisher(D_E = 5, D_nE = 45, nD_E = 10, nD_nE = 940)
  expect_equal(ror$ROR_median, floor(unname(ft$estimate) * 100) / 100)
  expect_equal(ror$ROR_lower, floor(ft$conf.int[1] * 100) / 100)
  expect_equal(ror$p_value_fisher, ft$p.value)
  ic <- ic_bcpnn(D_E = 5, D = 50, E = 15, TOT = 1000)
  expect_equal(ic$IC_median, floor(log2(5.5 / (50 * 15 / 1000 + .5)) * 100) / 100)
})

test_that("render_forest_table() draws the forest table", {
  df <- data.table::data.table(
    nested = c("Crude", "Adjusted"), D_E = c(10, 8), expected = c(5.5, 6.2),
    IC_median = c(1.2, 0.8), IC_lower = c(0.5, -0.2), IC_upper = c(1.9, 1.3)
  )
  pdf(NULL)
  on.exit(dev.off(), add = TRUE)
  expect_s3_class(render_forest_table(df), "gforge_forestplot")
})

test_that("render_forest() options build without errors", {
  pdf(NULL)
  on.exit(dev.off(), add = TRUE)
  res <- disproportionality_analysis(c("paracetamol", "ibuprofen"), c("overdose", "nausea"),
    temp_drug = sample_Drug, temp_reac = sample_Reac
  )
  males <- disproportionality_analysis(c("paracetamol", "ibuprofen"), c("overdose", "nausea"),
    temp_drug = sample_Drug, temp_reac = sample_Reac, restriction = sample_Demo[sex == "M"]$primaryid
  )
  both <- rbind(res[, analysis := "all"], males[, analysis := "males"])
  plots <- list(
    render_forest(res, index = "ROR"),
    render_forest(res, custom_threshold = 0.5, point_size = 3, xcoord_lims = c(-2, 5), legend_position = "bottom"),
    render_forest(both, nested = "analysis", facet_v = "event"),
    render_forest(both, nested = "analysis", nested_colors = c("black", "red"), facet_h = "event")
  )
  for (p in plots) {
    expect_s3_class(p, "ggplot")
    expect_no_error(ggplot2::ggplot_build(p))
  }
})

test_that("Groups whose names end in digits are not merged", {
  format_quietly <- function(x) suppressMessages(format_input_disproportionality(x))
  expect_silent(res <- format_input_disproportionality(list("interleukin 6" = "a", "interleukin 2" = "b")))
  expect_setequal(names(res), c("interleukin 6", "interleukin 2"))
  expect_equal(unlist(res[["interleukin 6"]]), "a")
  # not numbered from 1, or not consecutive
  expect_length(format_quietly(c("cohort2" = "a", "cohort3" = "b")), 2)
  expect_length(format_quietly(c("cohort1" = "a", "cohort3" = "b")), 2)
  expect_named(format_quietly(c("covid-19" = "a")), "covid-19")
  # separate groups numbered from 1, given as lists
  expect_silent(res <- format_input_disproportionality(list("vitamin b1" = list("a"), "vitamin b2" = list("b"))))
  expect_named(res, c("vitamin b1", "vitamin b2"))
})

test_that("The names given by c() to the terms of a group are put back together", {
  expect_message(
    res <- format_input_disproportionality(c("TGA" = list("a", "b"), "SGA" = "c")),
    "\"TGA1\" to \"TGA2\" are analyzed together as \"TGA\""
  )
  expect_equal(lapply(res, unlist)[c("TGA", "SGA")], list(TGA = c("a", "b"), SGA = "c"))
  # the group name itself ends in a digit, or the group has 10 terms or more
  res <- suppressMessages(format_input_disproportionality(c("interleukin 6" = list("a", "b"), "x" = as.list(letters[1:12]))))
  expect_setequal(names(res), c("interleukin 6", "x"))
  expect_equal(unlist(res$x), letters[1:12])
})

test_that("Groups whose names end in digits are analyzed separately", {
  run <- function(drugs) {
    disproportionality_analysis(drugs, "overdose", temp_drug = sample_Drug, temp_reac = sample_Reac)
  }
  res <- run(list("group 6" = list("oxycodone", "morphine"), "group 2" = list("paracetamol", "ibuprofen")))
  expect_setequal(as.character(res$substance), c("group 6", "group 2"))
  res <- run(list("drug 6" = "oxycodone", "drug 2" = "paracetamol"))
  expect_setequal(as.character(res$substance), c("drug 6", "drug 2"))
})

test_that("Names given to single drugs and events are kept", {
  run <- function(drugs, events) {
    res <- disproportionality_analysis(drugs, events, temp_drug = sample_Drug, temp_reac = sample_Reac)
    res[order(as.character(substance), as.character(event))]
  }
  named <- run(
    list("Drug A" = "oxycodone", "Drug B" = "paracetamol"),
    list("Event A" = "overdose", "Event B" = "pain")
  )
  terms <- run(c("oxycodone", "paracetamol"), c("overdose", "pain"))
  expect_equal(as.character(named$substance), rep(c("Drug A", "Drug B"), each = 2))
  expect_equal(as.character(named$event), rep(c("Event A", "Event B"), 2))
  # only the labels change
  expect_equal(named[, -c("substance", "event")], terms[, -c("substance", "event")])
  expect_equal(as.character(terms$substance), rep(c("oxycodone", "paracetamol"), each = 2))
})

test_that("Unnamed terms of a partly named list are not merged", {
  run <- function(drugs) {
    res <- disproportionality_analysis(drugs, "overdose", temp_drug = sample_Drug, temp_reac = sample_Reac)
    stats::setNames(res$D_E, as.character(res$substance))
  }
  alone <- run(c("oxycodone", "paracetamol", "morphine"))
  res <- run(list("oxycodone", "paracetamol", "Opioid" = "morphine"))
  expect_setequal(names(res), c("oxycodone", "paracetamol", "Opioid"))
  expect_equal(res[["oxycodone"]], alone[["oxycodone"]])
  expect_equal(res[["paracetamol"]], alone[["paracetamol"]])
  expect_equal(res[["Opioid"]], alone[["morphine"]])
  # with a group of several terms
  res <- run(list("oxycodone", "Other" = list("morphine", "paracetamol")))
  expect_setequal(names(res), c("oxycodone", "Other"))
})
