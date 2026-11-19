# Data and rendering helpers for the Q1 slides (pipeline 00). The figures themselves are in
# r/functions_figures_gg.R; this file builds the tables and grids they read, and renders the slides.

# ---- Small helpers ------------------------------------------------------------------

# Months covered by the Q1 data, as "YYYY-MM"
q1_months <- function(end = "2026-09") {
  format(seq(as.Date("2015-01-01"), as.Date(paste0(end, "-01")), by = "month"), "%Y-%m")
}

# GFW gear type -> "longline" / "purse_seine" / "other"
gear_group <- function(x) ifelse(grepl("longline", x, ignore.case = TRUE), "longline",
                          ifelse(grepl("purse", x, ignore.case = TRUE), "purse_seine", "other"))

# Value of a long table for given keys, 0 when missing
val <- function(d, col = "hours", ...) {
  f <- list(...); r <- d
  for (k in names(f)) r <- r[r[[k]] %in% f[[k]], , drop = FALSE]
  if (nrow(r) == 0) 0 else sum(r[[col]])
}

# ---- Tables for the charts ----------------------------------------------------------

# Series used by the slide charts, from hours_by_area (area x month x flag x gear) and the vessel reports
build_q1_data <- function(hours_by_area, vessels, areas_all) {
  h <- dplyr::mutate(hours_by_area, gear = gear_group(geartype))
  v <- dplyr::mutate(vessels, gear = gear_group(geartype))
  hy <- dplyr::filter(h, period_type == "year")
  hm <- dplyr::rename(hy, month = time_range)
  band <- function(d) dplyr::filter(d, grepl("^PIHMNM-.*-expansion$", area_id))
  site_of <- function(id) sub("^PIHMNM-(..)-expansion$", "\\1", id)
  # Q1 study area split into areas that don't overlap: the six US EEZs, the high seas and other EEZs
  dom <- dplyr::filter(hm, layer == "eez" | area_id %in% c("REGION-HS", "REGION-OTHER"))
  mon <- dplyr::filter(hm, layer == "monument", grepl("^PIHMNM-", area_id)) # PIHMNM only (Rose Atoll is a separate monument)
  sumh <- function(d, ...) dplyr::summarise(dplyr::group_by(d, ...), hours = sum(fishing_hours), .groups = "drop")
  nves <- function(d, ...) dplyr::summarise(dplyr::group_by(d, ...), vessels = dplyr::n_distinct(vessel_id), .groups = "drop")
  vy <- dplyr::filter(v, period_type == "year", gear != "other")
  list(
    band_month = sumh(band(hm), month, gear),
    band_month_site = dplyr::mutate(sumh(band(hm), month, area_id, gear), site = site_of(area_id)),
    band_month_vessels = nves(band(vy), month = date, gear),
    total_month = sumh(dom, month, gear),
    mon_month = sumh(mon, month, gear),
    where_year = dplyr::mutate(sumh(dom, year, gear, layer, area_id),
                               k = dplyr::case_when(layer == "eez" ~ "US EEZs", area_id == "REGION-HS" ~ "High seas", TRUE ~ "Other EEZs")),
    dom_month = list(eez = sumh(dplyr::filter(hm, layer == "eez"), month), mon = sumh(mon, month),
                     hs = sumh(dplyr::filter(hm, area_id == "REGION-HS"), month), other = sumh(dplyr::filter(hm, area_id == "REGION-OTHER"), month)),
    fleet_year = nves(dplyr::filter(vy, layer %in% c("eez", "region")), year, gear),
    zone_y16 = dplyr::filter(hy, year >= 2016)
  )
}

# ---- Grids for the maps (from the cached pulls; no API calls) ----------------------------

