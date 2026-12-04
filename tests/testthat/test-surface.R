surface_raster <- function() terra::rast(problem$file)

test_that("friction() accepts raster objects as surface", {
  from_file <- friction(problem$bb_area, res_output = 1000,
                        surface = problem$file) |>
    suppressMessages()
  from_spatraster <- friction(problem$bb_area, res_output = 1000,
                              surface = surface_raster()) |>
    suppressMessages()
  from_rasterlayer <- friction(problem$bb_area, res_output = 1000,
                               surface = raster::raster(problem$file)) |>
    suppressMessages()
  # `file` is kept for compatibility.
  legacy <- friction(problem$bb_area, res_output = 1000, file = problem$file) |>
    suppressMessages()

  values <- raster::values(from_file$friction_layer)

  expect_equal(raster::values(from_spatraster$friction_layer), values)
  expect_equal(raster::values(from_rasterlayer$friction_layer), values)
  expect_equal(raster::values(legacy$friction_layer), values)

  expect_error(
    friction(problem$bb_area, surface = problem$file, file = problem$file),
    "surface"
  )
  expect_error(friction(problem$bb_area, surface = 1), "SpatRaster")
  expect_error(
    friction(problem$bb_area, surface = c(surface_raster(), surface_raster())),
    "single layer"
  )
})

test_that("res_output = NULL keeps the native resolution of the surface", {
  fine <- terra::disagg(surface_raster(), 5)

  native <- friction(problem$bb_area, res_output = NULL, surface = fine) |>
    suppressMessages()

  expect_equal(
    raster::res(native$friction_layer),
    terra::res(fine),
    tolerance = 1e-9
  )
})

test_that("surfaces finer than the grid keep the fastest cells", {
  fine <- terra::disagg(surface_raster(), 10)
  values <- terra::values(fine, mat = FALSE)
  # A fast cell (60 km/h) in every block of 10 x 10 fine cells.
  xy <- terra::xyFromCell(fine, seq_len(terra::ncell(fine)))
  fast <- terra::rowFromY(fine, xy[, 2]) %% 10 == 5 &
    terra::colFromX(fine, xy[, 1]) %% 10 == 5
  values[fast & !is.na(values)] <- 0.001
  terra::values(fine) <- values

  out <- friction(problem$bb_area, res_output = 250, surface = fine) |>
    suppressMessages()

  # ~250 m cells, coarser than the ~21-28 m cells of `fine`: almost all
  # contain a fast cell (the surface is stored in single precision).
  values <- signif(stats::na.omit(raster::values(out$friction_layer)), 6)

  expect_setequal(unique(values), c(0.001, 0.012))
  expect_gt(mean(values == 0.001), 0.9)
})

test_that("projected surfaces are reprojected to longitude/latitude", {
  projected <- terra::project(surface_raster(), "EPSG:32633", method = "near")

  expect_message(
    out <- friction(problem$bb_area, res_output = NULL, surface = projected),
    "Reprojecting"
  )

  expect_true(raster::isLonLat(out$friction_layer))
  expect_equal(
    unique(signif(stats::na.omit(raster::values(out$friction_layer)), 6)),
    0.012
  )
})

test_that("surfaces without a CRS are checked", {
  no_crs <- surface_raster()
  terra::crs(no_crs) <- ""

  expect_warning(
    friction(problem$bb_area, res_output = 1000, surface = no_crs) |>
      suppressMessages(),
    "assumed to be longitude/latitude"
  )

  not_lonlat <- terra::project(surface_raster(), "EPSG:32633")
  terra::crs(not_lonlat) <- ""

  expect_error(
    friction(problem$bb_area, res_output = 1000, surface = not_lonlat) |>
      suppressMessages(),
    "not longitude/latitude"
  )
})

test_that("surfaces must overlap bb_area", {
  far <- terra::shift(surface_raster(), dx = 5)

  expect_error(
    friction(problem$bb_area, res_output = 1000, surface = far) |>
      suppressMessages(),
    "does not overlap"
  )

  part <- terra::crop(surface_raster(), terra::ext(13.99, 14.02, 40.79, 40.84))

  expect_warning(
    friction(problem$bb_area, res_output = 1000, surface = part) |>
      suppressMessages(),
    "covers only"
  )
})

test_that("friction values are checked", {
  negative <- surface_raster() * -1

  expect_error(
    friction(problem$bb_area, res_output = 1000, surface = negative) |>
      suppressMessages(),
    "positive friction"
  )

  # Minutes per kilometer instead of minutes per meter.
  per_km <- surface_raster() * 1000

  expect_warning(
    friction(problem$bb_area, res_output = 1000, surface = per_km) |>
      suppressMessages(),
    "km/h"
  )
})

test_that("traveltime() and allocation() accept a surface", {
  tt <- traveltime(
    problem$facilities,
    problem$bb_area,
    res_output = 1000,
    surface = surface_raster()
  ) |>
    suppressMessages()

  expect_equal(
    raster::values(tt$travel_time),
    raster::values(problem$traveltime$travel_time)
  )

  # Allocation from scratch with a surface supplied by the user.
  out <- allocation(
    problem$demand,
    problem$bb_area,
    facilities = NULL,
    res_output = 1000,
    surface = surface_raster(),
    objectiveminutes = 5,
    objectiveshare = NULL,
    n_fac = 2,
    refine = FALSE
  ) |>
    suppressMessages()

  expect_equal(nrow(out$facilities), 2)
  expect_gt(out$coverage, 0)

  expect_error(
    allocation(
      problem$demand,
      problem$bb_area,
      problem$facilities,
      traveltime = problem$traveltime,
      surface = surface_raster(),
      n_fac = 1
    ),
    "traveltime"
  )
})

test_that("traveltime::get_friction_surface() output can be used", {
  skip_if_not_installed("traveltime")
  skip_on_cran()
  skip_if_offline()

  surface <- tryCatch(
    traveltime::get_friction_surface(
      surface = "walk2020",
      extent = matrix(sf::st_bbox(problem$bb_area), ncol = 2)
    ) |>
      suppressMessages(),
    error = function(e) NULL
  )

  skip_if(is.null(surface), "The MAP data service is unavailable.")

  out <- friction(problem$bb_area, res_output = NULL, surface = surface) |>
    suppressMessages()

  expect_s4_class(out$friction_layer, "RasterLayer")
})
