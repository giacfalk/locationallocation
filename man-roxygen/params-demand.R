#' @param demand A [`RasterLayer`][raster::raster()] or single-layer
#'   [`SpatRaster`][terra::rast()] object with the demand (e.g., number of
#'   people per cell), in geographic coordinates (WGS 84). It defines the grid
#'   of the analysis. Demand is summed over cells, so it must be an amount per
#'   cell, not an index or a rate (e.g., a vulnerability score).
