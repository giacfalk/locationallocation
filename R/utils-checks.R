assert_bb_area <- function(x, null_ok = FALSE) {
  checkmate::assert_flag(null_ok)

  if (is.null(x) && isTRUE(null_ok)) {
    return(invisible(TRUE))
  }

  name <- deparse(substitute(x)) #nolint

  if (
    !inherits(x, c("sf", "sfc")) ||
      length(sf::st_geometry(x)) == 0 ||
      !all(
        as.character(sf::st_geometry_type(x)) %in%
          c("POLYGON", "MULTIPOLYGON")
      )
  ) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} ",
        "must be a non-empty {.strong sf} object with ",
        "{.strong POLYGON} or {.strong MULTIPOLYGON} geometries."
      )
    )
  }

  invisible(TRUE)
}

assert_facilities <- function(x, null_ok = FALSE) {
  checkmate::assert_flag(null_ok)

  if (is.null(x) && isTRUE(null_ok)) {
    return(invisible(TRUE))
  }

  name <- deparse(substitute(x)) #nolint

  if (
    !inherits(x, c("sf", "sfc")) ||
      length(sf::st_geometry(x)) == 0 ||
      !all(as.character(sf::st_geometry_type(x)) == "POINT")
  ) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} ",
        "must be a non-empty {.strong sf} object with ",
        "{.strong POINT} geometries."
      )
    )
  }

  invisible(TRUE)
}

assert_roads <- function(x, null_ok = FALSE) {
  checkmate::assert_flag(null_ok)

  if (is.null(x) && isTRUE(null_ok)) {
    return(invisible(TRUE))
  }

  name <- deparse(substitute(x)) #nolint

  if (
    !inherits(x, c("sf", "sfc")) ||
      !all(
        as.character(sf::st_geometry_type(x)) %in%
          c("LINESTRING", "MULTILINESTRING")
      ) ||
      !any(c("speed", "highway") %in% names(x))
  ) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} must be an {.strong sf} object with ",
        "{.strong LINESTRING} or {.strong MULTILINESTRING} geometries and a ",
        "{.strong speed} (km/h) or {.strong highway} column."
      )
    )
  }

  invisible(TRUE)
}

assert_traveltime <- function(x, null_ok = FALSE) {
  checkmate::assert_flag(null_ok)

  if (is.null(x) && isTRUE(null_ok)) {
    return(invisible(TRUE))
  }

  name <- deparse(substitute(x)) #nolint

  if (!inherits(x, "traveltime")) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} ",
        "must be an output object from the ",
        "{.strong {cli::col_blue('traveltime()')}} ",
        "function."
      )
    )
  }

  invisible(TRUE)
}

assert_allocation <- function(x) {
  name <- deparse(substitute(x)) #nolint

  if (!inherits(x, c("allocation", "allocation_discrete"))) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} ",
        "must be an output object from either the ",
        "{.strong allocation()} or ",
        "{.strong allocation_discrete()} function."
      )
    )
  }

  invisible(TRUE)
}

# Coerce a `RasterLayer` or single-layer `SpatRaster` to a `RasterLayer` in
# geographic coordinates (the CRS of the friction surfaces). `method` is the
# resampling method suggested to reproject `x` (e.g., `"sum"` for counts such
# as population, `"bilinear"` for continuous values).
as_raster_layer <- function(
  x,
  name = deparse(substitute(x)),
  null_ok = FALSE,
  method = "bilinear"
) {
  force(name)

  if (is.null(x) && isTRUE(null_ok)) {
    return(NULL)
  }

  if (inherits(x, "SpatRaster")) {
    if (terra::nlyr(x) != 1) {
      cli::cli_abort(
        "{.strong {cli::col_red(name)}} must have a single layer."
      )
    }

    x <- raster::raster(x)
  }

  if (!inherits(x, "RasterLayer")) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} must be a ",
        "{.strong RasterLayer} or a single-layer {.strong SpatRaster}."
      )
    )
  }

  if (is.na(raster::crs(x))) {
    assert_lonlat_extent(x, name)
    raster::crs(x) <- "+proj=longlat +datum=WGS84 +no_defs"
  } else if (!raster::isLonLat(x)) {
    hint <- switch(
      method,
      sum = " (which preserves the totals of counts, such as population)",
      bilinear = " (for continuous values; use {.code \"near\"} for classes)",
      ""
    )

    cli::cli_abort(
      c(
        paste0(
          "{.strong {cli::col_red(name)}} must be in geographic ",
          "coordinates (longitude/latitude, WGS 84 / EPSG:4326), the CRS ",
          "of the friction surfaces."
        ),
        "i" = paste0(
          "Reproject it first, e.g. with ",
          "{.code terra::project(x, \"EPSG:4326\", method = \"{method}\")}",
          hint,
          "."
        )
      )
    )
  }

  x
}

