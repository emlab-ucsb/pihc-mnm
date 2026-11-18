# Helper functions for the gfwr test pipeline (_targets_00_gfwr_test.R).
#
# Approach (free GFW API, no BigQuery cost). Two complementary pulls, because since 2026-11-03 the GFW
# 4Wings report no longer serves vessel-level results split by grid cell (group-by VESSEL_ID/MMSI with
# spatial-aggregation=false returns HTTP 404; gfwr 3.0 can't set spatial-aggregation):
#   A. Gridded hours by flag and gear (gfwr::gfw_ais_fishing_hours, group_by = "FLAGANDGEARTYPE") at the
#      highest resolution (0.01 deg) everywhere, by rectangular tiles covering the whole study area;
#      each cell x flag x gear row is joined, by its cell centre, to EVERY area of zones.gpkg it falls in
#      (areas overlap across layers, never within one) -> hours by area x month x flag x gear.
#   B. Vessel-level reports per area (direct API call, spatial-aggregation=true, group-by=VESSEL_ID)
#      -> one row per vessel per area and month (vessel counts, vessel lists, entry/exit dates).
# Periods: each calendar year pulled MONTHLY (yearly totals = sum of months), plus the exact reopening
# window (Apr 25 - Aug 8, 2025) as a single block. Every request is cached as .rds so a run resumes.

# ---- Area selection ---------------------------------------------------------------

# Areas for Research Question 1 (effort in and around PIHMNM and RAMNM): drops Papahanaumokuakea (its
# monument areas and rings) and the Hawaii EEZ (Q4), and the "US EEZs" region (it includes Hawaii; the
# individual EEZs cover the study's US EEZs). Keeps the high seas / other EEZs regions.
select_q1_areas <- function(areas) {
  drop <- (areas$layer %in% c("monument", "buffer") & areas$monument %in% "PMNM") |
    areas$area_id %in% c("EEZ-HI", "REGION-US")
  areas[!drop, ]
}

# ---- Tiles --------------------------------------------------------------------

# Rectangular tiles of `size` degrees that intersect `zones`, aligned on a grid in 0-360 longitude so
# no tile crosses the antimeridian; returned in -180/180 with tile_id and bbox columns.
make_tiles <- function(zones, size) {
  old_s2 <- sf::sf_use_s2(FALSE)
  on.exit(suppressMessages(sf::sf_use_s2(old_s2)), add = TRUE)
  g <- suppressWarnings(suppressMessages(sf::st_union(sf::st_shift_longitude(sf::st_geometry(zones)))))
  bb <- sf::st_bbox(g)
  xs <- seq(floor(bb["xmin"] / size) * size, ceiling(bb["xmax"] / size) * size - size, by = size)
  ys <- seq(floor(bb["ymin"] / size) * size, ceiling(bb["ymax"] / size) * size - size, by = size)
  grid <- expand.grid(x0 = xs, y0 = ys)
  polys <- lapply(seq_len(nrow(grid)), function(i) {
    x0 <- grid$x0[i]; y0 <- grid$y0[i]
    sf::st_polygon(list(rbind(c(x0, y0), c(x0 + size, y0), c(x0 + size, y0 + size), c(x0, y0 + size), c(x0, y0))))
  })
  tiles <- sf::st_sf(grid, geometry = sf::st_sfc(polys, crs = 4326))
  keep <- lengths(suppressMessages(sf::st_intersects(tiles, g))) > 0
  tiles <- tiles[keep, ]
  tiles$xmin <- ifelse(tiles$x0 >= 180, tiles$x0 - 360, tiles$x0)
  tiles$xmax <- tiles$xmin + size
  tiles$ymin <- tiles$y0
  tiles$ymax <- tiles$y0 + size
  tiles$tile_id <- sprintf("%s%03d_%s%02d", ifelse(tiles$xmin < 0, "W", "E"), abs(tiles$xmin),
                           ifelse(tiles$ymin < 0, "S", "N"), abs(tiles$ymin))
  sf::st_drop_geometry(tiles)[, c("tile_id", "xmin", "xmax", "ymin", "ymax")]
}

# ---- Periods ------------------------------------------------------------------

# Calendar years (pulled MONTHLY) plus the reopening window (one block) for `window_years` only.
# GFW date ranges are requested as [start, end): end is the day after the last day.
make_periods <- function(years, data_end, window_start_md, window_end_md, window_years) {
  yearly <- data.frame(
    period_type = "year", period_id = paste0("Y", years), year = years,
    temporal = "MONTHLY",
    start_date = sprintf("%d-01-01", years),
    end_date = pmin(sprintf("%d-01-01", years + 1), as.character(as.Date(data_end) + 1))
  )
  window <- data.frame(
    period_type = "reopening_window", period_id = paste0("W", window_years), year = window_years,
    temporal = "ENTIRE",
    start_date = sprintf("%d-%s", window_years, window_start_md),
    end_date = as.character(as.Date(sprintf("%d-%s", window_years, window_end_md)) + 1)
  )
  out <- rbind(yearly, window)
  out[as.Date(out$start_date) <= as.Date(data_end), ]
}