# Sums the cached 0.01 deg pulls into 0.1 deg display cells, one table per period (all months, both gears).
# `pulls` (the pull_grid paths) is only a dependency, so this runs after the pulls; it reads the cache dir.
# Also adds "Jan2025toMar2025" (Jan-Mar 2025 only: the months of 2025 before the reopening).
build_grid_bins <- function(pulls, cache_dir) {
  ps <- list.files(file.path(cache_dir, "grid"))
  sets <- c(stats::setNames(as.list(ps), ps), list(Jan2025toMar2025 = "Y2025"))
  months <- list(Jan2025toMar2025 = c("2025-01", "2025-02", "2025-03"))
  stats::setNames(lapply(names(sets), function(k) {
    p <- sets[[k]]
    dplyr::bind_rows(lapply(list.files(file.path(cache_dir, "grid", p), full.names = TRUE), function(f) {
      d <- readRDS(f); if (!nrow(d)) return(NULL) # empty tiles are 0-column data frames
      if (!is.null(months[[k]])) d <- d[d$time_range %in% months[[k]], , drop = FALSE]
      if (!nrow(d)) return(NULL)
      d |> dplyr::mutate(lon = floor(round(lon * 10, 6)) / 10, lat = floor(round(lat * 10, 6)) / 10) |>
        dplyr::group_by(lon, lat) |> dplyr::summarise(h = sum(apparent_fishing_hours), .groups = "drop")
    })) |> dplyr::group_by(lon, lat) |> dplyr::summarise(h = sum(h), .groups = "drop")
  }), names(sets))
}

# 2025 window cells (0.01 deg) whose centre falls inside a reopened band, summed to 0.1 deg
build_red_cells <- function(pulls, cache_dir, areas_all) {
  old <- sf::sf_use_s2(FALSE); on.exit(suppressMessages(sf::sf_use_s2(old)))
  w <- dplyr::bind_rows(lapply(list.files(file.path(cache_dir, "grid", "W2025"), full.names = TRUE), readRDS))
  pts <- sf::st_as_sf(transform(w, x = lon + 0.005, y = lat + 0.005), coords = c("x", "y"), crs = 4326)
  band <- areas_all[areas_all$area_type == "expansion" & areas_all$monument == "PIHMNM", ]
  w <- w[lengths(suppressMessages(sf::st_intersects(pts, band))) > 0, ]
  w |> dplyr::mutate(lon = floor(round(lon * 10, 6)) / 10, lat = floor(round(lat * 10, 6)) / 10) |>
    dplyr::group_by(lon, lat) |> dplyr::summarise(h = sum(apparent_fishing_hours), .groups = "drop")
}

# Sum the 0.1 deg cells of several periods
sum_bins <- function(bins, ps) dplyr::bind_rows(bins[ps]) |> dplyr::group_by(lon, lat) |> dplyr::summarise(h = sum(h), .groups = "drop")

# Land for maps: Natural Earth 1:50m countries (rnaturalearthdata, offline). Small atolls may be missing.
load_land <- function() sf::st_make_valid(rnaturalearth::ne_countries(scale = 50, returnclass = "sf")[, "admin"])

# ---- Slides -------------------------------------------------------------------------

# Render the Markdown slides to one self-contained reveal.js HTML file with pandoc.
# `figures` is only there so targets re-renders when a figure changes.
render_slides <- function(md, css, figures, out = sub("\\.md$", ".html", md),
                          revealjs_url = "https://cdn.jsdelivr.net/npm/reveal.js@4.6.1") {
  args <- c(md, "-t", "revealjs", "-s", "--embed-resources", "--slide-level=2",
            paste0("--resource-path=", dirname(md)), "--css", css,
            "-V", paste0("revealjs-url=", revealjs_url), "-V", "theme=white",
            "-V", "width=1600", "-V", "height=900", "-V", "margin=0.04",
            "-V", "center=false", "-V", "controls=false", "-V", "slideNumber='c/t'", "-V", "hash=true", "-o", out)
  status <- system2("pandoc", shQuote(args))
  if (status != 0) stop("pandoc failed rendering ", md)
  out
}
