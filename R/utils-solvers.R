# Average travel time objective (p-median problem) -----

# Select up to `n_fac` of the candidate locations `xy` that minimize the
# (weighted) mean travel time to the nearest (existing or new) facility.
# Returns the indices of the selected rows of `xy`.
allocate_pmedian <- function(
  setup,
  xy,
  n_fac,
  par = FALSE,
  solver = "heuristic"
) {
  cells <- which(setup$w > 0)
  w <- setup$w[cells]
  d0 <- setup$tt0[cells]

  d <-
    per_origin(setup, xy, cells, identity, par = par) |>
    unlist(use.names = FALSE) |>
    matrix(nrow = length(cells))

  # Demand that neither the existing facilities nor any candidate location can
  # reach does not depend on the selection.
  reach <- is.finite(d0) | rowSums(is.finite(d)) > 0

  if (!any(reach)) {
    cli::cli_abort(
      "No demand can reach the {.strong candidate} locations."
    )
  } else if (!all(reach)) {
    share <- round(sum(w[!reach]) / setup$total * 100, 2) #nolint

    cli::cli_alert_warning(
      paste0(
        "{.strong {share}%} of the (weighted) demand cannot reach any ",
        "facility or candidate location and is left out of the mean ",
        "travel time."
      )
    )
  }

  d <- d[reach, , drop = FALSE]
  w <- w[reach]
  d0 <- d0[reach]

  # Demand that a selection cannot reach is penalized, so that selections
  # reaching all the demand are preferred.
  penalty <- 10 * max(c(d0[is.finite(d0)], d[is.finite(d)]))
  d[!is.finite(d)] <- penalty
  d0[!is.finite(d0)] <- penalty

  solve <- if (solver == "exact") pmedian_exact else pmedian_solve

  solve(d, w, d0, n_fac)$selected
}

# Greedy heuristic with vertex substitution (interchange) refinement (Teitz &
# Bart, 1968) for the p-median problem.
#
# - `d`: travel times, with a row per demand cell and a column per candidate.
# - `w`: demand of each cell.
# - `d0`: travel time of each cell to the existing facilities.
# - `p`: maximum number of candidates to select.
pmedian_solve <- function(d, w, d0, p) {
  tol <- sqrt(.Machine$double.eps) * max(sum(w * d0), 1)
  total <- sum(w) #nolint
  selected <- integer(0)
  current <- d0

  cost <- function(travel_time) sum(w * travel_time)

  # Cost of adding each candidate to a solution with travel times `base`.
  costs_with <- function(base) colSums(w * pmin(d, base))

  travel_times <- function(selected) {
    Reduce(function(out, j) pmin(out, d[, j]), selected, d0)
  }

  report <- function(prefix) {
    cli::cli_alert_info(
      paste0(
        prefix,
        "mean travel time: ",
        "{.strong {cli::col_red(round(cost(current) / total, 3))}} minutes."
      ),
      .envir = environment()
    )
  }

  for (k in seq_len(min(p, ncol(d)))) {
    costs <- costs_with(current)
    costs[selected] <- Inf
    j <- which.min(costs)

    if (cost(current) - costs[j] <= tol) {
      cli::cli_alert_warning(
        paste0(
          "No further candidate location can reduce the mean travel time. ",
          "Stopping the allocation."
        )
      )

      break
    }

    selected <- c(selected, j)
    current <- pmin(current, d[, j])

    report("Facility {.strong {cli::col_yellow(length(selected))}}: ")
  }

  improved <- FALSE

  repeat {
    if (length(selected) == 0 || length(selected) == ncol(d)) break

    value <- cost(current)
    best <- list(delta = tol, out = NA_integer_, into = NA_integer_)

    for (s in selected) {
      costs <- costs_with(travel_times(selected[selected != s]))
      costs[selected] <- Inf
      k <- which.min(costs)

      if (value - costs[k] > best$delta) {
        best <- list(delta = value - costs[k], out = s, into = k)
      }
    }

    if (is.na(best$out)) break

    selected[selected == best$out] <- best$into
    current <- travel_times(selected)
    improved <- TRUE
  }

  if (isTRUE(improved)) report("Interchange refinement: ")

  list(selected = selected, value = cost(current))
}

# Exact solvers (HiGHS) -----