# All tile x period requests (0.01 deg)
make_requests <- function(tiles, periods) {
  req <- merge(tiles, periods, by = NULL)
  req$request_id <- paste("HIGH", req$period_id, req$tile_id, sep = "_")
  req
}

# ---- Pull -----------------------------------------------------------------------

# Pulls one request (one tile x period) at 0.01 deg and caches it as .rds under cache_dir.
# Returns the file path (for format = "file" targets). Skips the API call if the file exists.
pull_gfwr_request <- function(request, cache_dir, filter_by = NULL, max_tries = 6) {
  stopifnot(nrow(request) == 1)
  path <- file.path(cache_dir, "grid", request$period_id, paste0(request$tile_id, ".rds"))
  if (file.exists(path)) return(path)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  region <- sf::st_as_sf(sf::st_as_sfc(sf::st_bbox(
    c(xmin = request$xmin, xmax = request$xmax, ymin = request$ymin, ymax = request$ymax), crs = 4326
  )))
  r <- with_retries(request$request_id, max_tries, function() {
    gfwr::gfw_ais_fishing_hours(
      spatial_resolution = "HIGH",
      # MONTHLY for calendar years; YEARLY returns one block for the whole [start, end) range
      temporal_resolution = if (request$temporal == "MONTHLY") "MONTHLY" else "YEARLY",
      group_by = "FLAGANDGEARTYPE", # vessel-level grids are no longer served (see header)
      filter_by = filter_by,
      start_date = request$start_date, end_date = request$end_date,
      region_source = "USER_SHAPEFILE", region = region
    )
  })
  # One row per cell x month (or block) x flag x gear
  r <- if (is.null(r) || nrow(r) == 0) data.frame() else janitor::clean_names(as.data.frame(r))
  r$request_id <- rep(request$request_id, nrow(r))
  saveRDS(r, path)
  path
}

# Runs f() up to max_tries times with exponential backoff; stops on the last failure
with_retries <- function(label, max_tries, f) {
  for (k in seq_len(max_tries)) {
    r <- tryCatch(f(), error = function(e) e)
    if (!inherits(r, "error")) return(r)
    message(sprintf("%s: attempt %d failed (%s)", label, k, conditionMessage(r)))
    if (k == max_tries) stop(r)
    Sys.sleep(2^k)
  }
}

# ---- Vessel-level reports per area (direct API call) ----------------------------

# All area x period requests for the vessel-level reports
make_vessel_requests <- function(areas, periods) {
  req <- merge(data.frame(area_id = areas$area_id, layer = areas$layer, area_type = areas$area_type),
               periods, by = NULL)
  req$request_id <- paste("VESSELS", req$period_id, req$area_id, sep = "_")
  req
}

# Pulls the vessel-level fishing effort report for one area x period and caches it as .rds.
# 4Wings report with spatial-aggregation=true and group-by=VESSEL_ID: one row per vessel (and month,
# for calendar years) for the whole polygon. Very large areas are simplified first to keep the request
# small; this only affects which edge cells GFW includes. Returns the file path.
pull_vessel_report <- function(request, areas, cache_dir, filter_by = NULL, simplify_deg = 0.05, max_tries = 6) {
  stopifnot(nrow(request) == 1)
  path <- file.path(cache_dir, "vessels", request$period_id, paste0(request$area_id, ".rds"))
  if (file.exists(path)) return(path)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)

  zone <- sf::st_sf(geometry = sf::st_geometry(areas[areas$area_id == request$area_id, ]))
  stopifnot(nrow(zone) == 1)
  if (request$area_type %in% c("high_seas", "other_eez", "us_eez")) {
    old_s2 <- sf::sf_use_s2(FALSE)
    on.exit(suppressMessages(sf::sf_use_s2(old_s2)), add = TRUE)
    zone <- suppressWarnings(suppressMessages(sf::st_make_valid(
      sf::st_simplify(zone, dTolerance = simplify_deg, preserveTopology = TRUE)
    )))
  }
  body <- gfwr:::sf_to_geojson(zone, endpoint = "raster") # same GeoJSON body gfwr builds

  resp <- with_retries(request$request_id, max_tries, function() {
    httr2::request("https://gateway.api.globalfishingwatch.org/v3/4wings/report") |>
      httr2::req_url_query(
        `spatial-resolution` = "HIGH",
        `temporal-resolution` = request$temporal, # MONTHLY for calendar years, ENTIRE for the window
        `spatial-aggregation` = "true",
        `group-by` = "VESSEL_ID",
        `datasets[0]` = "public-global-fishing-effort:latest",
        `date-range` = paste(request$start_date, request$end_date, sep = ","),
        `filters[0]` = filter_by,
        format = "JSON"
      ) |>
      httr2::req_headers(Authorization = paste("Bearer", gfwr::gfw_auth()), `Content-Type` = "application/json") |>
      httr2::req_body_raw(body) |>
      httr2::req_user_agent(gfwr::gfw_user_agent()) |>
      httr2::req_perform()
  })

  # entries: [ { "<dataset>": [ {vessel record}, ... ] } ]; an empty result has a null / empty list
  j <- httr2::resp_body_json(resp, simplifyVector = FALSE)
  recs <- Filter(is.list, unlist(lapply(j$entries, function(e) unlist(unname(e), recursive = FALSE)), recursive = FALSE))
  v <- if (length(recs) == 0) data.frame() else janitor::clean_names(as.data.frame(dplyr::bind_rows(
    lapply(recs, function(x) lapply(x, function(val) if (is.null(val)) NA else val))
  )))
  if (nrow(v) > 0) {
    v$area_id <- request$area_id; v$layer <- request$layer; v$area_type <- request$area_type
    v$period_type <- request$period_type; v$period_id <- request$period_id; v$year <- request$year
  }
  saveRDS(v, path)
  path
}

