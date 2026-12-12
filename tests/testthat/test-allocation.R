run_allocation <- function(...) {
  args <- list(
    demand = problem$demand,
    bb_area = problem$bb_area,
    facilities = problem$facilities,
    traveltime = problem$traveltime,
    objectiveminutes = 5,
    objectiveshare = 0.8
  )
  args[names(list(...))] <- list(...)

  suppressMessages(do.call(allocation, args))
}

test_that("allocation() reaches the objective share", {
  out <- run_allocation()

  expect_s3_class(out, "allocation")
  expect_s3_class(out$facilities, "sf")
  expect_gt(nrow(out$facilities), 0)
  expect_gte(out$coverage, 0.8)
  expect_equal(out$unmet_demand, 1 - out$coverage)

  # The travel time map is on the grid of `demand` and reproduces the coverage.
  expect_true(raster::compareRaster(out$travel_time, problem$demand))
  expect_equal(
    out$coverage,
    recomputed_coverage(out$travel_time, problem$demand, 5)
  )

  # Each new facility is reached in (almost) no time.
  at_new <- raster::extract(
    out$travel_time,
    sf::st_coordinates(out$facilities)
  )

  expect_true(all(at_new < 1))
})

test_that("allocation() respects n_fac and supports a fixed number", {
  capped <- run_allocation(objectiveshare = 0.99, n_fac = 2)

  expect_equal(nrow(capped$facilities), 2)
  expect_lt(capped$coverage, 0.99)

  fixed <- run_allocation(objectiveshare = NULL, n_fac = 3)

  expect_equal(nrow(fixed$facilities), 3)
  expect_null(fixed$objective_share)

  expect_error(run_allocation(objectiveshare = NULL), "n_fac")
  expect_error(run_allocation(n_fac = 0))
})

test_that("allocation() supports both heuristics and shortlist sizes", {
  for (heur in c("kd", "max")) {
    for (shortlist in c(1, 10)) {
      out <- run_allocation(heur = heur, shortlist = shortlist)

      expect_gte(out$coverage, 0.8)
      expect_equal(
        out$coverage,
        recomputed_coverage(out$travel_time, problem$demand, 5)
      )
    }
  }

  expect_error(run_allocation(shortlist = 0))
})

test_that("refinement never worsens the greedy solution", {
  greedy <- run_allocation(objectiveshare = NULL, n_fac = 4, refine = FALSE)
  refined <- run_allocation(objectiveshare = NULL, n_fac = 4)

  expect_equal(nrow(refined$facilities), 4)
  expect_gte(refined$coverage, greedy$coverage)

  greedy <- run_allocation(refine = FALSE)
  refined <- run_allocation()

  expect_gte(refined$coverage, 0.8)
  expect_lte(nrow(refined$facilities), nrow(greedy$facilities))

  expect_error(run_allocation(refine = NA))
})

test_that("allocation() is close to the optimum over a dense candidate set", {
  # Near-optimal reference: the discrete solver with every other cell of the
  # demand grid as a candidate location.
  cells <- raster::xyFromCell(
    problem$demand,
    seq(1, raster::ncell(problem$demand), by = 2)
  )

  reference <- suppressMessages(
    allocation_discrete(
      problem$demand,
      problem$bb_area,
      candidate = sf::st_as_sf(as.data.frame(cells), coords = 1:2, crs = 4326),
      facilities = problem$facilities,
      traveltime = problem$traveltime,
      n_fac = 3,
      objectiveminutes = 5
    )
  )

  out <- run_allocation(objectiveshare = NULL, n_fac = 3)

  expect_gte(out$coverage, 0.98 * reference$coverage)
})

test_that("allocation() works without existing facilities", {
  out <- run_allocation(facilities = NULL)

  expect_gte(out$coverage, 0.8)
  expect_gt(
    nrow(out$facilities),
    nrow(run_allocation()$facilities)
  )
})

test_that("allocation() handles weights", {
  norm <- run_allocation(weights = problem$weights, approach = "norm")
  abs <- run_allocation(weights = problem$weights, approach = "absweights")

  expect_gte(norm$coverage, 0.8)
  expect_gte(abs$coverage, 0.8)

  negative <- problem$weights - 100

  expect_error(
    run_allocation(weights = negative, approach = "absweights"),
    "non-negative"
  )

  # Weights on another grid are resampled to the demand grid.
  coarse <- raster::aggregate(problem$weights, 2)

  expect_gte(run_allocation(weights = coarse)$coverage, 0.8)
})

