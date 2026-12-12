#' Routing engine based on r5r
#'
#' @description
#'
#' `r5r_engine()` defines a routing engine based on the
#' [`r5r`](https://ipea.github.io/r5r/) package (Pereira et al., 2021),
#' which computes travel times on the street network (and public transport
#' network, if available) with the R5 routing engine. It can be passed to the
#' `engine` argument of [`traveltime()`][traveltime()],
#' [`allocation()`][allocation()] and
#' [`allocation_discrete()`][allocation_discrete()] instead of the friction
#' surfaces used by default.
#'
#' @details
#'
#' ## Choosing between friction surfaces and r5r
#'
#' Friction surfaces (the default) cover the whole world, from the city to
#' the national scale, and need no data other than the area of interest. They
#' are the recommended approach for regional and national analyses, and where
#' street network data are incomplete.
#'
#' The r5r engine routes on the street network itself. It accounts for
#' one-way streets, for barriers that can only be crossed at specific points
#' (e.g., rivers crossed at bridges, railways, motorways), and for public
#' transport timetables. It is well suited to city-scale analyses, where these
#' details matter. It requires Java (JDK 21 or later) and an OpenStreetMap
#' extract (`.pbf` file) of the area, and travel time computations are slower
#' than on a friction surface, especially for large areas or many candidate
#' locations.
#'
#' ## How travel times are computed
#'
#' Travel times are computed from the facilities (or candidate locations) to
#' the centroids of the cells of the analysis grid: the grid of `demand` in
#' [`allocation()`][allocation()] and
#' [`allocation_discrete()`][allocation_discrete()], or a grid of about
#' `res_output` meters in [`traveltime()`][traveltime()]. Origins and
#' destinations are snapped to the street network by r5r. Cells that cannot be
#' reached within `max_trip_duration` minutes have an infinite travel time.
#'
#' When the direction of travel matters (e.g., driving on one-way streets, or
#' public transport), the travel times from the facilities approximate those
#' to the facilities.
#'
#' ## Comparison with friction surfaces
#'
#' Walking times on the street network are usually longer than on the
#' walking friction surface of the Malaria Atlas Project. r5r walks at 3.6
#' km/h by default (set `walk_speed` to change it), along the streets, while
#' the friction surface assumes about 5 km/h on flat terrain, in a straight
#' line from cell to cell. For instance, with the example data of r5r for
#' Porto Alegre, Brazil, the median walking time to the nearest healthcare
#' facility was 14 minutes with r5r, 11 minutes with `walk_speed = 5`, and 7
#' minutes on the friction surface.
#'
#' @param network An `r5r_network` object built with `r5r::build_network()`
#'   from an OpenStreetMap extract (`.pbf` file) of the area of interest.
#' @param mode (optional) A [`character`][base::character()] vector with the
#'   transport mode(s), passed to `r5r::travel_time_matrix()`, e.g. `"WALK"`,
#'   `"BICYCLE"`, `"CAR"`, or `c("WALK", "TRANSIT")` (default: `"WALK"`).
#' @param max_trip_duration (optional) A positive
#'   [integerish][checkmate::test_integerish()] number indicating the maximum
#'   trip duration (in minutes). Cells that cannot be reached within it have
#'   an infinite travel time. It must be larger than the `objectiveminutes` of
#'   the allocation functions (default: `120`).
#' @param ... Other arguments passed to `r5r::travel_time_matrix()`, e.g.
#'   `departure_datetime`, `walk_speed` or `bike_speed`.
#'
#' @return A [`list`][base::list] of class `r5r_engine` with the elements
#'   `network`, `mode`, `max_trip_duration` and `args` (the arguments in
#'   `...`).
#'
#' @family travel time functions
#' @keywords spatial
#' @export
#'
#' @references
#'
#' Pereira, R. H. M., Saraiva, M., Herszenhut, D., Braga, C. K. V., & Conway,
#' M. W. (2021). r5r: Rapid realistic routing on multimodal transport networks
#' with R5 in R. *Findings*, 21262. \doi{10.32866/001c.21262}
#'
#' @examples
#' \dontrun{
#' # Requires the r5r package, Java (JDK 21 or later), and an OpenStreetMap
#' # extract (.pbf file) of the area in `data_path`
#' network <- r5r::build_network(data_path = "path/to/osm/folder")
#'
#' engine <- r5r_engine(network, mode = "WALK", walk_speed = 4.5)
#'
#' traveltime_data <-
#'   naples_fountains |>
#'   traveltime(bb_area = naples_shape, res_output = 100, engine = engine)
#'
#' allocation_data <-
#'   naples_population |>
#'   allocation(
#'     bb_area = naples_shape,
#'     facilities = naples_fountains,
#'     engine = engine,
#'     objectiveminutes = 15,
#'     objectiveshare = NULL,
#'     n_fac = 5
#'   )
#'
#' r5r::stop_r5(network)
#' }
r5r_engine <- function(network, mode = "WALK", max_trip_duration = 120, ...) {
  if (!requireNamespace("r5r", quietly = TRUE)) {
    cli::cli_abort(
      c(
        "The {.pkg r5r} package is required by {.fn r5r_engine}.",
        "i" = "Install it with {.code install.packages(\"r5r\")}."
      )
    )
  }

  if (!inherits(network, c("r5r_network", "jobjRef"))) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red('network')}} must be an {.strong r5r_network} ",
        "object built with {.code r5r::build_network()}."
      )
    )
  }

  checkmate::assert_character(mode, any.missing = FALSE, min.len = 1)
  checkmate::assert_count(max_trip_duration, positive = TRUE)

  args <- list(...)

  reserved <- c(
    "r5r_network", "r5r_core", "origins", "destinations", "mode",
    "max_trip_duration", "verbose", "progress", "output_dir"
  )

  if (any(names(args) %in% reserved)) {
    cli::cli_abort(
      paste0(
        "{.strong {intersect(names(args), reserved)}} cannot be passed via ",
        "{.arg ...}."
      )
    )
  }

  list(
    network = network,
    mode = mode,
    max_trip_duration = max_trip_duration,
    args = args
  ) |>
    `class<-`(c("r5r_engine", "list"))
}