# Maximal covering location problem, solved exactly as an integer linear
# program with HiGHS (Huangfu & Hall, 2018). Same arguments and output as
# `mclp_solve()`.
#
#   max  sum_i w_i y_i
#   s.t. y_i <= sum_{j covers i} x_j   for each demand cell i
#        sum_j x_j <= n_max
#        x_j in {0, 1}, 0 <= y_i <= 1
#
# With a `target`, the fewest candidates covering at least `target` are
# found first (min sum_j x_j s.t. sum_i w_i y_i >= target), and the coverage
# is then maximized with that number of candidates.
mclp_exact <- function(
  cover,
  w,
  n_max,
  target = Inf,
  total = sum(w),
  base_unmet = 1
) {
  check_highs()

  n_c <- length(cover)
  n_d <- length(w)
  n_max <- min(n_max, n_c)

  if (n_d == 0 || n_c == 0) {
    return(list(selected = integer(0), value = 0))
  }

  rows <- unlist(cover, use.names = FALSE)
  cols <- rep(seq_len(n_c), lengths(cover))

  # Constraints: y_i - sum_{j covers i} x_j <= 0, then sum_j x_j <= n_max.
  a <- list(
    i = c(rows, seq_len(n_d), rep(n_d + 1L, n_c)),
    j = c(cols, n_c + seq_len(n_d), seq_len(n_c)),
    v = c(rep(-1, length(rows)), rep(1, n_d), rep(1, n_c))
  )

  rhs <- c(rep(0, n_d), n_max)
  types <- c(rep("I", n_c), rep("C", n_d))

  cli::cli_progress_step(
    paste0(
      "Solving the problem exactly with HiGHS ({n_c} candidate{?s}, ",
      "{n_d} demand cell{?s})"
    )
  )

  if (is.finite(target)) {
    fewest <- highs_run(
      objective = c(rep(1, n_c), rep(0, n_d)),
      a = list(
        i = c(a$i, rep(n_d + 2L, n_d)),
        j = c(a$j, n_c + seq_len(n_d)),
        v = c(a$v, w)
      ),
      lhs = c(rep(-Inf, n_d + 1), target),
      rhs = c(rhs, Inf),
      types = types,
      maximum = FALSE,
      infeasible_ok = TRUE
    )

    if (!is.null(fewest)) {
      n_max <- sum(fewest[seq_len(n_c)] > 0.5)
      rhs[n_d + 1] <- n_max
    }
  }

  solution <- highs_run(
    objective = c(rep(0, n_c), w),
    a = a,
    lhs = rep(-Inf, n_d + 1),
    rhs = rhs,
    types = types,
    maximum = TRUE
  )

  cli::cli_progress_done()

  selected <- which(solution[seq_len(n_c)] > 0.5)
  covered <- unique(unlist(cover[selected], use.names = FALSE))
  value <- sum(w[covered])

  cli::cli_alert_info(
    paste0(
      "Exact solution: {.strong {cli::col_yellow(length(selected))}} ",
      "{cli::qty(length(selected))}facilit{?y/ies}, share of unmet demand: ",
      "{.strong {cli::col_red(round((base_unmet - value / total) * 100, 5))}}%."
    )
  )

  list(selected = selected, value = value)
}