# ---- Join cells to areas ----------------------------------------------------------

# Reads a cached grid pull and joins each row, by its 0.01 deg cell centre, to every area it falls in.
# Returns one row per data row x area (time_range = month, or the window block).
assign_cells_to_areas <- function(path, request, areas) {
  d <- readRDS(path)
  if (nrow(d) == 0) return(NULL)
  stopifnot(all(c("lat", "lon", "apparent_fishing_hours") %in% names(d)))
  cells <- unique(d[c("lat", "lon")]) # Lat / Lon are the lower-left corner of the cell
  old_s2 <- sf::sf_use_s2(FALSE)
  on.exit(suppressMessages(sf::sf_use_s2(old_s2)), add = TRUE)
  centres <- sf::st_as_sf(data.frame(cells, x = cells$lon + 0.005, y = cells$lat + 0.005),
                          coords = c("x", "y"), crs = 4326)
  a <- areas[, c("area_id", "layer", "area_type")]
  hit <- sf::st_drop_geometry(suppressMessages(sf::st_join(centres, a, join = sf::st_intersects, left = FALSE)))
  stopifnot(!anyDuplicated(hit[c("lat", "lon", "layer")])) # areas don't overlap within a layer
  out <- merge(d, hit, by = c("lat", "lon"))
  if (nrow(out) == 0) return(NULL)
  # Monthly blocks come as "YYYY-MM", single blocks as a number: keep one type so parts can be combined
  out$time_range <- as.character(out$time_range)
  # Sum to area x month x flag x gear right away (cell-level rows would be tens of millions over the
  # whole study area; maps read the cached cell files directly)
  out <- out |>
    dplyr::group_by(layer, area_id, area_type, time_range, flag, geartype) |>
    dplyr::summarise(apparent_fishing_hours = sum(apparent_fishing_hours), n_cells = dplyr::n(), .groups = "drop")
  out$period_type <- request$period_type
  out$period_id <- request$period_id
  out$year <- request$year
  out
}

# ---- Summaries ------------------------------------------------------------------

# Fishing hours by area x period x month (time_range) x flag x gear. Only add up areas of one layer.
summarise_hours_by_area <- function(effort) {
  effort |>
    dplyr::group_by(layer, area_id, area_type, period_type, period_id, year, time_range, flag, geartype) |>
    dplyr::summarise(fishing_hours = sum(apparent_fishing_hours, na.rm = TRUE), .groups = "drop")
}

# Vessel counts by area x period (calendar year or window): distinct vessels over all its months
summarise_vessels_by_area <- function(vessels) {
  vessels |>
    dplyr::group_by(layer, area_id, area_type, period_type, period_id, year) |>
    dplyr::summarise(
      n_vessels = dplyr::n_distinct(vessel_id),
      n_us_longline = dplyr::n_distinct(vessel_id[grepl("LONGLINE", geartype)]),
      n_us_purse_seine = dplyr::n_distinct(vessel_id[grepl("PURSE_SEINE", geartype)]),
      vessel_hours = sum(hours, na.rm = TRUE),
      .groups = "drop"
    )
}

# Vessel counts by area x month (calendar-year periods only)
summarise_vessels_by_area_month <- function(vessels) {
  vessels |>
    dplyr::filter(period_type == "year") |>
    dplyr::group_by(layer, area_id, area_type, month = date, geartype) |>
    dplyr::summarise(n_vessels = dplyr::n_distinct(vessel_id), hours = sum(hours, na.rm = TRUE), .groups = "drop")
}

# Reopening check: the reopened band (PIHMNM expansion areas) during the 2025 window: hours (gridded)
# and vessels (vessel-level), to compare with the NOAA PIFSC report (7 Hawaii longliners at Johnston).
summarise_reopening <- function(hours_by_area, vessels_by_area) {
  band <- function(d) dplyr::filter(d, period_type == "reopening_window", grepl("^PIHMNM-.*-expansion$", area_id))
  h <- band(hours_by_area) |>
    dplyr::group_by(area_id, year) |>
    dplyr::summarise(fishing_hours = sum(fishing_hours), .groups = "drop")
  v <- band(vessels_by_area) |> dplyr::select(area_id, year, n_vessels, n_us_longline, n_us_purse_seine)
  dplyr::full_join(h, v, by = c("area_id", "year")) |> dplyr::arrange(area_id, year)
}

# Writes a data frame as CSV and returns the path (for format = "file" targets)
write_csv_file <- function(x, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(x, path)
  path
}
