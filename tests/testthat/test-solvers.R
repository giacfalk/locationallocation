run_discrete <- function(...) {
  args <- list(
    demand = problem$demand,
    bb_area = problem$bb_area,
    candidate = problem$candidate,
    facilities = problem$facilities,
    traveltime = problem$traveltime,
    objectiveminutes = 5
  )
  args[names(list(...))] <- list(...)

  suppressMessages(do.call(allocation_discrete, args))
}

# Travel time map (on the grid of `demand`) of every combination of `k`
# candidates, computed independently with one accumulated cost run per
# combination, summarized with `fun`.
brute_force_map <- function(k, fun) {
  transition <- problem$traveltime$friction$geocorrection_matrix
  xy <- sf::st_coordinates(problem$candidate)
  existing <- sf::st_coordinates(problem$facilities)

  combos <- utils::combn(nrow(xy), k, simplify = FALSE)

  vapply(
    combos,
    function(i) {
      gdistance::accCost(transition, rbind(existing, xy[i, , drop = FALSE])) |>
        mask_raster_to_polygon(problem$bb_area) |>
        raster::resample(problem$demand, method = "ngb") |>
        fun()
    },
    numeric(1)
  )
}

weighted_mean_time <- function(travel_time) {
  tt <- raster::values(travel_time)
  d <- raster::values(problem$demand)
  ok <- is.finite(tt) & !is.na(d)

  sum(d[ok] * tt[ok]) / sum(d[ok])
}

# Average travel time objective -----

test_that("objective = 'travel_time' finds the optimal set", {
  for (k in 1:3) {
    out <- run_discrete(n_fac = k, objective = "travel_time")

    expect_s3_class(out, "allocation_discrete")
    expect_identical(out$objective, "travel_time")
    expect_equal(nrow(out$facilities), k)
    expect_equal(
      out$mean_travel_time,
      min(brute_force_map(k, weighted_mean_time)),
      tolerance = 1e-10
    )
    expect_equal(out$mean_travel_time, weighted_mean_time(out$travel_time))
  }
})

test_that("both objectives report coverage and mean travel time", {
  coverage <- run_discrete(n_fac = 2)
  travel_time <- run_discrete(n_fac = 2, objective = "travel_time")

  expect_identical(coverage$objective, "coverage")
  expect_gte(coverage$coverage, travel_time$coverage)
  expect_lte(travel_time$mean_travel_time, coverage$mean_travel_time)
  expect_equal(
    travel_time$coverage,
    recomputed_coverage(travel_time$travel_time, problem$demand, 5)
  )
})

test_that("objective = 'travel_time' checks its arguments", {
  expect_error(run_discrete(objective = "travel_time"), "n_fac")
  expect_error(
    run_discrete(objective = "travel_time", n_fac = 2, objectiveshare = 0.5),
    "objectiveshare"
  )
  expect_error(run_discrete(n_fac = 2, objective = "time"))
})

test_that("pmedian_solve() handles unreachable demand and no gain", {
  d <- cbind(c(1, 5, Inf), c(5, 1, 2))
  out <- suppressMessages(pmedian_solve(d, w = c(1, 1, 1), d0 = rep(10, 3), 1))

  expect_identical(out$selected, 2L)

  # No candidate improves on the existing facilities.
  expect_message(
    out <- pmedian_solve(d, w = c(1, 1, 1), d0 = rep(0.5, 3), 2),
    "No further candidate"
  )
  expect_length(out$selected, 0)
})

# Exact solver -----

test_that("solver = 'exact' finds the optimal coverage", {
  skip_if_not_installed("highs")

  for (k in 1:3) {
    out <- run_discrete(n_fac = k, solver = "exact")

    expect_equal(
      out$coverage,
      max(brute_force_map(k, \(x) recomputed_coverage(x, problem$demand, 5))),
      tolerance = 1e-10
    )
  }
})

test_that("solver = 'exact' finds the fewest facilities for a target", {
  skip_if_not_installed("highs")

  exact <- run_discrete(objectiveshare = 0.4, solver = "exact")
  heuristic <- run_discrete(objectiveshare = 0.4)

  expect_gte(exact$coverage, 0.4)
  expect_lte(nrow(exact$facilities), nrow(heuristic$facilities))

  fewer <- nrow(exact$facilities) - 1

  if (fewer > 0) {
    coverage <- brute_force_map(
      fewer,
      \(x) recomputed_coverage(x, problem$demand, 5)
    )

    expect_lt(max(coverage), 0.4)
  }

  # Unattainable target: maximal coverage with all useful candidates.
  unattainable <- run_discrete(objectiveshare = 0.9, solver = "exact")

  expect_lt(unattainable$coverage, 0.9)
  expect_equal(
    unattainable$coverage,
    run_discrete(objectiveshare = 0.9)$coverage,
    tolerance = 1e-10
  )
})

test_that("solver = 'exact' finds the optimal mean travel time", {
  skip_if_not_installed("highs")

  for (k in 1:2) {
    out <- run_discrete(n_fac = k, objective = "travel_time", solver = "exact")

    expect_equal(
      out$mean_travel_time,
      min(brute_force_map(k, weighted_mean_time)),
      tolerance = 1e-10
    )
  }
})

test_that("exact solvers beat the greedy heuristic on a toy problem", {
  skip_if_not_installed("highs")

  # Greedy picks candidate 1 first (4 cells); the optimum is 2 + 3 (6 cells).
  cover <- list(1:4, c(1L, 2L, 5L), c(3L, 4L, 6L))
  out <- suppressMessages(mclp_exact(cover, w = rep(1, 6), n_max = 2))

  expect_setequal(out$selected, 2:3)
  expect_equal(out$value, 6)

  # Greedy picks candidate 1 first (total 20, then 13); the optimum is 2 + 3
  # (total 8).
  d <- rbind(c(1, 2, 9), c(1, 9, 2), c(9, 2, 9), c(9, 9, 2))
  out <- suppressMessages(pmedian_exact(d, w = rep(1, 4), d0 = rep(9, 4), 2))

  expect_setequal(out$selected, 2:3)
  expect_equal(out$value, 8)
})

test_that("solver = 'exact' requires the highs package", {
  local_mocked_bindings(
    requireNamespace = function(...) FALSE,
    .package = "base"
  )

  expect_error(check_highs(), "highs")
})