# p-median problem, solved exactly as an integer linear program with HiGHS.
# Same arguments and output as `pmedian_solve()`. Only the assignments that
# improve on the existing facilities are modeled (savings formulation):
#
#   max  sum_{i,j} w_i (d0_i - d_ij) z_ij
#   s.t. z_ij <= x_j                   for each pair with d_ij < d0_i
#        sum_j z_ij <= 1               for each demand cell i
#        sum_j x_j <= p
#        x_j in {0, 1}, 0 <= z_ij <= 1
pmedian_exact <- function(d, w, d0, p) {
  check_highs()

  n_c <- ncol(d)
  pairs <- which(d < d0, arr.ind = TRUE)

  if (nrow(pairs) == 0) {
    cli::cli_alert_warning(
      paste0(
        "No candidate location can reduce the mean travel time. ",
        "No facilities were allocated."
      )
    )

    return(list(selected = integer(0), value = sum(w * d0)))
  }

  n_z <- nrow(pairs)
  cell <- pairs[, 1]
  site <- pairs[, 2]
  demand_rows <- match(cell, unique(cell))
  n_rows <- max(demand_rows)

  cli::cli_progress_step(
    paste0(
      "Solving the problem exactly with HiGHS ({n_c} candidate{?s}, ",
      "{n_z} assignment{?s})"
    )
  )

  # Constraints: z_ij - x_j <= 0, sum_j z_ij <= 1, sum_j x_j <= p.
  a <- list(
    i = c(seq_len(n_z), seq_len(n_z), n_z + demand_rows,
          rep(n_z + n_rows + 1L, n_c)),
    j = c(n_c + seq_len(n_z), site, n_c + seq_len(n_z), seq_len(n_c)),
    v = c(rep(1, n_z), rep(-1, n_z), rep(1, n_z), rep(1, n_c))
  )

  solution <- highs_run(
    objective = c(rep(0, n_c), w[cell] * (d0[cell] - d[pairs])),
    a = a,
    lhs = rep(-Inf, n_z + n_rows + 1),
    rhs = c(rep(0, n_z), rep(1, n_rows), min(p, n_c)),
    types = c(rep("I", n_c), rep("C", n_z)),
    maximum = TRUE
  )

  cli::cli_progress_done()

  selected <- which(solution[seq_len(n_c)] > 0.5)

  travel_time <- Reduce(
    function(out, j) pmin(out, d[, j]),
    selected,
    d0
  )

  value <- sum(w * travel_time)

  cli::cli_alert_info(
    paste0(
      "Exact solution: {.strong {cli::col_yellow(length(selected))}} ",
      "{cli::qty(length(selected))}facilit{?y/ies}, mean travel time: ",
      "{.strong {cli::col_red(round(value / sum(w), 3))}} minutes."
    )
  )

  list(selected = selected, value = value)
}

# Solve a mixed integer linear program with HiGHS. `a` is the constraint
# matrix in triplet form (`i`, `j`, `v`). Returns the primal solution, or
# `NULL` if the problem is infeasible and `infeasible_ok` is `TRUE`.
highs_run <- function(
  objective,
  a,
  lhs,
  rhs,
  types,
  maximum,
  infeasible_ok = FALSE
) {
  n <- length(objective)

  matrix <-
    list(
      i = as.integer(a$i),
      j = as.integer(a$j),
      v = as.numeric(a$v),
      nrow = length(rhs),
      ncol = n,
      dimnames = NULL
    ) |>
    `class<-`("simple_triplet_matrix")

  time_limit <- getOption("locationallocation.time_limit", Inf)

  control <- if (is.finite(time_limit)) {
    highs::highs_control(log_to_console = FALSE, time_limit = time_limit)
  } else {
    highs::highs_control(log_to_console = FALSE)
  }

  result <- highs::highs_solve(
    L = objective,
    lower = rep(0, n),
    upper = rep(1, n),
    A = matrix,
    lhs = lhs,
    rhs = rhs,
    types = types,
    maximum = maximum,
    control = control
  )

  status <- result$status_message
  feasible <- identical(result$info$primal_solution_status, "Feasible") &&
    length(result$primal_solution) == n

  if (identical(status, "Optimal") && feasible) {
    return(result$primal_solution)
  }

  infeasible <- grepl("infeasible", status, ignore.case = TRUE)

  if (isTRUE(infeasible_ok) && infeasible) {
    return(NULL)
  }

  if (feasible) {
    gap <- result$info$mip_gap #nolint

    cli::cli_warn(
      c(
        "The exact solver stopped before proving optimality ({status}).",
        "i" = paste0(
          "The solution found is within {signif(100 * gap, 3)}% of the ",
          "optimum."
        )
      )
    )

    return(result$primal_solution)
  }

  cli::cli_abort(
    c(
      "The exact solver did not find a solution ({status}).",
      "i" = paste0(
        "Use {.code solver = \"heuristic\"}, or increase the time limit ",
        "({.code options(locationallocation.time_limit = ...)}, in seconds)."
      )
    )
  )
}

check_highs <- function() {
  if (!requireNamespace("highs", quietly = TRUE)) {
    cli::cli_abort(
      c(
        "The {.pkg highs} package is required by {.code solver = \"exact\"}.",
        "i" = "Install it with {.code install.packages(\"highs\")}."
      )
    )
  }

  invisible(TRUE)
}