test_that("allocation() stops when the target cannot be attained", {
  # People living on the lake can never be covered.
  out <- run_allocation(objectiveshare = 1)

  expect_lt(out$coverage, 1)
  expect_equal(
    out$coverage,
    recomputed_coverage(out$travel_time, problem$demand, 5)
  )
})

test_that("allocation() aborts when the objective is already met", {
  expect_error(run_allocation(objectiveshare = 0.01), "No additional")
})

test_that("allocation() validates its inputs", {
  expect_error(run_allocation(demand = problem$facilities))
  expect_error(run_allocation(heur = "random"))
  expect_error(run_allocation(objectiveshare = 2))
  expect_error(run_allocation(traveltime = list()))
})

test_that("allocation() uses approach = \"absweights\" by default", {
  default <- run_allocation(weights = problem$weights)
  abs <- run_allocation(weights = problem$weights, approach = "absweights")

  expect_equal(default$coverage, abs$coverage)
  expect_equal(
    sf::st_coordinates(default$facilities),
    sf::st_coordinates(abs$facilities)
  )
})

cell_xy <- function(x) raster::xyFromCell(x, seq_len(raster::ncell(x)))

test_that("approach = \"norm\" warns when a weight class gets no priority", {
  # Two hazard classes: the western half of the area is in the lowest class,
  # which the min-max normalization rescales to zero.
  x <- cell_xy(problem$weights)
  classes <- raster::setValues(problem$weights, ifelse(x[, 1] < 14.025, 1, 2))

  expect_warning(
    run_allocation(weights = classes, approach = "norm"),
    "zero priority"
  )
  expect_no_warning(run_allocation(weights = classes, approach = "absweights"))

  # Continuous weights: only the cells with the minimum get zero priority.
  expect_no_warning(
    run_allocation(weights = problem$weights, approach = "norm")
  )
})

test_that("demand is used as is, without normalization", {
  d <- raster::values(problem$demand)
  twos <- raster::setValues(problem$weights, 2)

  expect_equal(weighted_demand(d, problem$demand, twos, "absweights"), 2 * d)
  expect_equal(weighted_demand(d, problem$demand, twos, "norm"), d)
  expect_equal(
    weighted_demand(d, problem$demand, twos, "absweights", exp_demand = 2),
    2 * d^2
  )
})

test_that("allocation() warns when demand looks like an index", {
  d <- raster::values(problem$demand)
  index <- raster::setValues(
    problem$demand,
    1 + 4 * (d - min(d)) / (max(d) - min(d))
  )

  expect_warning(
    run_allocation(demand = index, objectiveshare = 0.5),
    "looks like an index"
  )

  expect_true(check_demand_amount(c(1, 2.5, 5)) |> suppressWarnings())
  expect_false(check_demand_amount(c(0, 10, 500)))
  expect_false(check_demand_amount(c(3, 3, 3)))
  expect_false(check_demand_amount(c(NA, 1, 100)))
})

test_that("allocation() warns about missing weights", {
  x <- cell_xy(problem$weights)
  hole <- x[, 1] > 14.005 & x[, 1] < 14.02 & x[, 2] > 40.80 & x[, 2] < 40.815
  holed <- problem$weights
  holed[hole] <- NA

  expect_warning(run_allocation(weights = holed), "missing")
})

test_that("allocation() reuses the output of friction()", {
  friction_data <- problem$traveltime$friction

  expect_s3_class(friction_data, "friction")

  reference <- run_allocation(facilities = NULL)
  reused <- run_allocation(facilities = NULL, traveltime = friction_data)

  expect_equal(reused$coverage, reference$coverage)
  expect_equal(
    sf::st_coordinates(reused$facilities),
    sf::st_coordinates(reference$facilities)
  )

  # Lists saved before the outputs of friction() had a class also work.
  unclassed <- run_allocation(
    facilities = NULL,
    traveltime = unclass(friction_data)
  )

  expect_equal(unclassed$coverage, reference$coverage)
})

test_that("allocation() allocates from scratch without a facilities argument", {
  out <-
    allocation(
      problem$demand,
      problem$bb_area,
      traveltime = problem$traveltime,
      objectiveminutes = 5,
      objectiveshare = 0.8
    ) |>
    suppressMessages()

  expect_gte(out$coverage, 0.8)
  expect_equal(
    out$coverage,
    run_allocation(facilities = NULL)$coverage
  )
})
