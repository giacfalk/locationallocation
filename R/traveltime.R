#' Generate a travel time map
#'
#' @description
#'
#' `traveltime()` generates a map of the travel time (in minutes) to the
#' nearest facility, based on the input facilities, area of interest, and
#' travel mode.
#'
#' See the [`friction()`][friction] function for details on how the friction
#' layer is generated, and [`r5r_engine()`][r5r_engine()] to compute travel
#' times on the street network with the `r5r` package instead.
#'
#' @details
#'
#' All facilities within the extent of the friction surface (i.e., the
#' bounding box of `bb_area`) are used as sources, including those located
#' just outside the boundary of `bb_area`, since they can still serve demand
#' within it. The resulting travel time map is masked to `bb_area`. Cells that
#' cannot be reached from any facility (e.g., cells with no friction data, such
#' as open water) have an infinite travel time.
#'
#' Travel times are computed with the accumulated cost algorithm of
#' [`gdistance::accCost()`][gdistance::accCost()] (16 neighbors), from the
#' center of the cells of the facilities to the center of the other cells.
#' The [`traveltime`](https://cran.r-project.org/package=traveltime) package
#' (Ryan et al., 2025) offers a similar computation, with
#' [`terra::costDist()`][terra::costDist()] (8 neighbors); its friction
#' surfaces can be used here via `surface`. Travel times from
#' `terra::costDist()` are measured from the edge of the cells of the
#' facilities rather than from their center, so they are shorter by about half
#' the time needed to cross a cell (e.g., 6 minutes when walking at 5 km/h on
#' a 1 km grid).
#'
#' @template params-facilities
#' @inheritParams friction
#' @param engine (optional) A routing engine defined with
#'   [`r5r_engine()`][r5r_engine()], used to compute travel times on the
#'   street network instead of on a friction surface. `res_output` then sets
#'   the resolution of the travel time map, and the friction arguments
#'   (`mode`, `cache`, `file`, `roads`, `road_speeds` and `surface`) are
#'   ignored (default: `NULL`).
#'
#' @return An [invisible][base::invisible] [`list`][base::list] of class
#'   `traveltime` with the following elements:
#'   - `travel_time`: A [`RasterLayer`][raster::raster()] object with the travel
#'     time (in minutes) to the nearest facility.
#'   - `friction`: A [`list`][base::list] with the outputs of the
#'     [`friction()`][friction] function (`NULL` with a routing `engine`).
#'   - `engine`: The routing `engine`, if used.
#'
#' @references
#'
#' Ryan, G. E., Tierney, N., Golding, N., & Weiss, D. J. (2025). traveltime:
#' An R package to calculate travel time across a landscape from user-specified
#' locations. *Gates Open Research*, *9*, 50.
#' \doi{10.12688/gatesopenres.16356.1}
#'
#' @family travel time functions
#' @keywords spatial
#' @export
#'
#' @examples
#' # Offline example with a bundled copy of the walking surface for Naples
#' friction_file <- system.file(
#'   "extdata", "naples-friction-walk.tif",
#'   package = "locationallocation"
#' )
#'
#' traveltime_data <-
#'   naples_fountains |>
#'   traveltime(
#'     bb_area = naples_shape,
#'     res_output = 1000,
#'     surface = friction_file
#'   )
#'
#' traveltime_data
#'
#' \donttest{
#' # Download the friction surface (requires an internet connection)
#' traveltime_data <-
#'   naples_fountains |>
#'   traveltime(bb_area = naples_shape, mode = "walk", res_output = 100)
#' }
traveltime <- function(
  facilities,
  bb_area,
  mode = "walk",
  dowscaling_model_type = NULL,
  res_output = 100,
  cache = FALSE,
  file = NULL,
  roads = NULL,
  road_speeds = default_road_speeds(),
  surface = NULL,
  engine = NULL
) {
  if (missing(facilities) || is.null(facilities)) {
    cli::cli_abort(
      c(
        paste0(
          "{.strong facilities} is required: {.fn traveltime} maps the ",
          "travel time to existing facilities."
        ),
        "i" = paste0(
          "To allocate facilities from scratch and reuse the friction ",
          "surface across calls, compute it with {.fn friction} and pass it ",
          "to {.fn allocation} or {.fn allocation_discrete} via ",
          "{.arg traveltime}, with {.code facilities = NULL}."
        )
      )
    )
  }

  assert_facilities(facilities)
  assert_bb_area(bb_area)
  checkmate::assert_choice(mode, choices = c("walk", "fastest"))
  warn_dowscaling_model_type(dowscaling_model_type)
  checkmate::assert_count(res_output, positive = TRUE, null.ok = TRUE)
  checkmate::assert_flag(cache)
  checkmate::assert_string(file, null.ok = TRUE)
  assert_surface(surface)
  assert_engine(engine, null_ok = TRUE)

  facilities <- as_wgs84(facilities)
  bb_area <- as_wgs84(bb_area)

  if (!is.null(engine)) {
    warn_ignored_with_engine(surface = surface, file = file, roads = roads)

    travel_time <- engine_traveltime(engine, facilities, bb_area, res_output)

    out <-
      list(
        travel_time = mask_raster_to_polygon(travel_time, bb_area),
        friction = NULL,
        engine = engine
      ) |>
      `class<-`(c("traveltime", "list"))

    return(invisible(out))
  }

  friction_data <-
    bb_area |>
    friction(
      mode = mode,
      res_output = res_output,
      cache = cache,
      file = file,
      roads = roads,
      road_speeds = road_speeds,
      surface = surface
    )

  points <- points_xy(facilities, within = friction_data$friction_layer)

  if (nrow(points) == 0) {
    cli::cli_abort(
      paste0(
        "None of the {.strong facilities} fall within the extent of ",
        "{.strong bb_area}."
      )
    )
  }

  cli::cli_progress_step("Computing travel time map")

  # Run the accumulated cost algorithm to make the final output map.
  # This can be quite slow (potentially hours) for large areas.
  travel_time <-
    friction_data$geocorrection_matrix |>
    gdistance::accCost(points) |>
    mask_raster_to_polygon(bb_area)

  names(travel_time) <- "travel_time"

  cli::cli_progress_done()

  list(
    travel_time = travel_time,
    friction = friction_data
  ) |>
    `class<-`(c("traveltime", "list")) |>
    invisible()
}

# Warn about the friction arguments supplied together with a routing engine.
warn_ignored_with_engine <- function(...) {
  supplied <- names(Filter(Negate(is.null), list(...)))

  if (length(supplied) > 0) {
    cli::cli_warn(
      paste0(
        "{.strong {supplied}} {?is/are} ignored when a routing ",
        "{.strong engine} is used."
      )
    )
  }

  invisible(TRUE)
}
