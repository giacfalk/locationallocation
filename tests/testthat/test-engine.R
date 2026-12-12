# A routing engine object that does not need r5r or Java: travel times are
# mocked with `fake_r5r()`.
fake_engine <- function(max_trip_duration = 120) {
  list(
    network = NULL,
    mode = "WALK",
    max_trip_duration = max_trip_duration,
    args = list()
  ) |>
    `class<-`(c("r5r_engine", "list"))
}

# Straight-line walking at 5 km/h (0.012 min/m).
fake_r5r <- function(engine, origins, destinations) {
  mx <- 111320 * cos(40.815 * pi / 180)
  my <- 110574

  out <- vapply(
    seq_len(nrow(origins)),
    function(j) {
      0.012 * sqrt(
        ((destinations[, 1] - origins[j, 1]) * mx)^2 +
          ((destinations[, 2] - origins[j, 2]) * my)^2
      )
    },
    numeric(nrow(destinations))
  )

  out <- matrix(out, nrow = nrow(destinations))
  out[out > engine$max_trip_duration] <- Inf

  out
}

test_that("traveltime() computes travel times with an engine", {
  local_mocked_bindings(r5r_travel_times = fake_r5r)

  out <- traveltime(
    problem$facilities,
    problem$bb_area,
    res_output = 200,
    engine = fake_engine()
  ) |>
    suppressMessages()

  expect_s3_class(out, "traveltime")
  expect_null(out$friction)
  expect_s3_class(out$engine, "r5r_engine")

  values <- raster::values(out$travel_time)
  inside <- which(!is.na(values))
  xy <- raster::xyFromCell(out$travel_time, inside)
  facilities <- points_xy(problem$facilities)
  expected <- row_min(fake_r5r(fake_engine(), facilities, xy))

  expect_equal(values[inside], expected)
  expect_equal(
    raster::res(out$travel_time) * c(111320 * cos(40.815 * pi / 180), 110574),
    c(200, 200),
    tolerance = 0.05
  )

  expect_warning(
    traveltime(
      problem$facilities,
      problem$bb_area,
      surface = problem$file,
      engine = fake_engine()
    ) |>
      suppressMessages(),
    "ignored"
  )

  expect_error(
    traveltime(
      problem$facilities,
      problem$bb_area,
      res_output = NULL,
      engine = fake_engine()
    ),
    "res_output"
  )
})

test_that("allocation() and allocation_discrete() work with an engine", {
  local_mocked_bindings(r5r_travel_times = fake_r5r)

  continuous <- allocation(
    problem$demand,
    problem$bb_area,
    problem$facilities,
    engine = fake_engine(),
    objectiveminutes = 5,
    objectiveshare = NULL,
    n_fac = 2
  ) |>
    suppressMessages()

  expect_equal(nrow(continuous$facilities), 2)
  expect_equal(
    continuous$coverage,
    recomputed_coverage(continuous$travel_time, problem$demand, 5)
  )

  discrete <- allocation_discrete(
    problem$demand,
    problem$bb_area,
    problem$candidate,
    problem$facilities,
    engine = fake_engine(),
    n_fac = 2,
    objectiveminutes = 5
  ) |>
    suppressMessages()

  # Brute force with the mocked travel times.
  template <- problem$demand
  inside <- which(inside_polygon(template, problem$bb_area))
  xy <- raster::xyFromCell(template, inside)
  d <- raster::values(template)[inside]
  facilities <- points_xy(problem$facilities)
  existing <- row_min(fake_r5r(fake_engine(), facilities, xy))
  candidate <- fake_r5r(fake_engine(), points_xy(problem$candidate), xy)

  best <- max(
    vapply(
      utils::combn(nrow(problem$candidate), 2, simplify = FALSE),
      function(i) {
        tt <- pmin(existing, row_min(candidate[, i, drop = FALSE]))
        sum(d[tt <= 5]) / sum(d)
      },
      numeric(1)
    )
  )

  expect_equal(discrete$coverage, best, tolerance = 1e-10)

  # The engine of a traveltime object is reused.
  tt <- traveltime(
    problem$facilities,
    problem$bb_area,
    res_output = 200,
    engine = fake_engine()
  ) |>
    suppressMessages()

  reused <- allocation_discrete(
    problem$demand,
    problem$bb_area,
    problem$candidate,
    problem$facilities,
    traveltime = tt,
    n_fac = 2,
    objectiveminutes = 5
  ) |>
    suppressMessages()

  expect_equal(reused$coverage, discrete$coverage)
})

test_that("the objective must not exceed the maximum trip duration", {
  local_mocked_bindings(r5r_travel_times = fake_r5r)

  expect_error(
    allocation(
      problem$demand,
      problem$bb_area,
      problem$facilities,
      engine = fake_engine(max_trip_duration = 10),
      objectiveminutes = 15,
      n_fac = 1
    ) |>
      suppressMessages(),
    "max_trip_duration"
  )
})

test_that("r5r_engine() checks its arguments", {
  if (requireNamespace("r5r", quietly = TRUE)) {
    expect_error(r5r_engine(list()), "r5r_network")
  } else {
    expect_error(r5r_engine(list()), "r5r")
  }

  expect_error(assert_engine(list()), "r5r_engine")
  expect_message(print(fake_engine()), "WALK")
})

test_that("r5r_travel_times() works with r5r", {
  skip_on_cran()
  skip_on_ci()
  skip_if_not_installed("r5r")

  path <- system.file("extdata", "poa", package = "r5r")
  network <- tryCatch(
    suppressMessages(r5r::build_network(path, verbose = FALSE)),
    error = function(e) NULL
  )

  skip_if(is.null(network), "r5r could not build the network (Java 21+?).")
  on.exit(r5r::stop_r5(network), add = TRUE)

  points <- utils::read.csv(file.path(path, "poa_points_of_interest.csv"))
  xy <- as.matrix(points[1:5, c("lon", "lat")])

  out <- r5r_travel_times(r5r_engine(network), xy[1:2, ], xy)

  expect_equal(dim(out), c(5, 2))
  expect_equal(out[cbind(1:2, 1:2)], c(0, 0))
  expect_true(all(out >= 0))
})