#' @export
print.r5r_engine <- function(x, ...) {
  cli::cli_text("{.strong r5r routing engine}")
  cli::cli_ul()
  cli::cli_li("Mode: {x$mode}")
  cli::cli_li("Maximum trip duration: {x$max_trip_duration} minutes")

  if (length(x$args) > 0) {
    cli::cli_li("Other arguments: {names(x$args)}")
  }

  cli::cli_end()

  invisible(x)
}

assert_engine <- function(x, null_ok = FALSE) {
  if (is.null(x) && isTRUE(null_ok)) {
    return(invisible(TRUE))
  }

  name <- deparse(substitute(x)) #nolint

  if (!inherits(x, "r5r_engine")) {
    cli::cli_abort(
      paste0(
        "{.strong {cli::col_red(name)}} must be an output object from the ",
        "{.strong {cli::col_blue('r5r_engine()')}} function."
      )
    )
  }

  invisible(TRUE)
}

# Travel times (minutes) from `origins` to `destinations` (two-column x, y
# coordinate matrices in WGS 84), as a matrix with a row per destination and a
# column per origin. Pairs that cannot be reached within the maximum trip
# duration have an infinite travel time.
r5r_travel_times <- function(engine, origins, destinations) {
  origins <- as.matrix(origins)
  destinations <- as.matrix(destinations)

  from <- data.frame(
    id = as.character(seq_len(nrow(origins))),
    lon = origins[, 1],
    lat = origins[, 2]
  )

  to <- data.frame(
    id = as.character(seq_len(nrow(destinations))),
    lon = destinations[, 1],
    lat = destinations[, 2]
  )

  result <- do.call(
    r5r::travel_time_matrix,
    c(
      list(
        engine$network,
        origins = from,
        destinations = to,
        mode = engine$mode,
        max_trip_duration = engine$max_trip_duration,
        verbose = FALSE,
        progress = FALSE
      ),
      engine$args
    )
  )

  out <- matrix(Inf, nrow = nrow(destinations), ncol = nrow(origins))
  column <- grep("^travel_time", names(result), value = TRUE)[1]
  travel_time <- result[[column]]
  ok <- !is.na(travel_time)

  out[cbind(
    as.integer(result$to_id[ok]),
    as.integer(result$from_id[ok])
  )] <- travel_time[ok]

  out
}

# Router of the allocation routines for a routing engine: travel times are
# computed to the centroids of the cells `cells` of `template`.
engine_router <- function(engine, template, cells) {
  list(engine = engine, template = template, cells = cells) |>
    `class<-`("engine_router")
}

is_engine_router <- function(router) inherits(router, "engine_router")

# Travel time map from `facilities` with a routing engine, on a grid of about
# `res_output` meters covering `bb_area`.
engine_traveltime <- function(engine, facilities, bb_area, res_output) {
  if (is.null(res_output)) {
    cli::cli_abort(
      paste0(
        "{.strong res_output} must be a number of meters when a routing ",
        "{.strong engine} is used."
      )
    )
  }

  grid <- raster::raster(area_grid(bb_area, res_output))
  inside <- which(inside_polygon(grid, bb_area))
  xy <- points_xy(facilities, within = grid)

  if (nrow(xy) == 0) {
    cli::cli_abort(
      paste0(
        "None of the {.strong facilities} fall within the extent of ",
        "{.strong bb_area}."
      )
    )
  }

  cli::cli_progress_step(
    paste0(
      "Computing travel times with r5r ({nrow(xy)} origin{?s}, ",
      "{length(inside)} cells)"
    )
  )

  values <- rep(NA_real_, raster::ncell(grid))
  values[inside] <- row_min(
    r5r_travel_times(engine, xy, raster::xyFromCell(grid, inside))
  )

  cli::cli_progress_done()

  values_to_raster(values, grid)
}

# Grid of about `res_output` meters covering the bounding box of `bb_area`
# (WGS 84).
area_grid <- function(bb_area, res_output) {
  e <- sf::st_bbox(bb_area)
  lat <- mean(c(e[["ymin"]], e[["ymax"]]))

  terra::rast(
    terra::ext(e[["xmin"]], e[["xmax"]], e[["ymin"]], e[["ymax"]]),
    resolution = c(
      res_output / (111320 * cos(lat * pi / 180)),
      res_output / 110574
    ),
    crs = "EPSG:4326"
  )
}

# Row minima of a matrix.
row_min <- function(x) {
  if (ncol(x) == 1) {
    return(x[, 1])
  }

  do.call(pmin, lapply(seq_len(ncol(x)), \(j) x[, j]))
}
