# Benchmark: heuristic vs exact solutions -----
#
# Compares the solutions of the heuristics of locationallocation (greedy with
# vertex substitution) with the exact optimum (integer linear programming with
# HiGHS) on the Naples example (walking, MAP walking-only surface resampled to
# 100 m, 15-minute objective, existing drinking fountains).
#
# - A. Discrete, coverage objective: 300 random candidate sites.
# - B. As A, with heat-weighted demand (`naples_hot_days`).
# - C. Continuous, coverage objective: every reachable cell of the 100 m grid
#   is a candidate (18,848 sites), also compared with `allocation()`.
# - D. Discrete, average travel time objective: 300 random candidate sites.
#
# The results are written to `vignettes/optimality-benchmark.csv`, used by
# `vignettes/optimality.Rmd`. Running the script takes about 30 minutes.
#
# Requires the highs package. Uses internal functions (`:::`) to compute the
# travel times once per scenario and solve every number of facilities.

library(locationallocation)

options(cli.progress_show_after = Inf)

la <- function(name) getFromNamespace(name, "locationallocation")

minutes <- 15

friction_file <- system.file(
  "extdata", "naples-friction-walk.tif",
  package = "locationallocation"
)

traveltime_data <- suppressMessages(
  traveltime(
    naples_fountains,
    naples_shape,
    res_output = 100,
    surface = friction_file
  )
)

setup_for <- function(weights = NULL) {
  suppressMessages(
    la("allocation_setup")(
      demand = naples_population,
      bb_area = naples_shape,
      facilities = naples_fountains,
      traveltime = traveltime_data,
      mode = "walk",
      res_output = 100,
      weights = weights,
      approach = "norm",
      exp_demand = 1,
      exp_weights = 1
    )
  )
}

elapsed <- function(expr) {
  start <- Sys.time()
  value <- force(expr)

  list(
    value = value,
    time = as.numeric(difftime(Sys.time(), start, units = "secs"))
  )
}

# Greedy heuristic only (no vertex substitution), for reference.
greedy_coverage <- function(cover, w, p) {
  count <- integer(length(w))
  value <- 0

  for (k in seq_len(p)) {
    gains <- vapply(cover, \(i) sum(w[i[count[i] == 0L]]), numeric(1))
    j <- which.max(gains)
    if (gains[j] <= 0) break
    count[cover[[j]]] <- count[cover[[j]]] + 1L
    value <- value + gains[j]
  }

  value
}

coverage_scenario <- function(label, setup, xy, ps, continuous = FALSE) {
  uncovered <- which(setup$w > 0 & setup$tt0 > minutes)
  base_unmet <- la("unmet_share")(setup, setup$tt0, minutes)
  w <- setup$w[uncovered]

  cover <- suppressMessages(
    la("coverage_sets")(setup, xy, uncovered, minutes)
  )

  share <- function(value) 1 - base_unmet + value / setup$total

  rows <- lapply(ps, function(p) {
    exact <- elapsed(suppressMessages(suppressWarnings(
      la("mclp_exact")(cover, w, p, total = setup$total,
                       base_unmet = base_unmet)
    )))

    heuristic <- elapsed(suppressMessages(
      la("mclp_solve")(cover, w, p, total = setup$total,
                       base_unmet = base_unmet)
    ))

    out <- data.frame(
      scenario = label,
      objective = "coverage",
      candidates = nrow(xy),
      demand_cells = length(uncovered),
      p = p,
      baseline = share(0),
      exact = share(exact$value$value),
      exact_seconds = exact$time,
      greedy = share(greedy_coverage(cover, w, p)),
      heuristic = share(heuristic$value$value),
      heuristic_seconds = heuristic$time,
      allocation = NA_real_,
      allocation_seconds = NA_real_
    )

    if (isTRUE(continuous)) {
      continuous <- elapsed(suppressMessages(
        allocation(
          naples_population,
          naples_shape,
          naples_fountains,
          traveltime = traveltime_data,
          objectiveminutes = minutes,
          objectiveshare = NULL,
          n_fac = p
        )
      ))

      out$allocation <- continuous$value$coverage
      out$allocation_seconds <- continuous$time
    }

    message(label, ", p = ", p, ": done")

    out
  })

  do.call(rbind, rows)
}

pmedian_scenario <- function(label, setup, xy, ps) {
  cells <- which(setup$w > 0)
  w <- setup$w[cells]
  d0 <- setup$tt0[cells]

  d <-
    la("per_origin")(setup, xy, cells, identity, progress = FALSE) |>
    unlist(use.names = FALSE) |>
    matrix(nrow = length(cells))

  reach <- is.finite(d0) | rowSums(is.finite(d)) > 0
  d <- d[reach, , drop = FALSE]
  w <- w[reach]
  d0 <- d0[reach]
  penalty <- 10 * max(c(d0[is.finite(d0)], d[is.finite(d)]))
  d[!is.finite(d)] <- penalty
  d0[!is.finite(d0)] <- penalty

  mean_time <- function(value) value / sum(w)

  rows <- lapply(ps, function(p) {
    exact <- elapsed(suppressMessages(suppressWarnings(
      la("pmedian_exact")(d, w, d0, p)
    )))

    heuristic <- elapsed(suppressMessages(la("pmedian_solve")(d, w, d0, p)))

    message(label, ", p = ", p, ": done")

    data.frame(
      scenario = label,
      objective = "travel_time",
      candidates = nrow(xy),
      demand_cells = length(w),
      p = p,
      baseline = mean_time(sum(w * d0)),
      exact = mean_time(exact$value$value),
      exact_seconds = exact$time,
      greedy = NA_real_,
      heuristic = mean_time(heuristic$value$value),
      heuristic_seconds = heuristic$time,
      allocation = NA_real_,
      allocation_seconds = NA_real_
    )
  })

  do.call(rbind, rows)
}

set.seed(42)

candidate_xy <-
  naples_shape |>
  sf::st_sample(300) |>
  sf::st_as_sf() |>
  la("points_xy")()

setup_a <- setup_for()
setup_b <- setup_for(weights = naples_hot_days)
cells <- which(setup_a$reachable)
cell_xy <- raster::xyFromCell(setup_a$template, cells)

results <- rbind(
  coverage_scenario(
    "A. Discrete, 300 candidates",
    setup_a, candidate_xy, c(1, 2, 3, 5, 7, 10, 15)
  ),
  coverage_scenario(
    "B. Discrete, 300 candidates, heat-weighted demand",
    setup_b, candidate_xy, c(1, 3, 5, 10)
  ),
  coverage_scenario(
    "C. Continuous, all 18,848 reachable cells",
    setup_a, cell_xy, c(1, 3, 5, 9),
    continuous = TRUE
  ),
  pmedian_scenario(
    "D. Discrete, 300 candidates, mean travel time",
    setup_a, candidate_xy, c(1, 3, 5, 10)
  )
)

results$candidates[grepl("^C", results$scenario)] <- length(cells)

utils::write.csv(
  results,
  "vignettes/optimality-benchmark.csv",
  row.names = FALSE
)
