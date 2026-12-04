run_allocation <- function(...) {
  args <- list(
    demand = problem$demand,
    bb_area = problem$bb_area,
    facilities = problem$facilities,
    traveltime = problem$traveltime,
    objectiveminutes = 5,
    objectiveshare = NULL,
    n_fac = 1,
    refine = FALSE
  )
  args[names(list(...))] <- list(...)

  suppressMessages(do.call(allocation, args))
}

run_discrete_checks <- function(facilities, candidate) {
  allocation_discrete(
    problem$demand,
    problem$bb_area,
    candidate = candidate,
    facilities = facilities,
    traveltime = problem$traveltime,
    n_fac = 1,
    objectiveminutes = 5
  )
}

test_that("raster errors name the argument and suggest a method", {
  projected <- terra::project(terra::rast(problem$demand), "EPSG:32633")

  error <- expect_error(as_raster_layer(projected, name = "demand",
                                        method = "sum"))
  message <- conditionMessage(error)

  expect_match(message, "demand", fixed = TRUE)
  expect_match(message, "method = \"sum\"", fixed = TRUE)
  expect_no_match(message, "class", fixed = TRUE)

  # The name is captured before the object is converted.
  weights <- terra::project(terra::rast(problem$weights), "EPSG:32633")
  error <- expect_error(as_raster_layer(weights))

  expect_match(conditionMessage(error), "weights", fixed = TRUE)
  expect_match(conditionMessage(error), "bilinear", fixed = TRUE)
  expect_error(run_allocation(weights = weights), "bilinear")
})

test_that("rasters without a CRS are checked", {
  no_crs <- terra::rast(problem$demand)
  terra::crs(no_crs) <- ""

  expect_warning(out <- as_raster_layer(no_crs), "assumed")
  expect_true(raster::isLonLat(out))

  projected <- terra::project(terra::rast(problem$demand), "EPSG:32633")
  terra::crs(projected) <- ""

  expect_error(as_raster_layer(projected), "not longitude/latitude")
})

test_that("demand and weights must cover bb_area", {
  far <- raster::shift(problem$demand, dx = 5)

  expect_error(run_allocation(demand = far), "does not overlap")

  half <- raster::extent(14.00, 14.03, 40.80, 40.83)
  part <- raster::crop(problem$demand, half)

  expect_warning(run_allocation(demand = part), "covers only")

  weights <- raster::crop(problem$weights, half)

  expect_warning(run_allocation(weights = weights), "covers only")
})

test_that("the friction surface of traveltime must cover bb_area", {
  larger <- sf::st_buffer(problem$bb_area, 2000)

  # `demand` does not cover the larger area either (second warning).
  expect_warning(run_allocation(bb_area = larger), "friction surface") |>
    suppressWarnings()
})

test_that("traveltime_stats() checks the extent of demand", {
  far <- raster::shift(problem$demand, dx = 5)

  expect_error(
    traveltime_stats(problem$traveltime, far, print = FALSE),
    "does not overlap"
  )

  half <- raster::extent(14.00, 14.03, 40.80, 40.83)
  part <- raster::crop(problem$demand, half)

  expect_warning(
    traveltime_stats(problem$traveltime, part, print = FALSE),
    "covers only"
  )
})

test_that("points with empty geometries are ignored", {
  # Subsetting with a missing logical value adds rows with empty geometries.
  with_empty <- function(x) x[c(rep(TRUE, nrow(x)), NA), ]

  facilities <- with_empty(problem$facilities)
  candidate <- with_empty(problem$candidate)
  expect_true(any(sf::st_is_empty(facilities)))

  expect_equal(
    nrow(points_xy(facilities, within = problem$demand)),
    nrow(problem$facilities)
  )

  expected <- suppressMessages(
    run_discrete_checks(problem$facilities, problem$candidate)
  )
  suppressMessages(expect_message(
    out <- run_discrete_checks(facilities, candidate),
    "empty geometries"
  ))

  expect_equal(out$coverage, expected$coverage)
})

test_that("area_share() measures the overlap of an extent", {
  e <- sf::st_bbox(problem$bb_area)

  expect_equal(area_share(problem$bb_area, e), 1)
  expect_equal(area_share(problem$bb_area, e + c(5, 0, 5, 0)), 0)
  expect_equal(
    area_share(
      problem$bb_area,
      c(xmin = 14.00, xmax = 14.025, ymin = 40.80, ymax = 40.83)
    ),
    0.5,
    tolerance = 0.01
  )
})
