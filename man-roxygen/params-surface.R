#' @param surface (optional) A friction surface (minutes per meter) used
#'   instead of downloading the Malaria Atlas Project surfaces: the path to a
#'   raster file, or a [`SpatRaster`][terra::rast()] or
#'   [`RasterLayer`][raster::raster()] object (e.g., the output of
#'   `traveltime::get_friction_surface()`). It is used as the walking-only
#'   surface, except when it is used at its native resolution (`res_output`
#'   is `NULL` or `>= 1000`), where it is used as is whatever the `mode`. See
#'   the *Friction surfaces supplied by the user* section of
#'   [`friction()`][friction()] (default: `NULL`).
