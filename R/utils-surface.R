# Friction surfaces supplied by the user -----

# Read a friction surface supplied by the user (a raster file path, a
# `SpatRaster` or a `RasterLayer`), e.g. the output of
# `traveltime::get_friction_surface()`, and return it as a `RasterLayer` in
# longitude/latitude (WGS 84), cropped to `bb_area`.
#
# - A surface in a projected CRS is reprojected (nearest neighbor, which keeps
#   the friction values).
# - A surface without a CRS is assumed to be in longitude/latitude, if its
#   coordinates allow it.
# - The surface must overlap `bb_area`; a warning is issued if it covers only
#   part of it.
# - Friction values must be positive (minutes per meter); a warning is issued
#   if the implied speeds are implausible.
custom_friction <- function(surface, bb_area, name = "surface") {
  cli::cli_progress_step("Using the friction surface supplied by the user")

  if (is.character(surface)) {
    surface <- terra::rast(surface)
  } else if (inherits(surface, "Raster")) {
    surface <- terra::rast(surface)
  }

  if (terra::nlyr(surface) != 1) {
    cli::cli_abort("{.strong {cli::col_red(name)}} must have a single layer.")
  }

  if (terra::crs(surface) == "") {
    assert_lonlat_extent(surface, name)
    terra::crs(surface) <- "EPSG:4326"
  } else if (!isTRUE(terra::is.lonlat(surface))) {
    surface <- project_surface(surface, bb_area, name)
  }

  check_area_coverage(
    surface,
    bb_area,
    name = paste0("The friction surface ({.strong ", name, "})"),
    consequence = paste0(
      "Travel times cannot be computed outside it: demand there is ignored ",
      "by the allocation functions."
    )
  )

  surface <- crop_to_area(surface, bb_area)
  check_friction_values(terra::values(surface, mat = FALSE), name)

  out <- raster::raster(surface)
  names(out) <- "friction"

  out
}

# Reproject a surface in a projected CRS to longitude/latitude (WGS 84), after
# cropping it (with a margin) to `bb_area`.
project_surface <- function(surface, bb_area, name) {
  cli::cli_alert_info(
    paste0(
      "Reprojecting {.strong {name}} to longitude/latitude ",
      "(WGS 84 / EPSG:4326)."
    )
  )

  area <-
    bb_area |>
    sf::st_transform(sf::st_crs(terra::crs(surface))) |>
    sf::st_bbox()

  margin <- 2 * max(terra::res(surface))
  e <- extent_values(surface)

  if (
    e[["xmin"]] < area[["xmax"]] + margin &&
      e[["xmax"]] > area[["xmin"]] - margin &&
      e[["ymin"]] < area[["ymax"]] + margin &&
      e[["ymax"]] > area[["ymin"]] - margin
  ) {
    surface <- terra::crop(
      surface,
      terra::ext(
        area[["xmin"]] - margin, area[["xmax"]] + margin,
        area[["ymin"]] - margin, area[["ymax"]] + margin
      ),
      snap = "out"
    )
  }

  terra::project(surface, "EPSG:4326", method = "near")
}

# Friction values must be positive (minutes per meter); `Inf` and `NA` cells
# cannot be crossed. Warn if the median implied speed (0.06 / friction, in
# km/h) is implausible, which suggests other units.
check_friction_values <- function(values, name = "surface") {
  values <- values[!is.na(values)]

  if (length(values) == 0) {
    cli::cli_abort(
      "{.strong {cli::col_red(name)}} has no values within {.strong bb_area}."
    )
  }

  if (any(values <= 0)) {
    cli::cli_abort(
      c(
        paste0(
          "{.strong {cli::col_red(name)}} must contain positive friction ",
          "values (minutes required to travel one meter)."
        ),
        "i" = "Set the cells that cannot be crossed to {.code NA}."
      )
    )
  }

  median_friction <- stats::median(values[is.finite(values)])
  speed <- 0.06 / median_friction

  if (is.finite(speed) && (speed < 0.5 || speed > 200)) {
    cli::cli_warn(
      c(
        paste0(
          "The median friction of {.strong {name}} ",
          "({signif(median_friction, 3)}) corresponds to a speed of ",
          "{signif(speed, 3)} km/h."
        ),
        "i" = paste0(
          "Friction must be expressed in minutes required to travel one ",
          "meter (e.g., 0.012 for walking at 5 km/h)."
        )
      )
    )
  }

  invisible(TRUE)
}

assert_surface <- function(x, name = deparse(substitute(x))) {
  force(name)

  if (is.null(x)) {
    return(invisible(TRUE))
  }

  if (is.character(x)) {
    checkmate::assert_string(x, .var.name = name)
    checkmate::assert_file_exists(x, .var.name = name)
  } else if (!inherits(x, c("SpatRaster", "RasterLayer"))) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} must be the path to a raster file, ",
        "a {.strong SpatRaster} or a {.strong RasterLayer} object."
      )
    )
  }

  invisible(TRUE)
}