# Spatial extents -----

# Extent of a raster as a named vector (`xmin`, `xmax`, `ymin`, `ymax`).
extent_values <- function(x) {
  if (inherits(x, "SpatRaster")) {
    return(as.vector(terra::ext(x)))
  }

  e <- raster::extent(x)

  c(xmin = e@xmin, xmax = e@xmax, ymin = e@ymin, ymax = e@ymax)
}

# A raster without a CRS is assumed to be in longitude/latitude (WGS 84), if
# its coordinates allow it.
assert_lonlat_extent <- function(x, name) {
  e <- extent_values(x)

  if (
    e[["xmin"]] < -180.5 || e[["xmax"]] > 360.5 ||
      e[["ymin"]] < -90.5 || e[["ymax"]] > 90.5
  ) {
    cli::cli_abort(
      c(
        paste0(
          "{.strong {cli::col_red(name)}} has no coordinate reference ",
          "system (CRS), and its coordinates are not longitude/latitude."
        ),
        "i" = paste0(
          "Set its CRS, e.g. with {.code terra::crs(x) <- \"EPSG:32633\"}."
        )
      )
    )
  }

  cli::cli_warn(
    paste0(
      "{.strong {name}} has no coordinate reference system (CRS). Its ",
      "coordinates are assumed to be longitude/latitude (WGS 84 / ",
      "EPSG:4326)."
    )
  )

  invisible(TRUE)
}

# Share of the area of `bb_area` (WGS 84) within the extent `e` (`xmin`,
# `xmax`, `ymin`, `ymax`, in longitude/latitude).
area_share <- function(bb_area, e) {
  area <- terra::vect(sf::st_geometry(bb_area))
  total <- sum(terra::expanse(area))

  if (
    e[["xmax"]] <= e[["xmin"]] || e[["ymax"]] <= e[["ymin"]] || total <= 0
  ) {
    return(0)
  }

  inside <- terra::crop(area, terra::ext(e))

  if (nrow(inside) == 0) {
    return(0)
  }

  min(1, sum(terra::expanse(inside)) / total)
}

# Abort when the extent of the raster `x` does not overlap `bb_area`, and warn
# when it covers less than 99% of it. `name` (which can contain `cli` markup)
# describes `x`, and `consequence` explains what happens to the part of
# `bb_area` outside `x`.
check_area_coverage <- function(x, bb_area, name, consequence) {
  e <- extent_values(x)
  share <- area_share(bb_area, e)

  if (share <= 0) {
    area <- round(sf::st_bbox(bb_area), 4) #nolint
    e <- round(e, 4)

    cli::cli_abort(
      c(
        paste0(name, " does not overlap {.strong bb_area}."),
        "i" = paste0(
          "Extent of ", name, ": ",
          "x {e[['xmin']]} to {e[['xmax']]}, y {e[['ymin']]} to {e[['ymax']]}."
        ),
        "i" = paste0(
          "Extent of {.strong bb_area}: ",
          "x {area[['xmin']]} to {area[['xmax']]}, ",
          "y {area[['ymin']]} to {area[['ymax']]} ",
          "(longitude/latitude)."
        )
      )
    )
  } else if (share < 0.99) {
    cli::cli_warn(
      c(
        paste0(
          name,
          " covers only {round(share * 100, 1)}% of {.strong bb_area}."
        ),
        "i" = consequence
      )
    )
  }

  invisible(share)
}

# Transform `sf`/`sfc` objects to WGS 84 (EPSG:4326), the CRS of the friction
# surfaces, and return an `sf` object.
as_wgs84 <- function(x, name = deparse(substitute(x))) {
  if (is.null(x)) {
    return(NULL)
  }

  if (is.na(sf::st_crs(x))) {
    cli::cli_abort(
      "{.strong {cli::col_red(name)}} must have a defined CRS."
    )
  }

  if (inherits(x, "sfc")) x <- sf::st_as_sf(x)

  if (!isTRUE(sf::st_crs(x) == sf::st_crs(4326))) {
    x <- sf::st_transform(x, 4326)
  }

  x
}
