# Helpers for the BigQuery report (pipeline 02, _targets_02_report.R).
#
# The report replicates the gfwr preliminary analysis (slides/gfwr_preliminary_analysis.md) with the
# BigQuery data, as a benchmark. To keep the figures identical, the BigQuery tables are reshaped into
# the same objects the preliminary figure functions read (hours_by_area, vessels, q1_data, grid bins,
# red cells, gear bins), and those functions (r/functions_figures_gg.R, r/functions_figures_q1.R) are
# reused unchanged. Only two figures needed their own version here: the Papahanaumokuakea map (it read
# the preliminary 0.01 deg cache) and the daily chart of the reopened band (it read daily API reports).
# This file is NOT sourced by pipeline 00, so nothing here affects the preliminary pipeline.

# Map extent and name of Wake (the preliminary figures had no Wake map: no US fishing there). Added here
# so pipeline 00 (which does not source this file) is unaffected. Guarded because the report chapters
# source this file without functions_figures_gg.R.
if (exists("gg_unit_ext")) gg_unit_ext$WK <- list(x = c(162.5, 171.5), y = c(15, 23.5))
if (exists("gg_unit_name")) gg_unit_name[["WK"]] <- "Wake"

# Map extents of the monument units as a BigQuery array of STRUCT(code, xmin, xmax, ymin, ymax), for
# sql/report_transit_grid_us.sql. Extents crossing the antimeridian (lon < -180) are split in two.
report_extents_sql <- function(ext = gg_unit_ext, pad = 0.2) {
  rows <- unlist(lapply(names(ext), function(k) {
    x <- ext[[k]]$x + c(-pad, pad); y <- ext[[k]]$y + c(-pad, pad)
    parts <- if (x[1] < -180) list(c(x[1] + 360, 180), c(-180, x[2])) else list(x)
    vapply(parts, function(p) sprintf("STRUCT('%s' AS code, %.2f AS xmin, %.2f AS xmax, %.2f AS ymin, %.2f AS ymax)",
                                      k, p[1], p[2], y[1], y[2]), character(1))
  }))
  paste0("[", paste(rows, collapse = ", "), "]")
}

# ---- Downloads ----------------------------------------------------------------------

# Last-modified time of a BigQuery table (free metadata call). Downloads depend on it, so they run
# again when pipeline 01 rebuilds the table.
bq_table_modified <- function(bq_project, bq_dataset, table) {
  if (identical(Sys.getenv("PIHC_OFFLINE"), "1")) return("offline")
  bigrquery::bq_table_meta(bigrquery::bq_table(bq_project, bq_dataset, table))$lastModifiedTime
}

# Runs `sql` (its dry-run estimate is logged first) and writes the result to a CSV, gzipped when the
# path ends in .gz. Returns the path (for format = "file" targets).
download_bq_query_to_csv <- function(sql, path, billing_project) {
  # offline mode (PIHC_OFFLINE=1): reuse the CSV already downloaded, without querying BigQuery
  if (identical(Sys.getenv("PIHC_OFFLINE"), "1")) {
    if (!file.exists(path)) stop("Offline mode: ", path, " is missing (it needs a BigQuery download)")
    message("Offline mode: reusing ", path)
    return(path)
  }
  bq_dry_run_check(sql, billing_project, max_gb = Inf)
  tb <- bigrquery::bq_project_query(billing_project, sql)
  d <- bigrquery::bq_table_download(tb, n_max = Inf, bigint = "numeric", quiet = TRUE)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(d, path)
  path
}

# Windows for sql/report_closed_fishing_pings_us.sql from the trip-level table of fishing inside the monuments:
# one window per vessel x area x trip fishing while closed (first / last closed-area fishing ping), as a BigQuery
# ARRAY<STRUCT> literal, plus the constant list of dates they cover (+/- window_hours) for partition pruning
closed_fishing_windows_sql <- function(monument_fishing, window_hours = 24) {
  w <- dplyr::filter(monument_fishing, area_status == "closed") |>
    dplyr::arrange(area_id, ssvid, first_fishing_ping) |>
    dplyr::transmute(window_id = sprintf("w%02d", dplyr::row_number()), ssvid, area_id,
                     unit = sub("^([A-Z]+-[A-Z]{2}).*$", "\\1", area_id), t0 = first_fishing_ping, t1 = last_fishing_ping)
  f <- function(t) format(t, "%Y-%m-%d %H:%M:%S", tz = "UTC")
  windows <- paste0("[", paste(sprintf(
    'STRUCT("%s" AS window_id, "%s" AS ssvid, "%s" AS unit, TIMESTAMP "%s" AS first_closed_fishing, TIMESTAMP "%s" AS last_closed_fishing)',
    w$window_id, w$ssvid, w$unit, f(w$t0), f(w$t1)), collapse = ",\n"), "]")
  pad <- ceiling(window_hours / 24)
  dates <- sort(unique(unlist(lapply(seq_len(nrow(w)), function(i)
    as.character(seq(as.Date(w$t0[i], tz = "UTC") - pad, as.Date(w$t1[i], tz = "UTC") + pad, by = "day"))))))
  list(windows = windows, dates = paste0("[", paste(sprintf('DATE "%s"', dates), collapse = ","), "]"))
}

read_effort_by_area_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    ssvid = "c", flag = "c", vessel_class = "c", month = "D", in_reopening_dates = "l", layer = "c",
    area_id = "c", .default = "d"
  ))
}
read_effort_grid_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    month = "D", in_reopening_dates = "l", lon_bin = "d", lat_bin = "d", vessel_class = "c",
    monument_area_id = "c", fishing_hours = "d"
  ))
}
read_band_daily_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    ssvid = "c", area_id = "c", date = "D", fishing_hours = "d", hours = "d"
  ))
}

# MMSIs of the downloaded tables (CSV paths) as a BigQuery array literal, for sql/report_vessel_identity.sql
report_ssvid_list_sql <- function(paths) {
  ids <- sort(unique(unlist(lapply(paths, function(p) {
    readr::read_csv(p, show_col_types = FALSE, col_types = readr::cols(.default = "c"))$ssvid
  }))))
  ids <- ids[grepl("^[0-9]+$", ids)]
  paste0("[", paste0("'", ids, "'", collapse = ", "), "]")
}

read_vessel_identity_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    ssvid = "c", vessel_record_id = "c", shipname = "c", n_shipname = "c", n_callsign = "c", imo = "c",
    flag = "c", first_timestamp = "T", last_timestamp = "T", geartype = "c", source_code = "c",
    is_fishing = "l", is_carrier = "l", multi_identity = "l", timestamp_overlap = "l", .default = "d"
  ))
}

# Registry identity of each row, matched by MMSI AND time: the identity_core period of the same ssvid
# whose first_timestamp - last_timestamp contains the row's time (`time_col`; `check_col`, e.g. the last
# ping, is checked too). Adds reg_* columns and identity_match:
#   "matched"  one identity covers the time;  "overlap"  several identities of the MMSI cover it (all
#   names listed, separated by " / ");  "no registry match"  no identity of the MMSI covers the time.
match_identity_by_time <- function(rows, ident, time_col, check_col = NULL) {
  rows$..i <- seq_len(nrow(rows))
  cand <- dplyr::inner_join(rows[, c("..i", "ssvid", time_col, check_col)], ident, by = "ssvid",
                            relationship = "many-to-many")
  t <- cand[[time_col]]
  cand <- cand[t >= cand$first_timestamp & t <= cand$last_timestamp, ]
  if (!is.null(check_col)) cand$check_covered <- cand[[check_col]] <= cand$last_timestamp
  paste_u <- function(x) { x <- unique(x[!is.na(x)]); if (length(x)) paste(x, collapse = " / ") else NA_character_ }
  agg <- cand |>
    dplyr::group_by(..i) |>
    dplyr::summarise(n_identities = dplyr::n_distinct(vessel_record_id, shipname, imo),
                     reg_shipname = paste_u(shipname), reg_callsign = paste_u(n_callsign), reg_imo = paste_u(imo),
                     reg_flag = paste_u(flag), reg_vessel_record_id = paste_u(vessel_record_id),
                     reg_sources = paste_u(source_code),
                     last_time_covered = if (is.null(check_col)) NA else all(check_covered),
                     .groups = "drop")
  out <- dplyr::left_join(rows, agg, by = "..i")
  out$identity_match <- dplyr::case_when(is.na(out$n_identities) ~ "no registry match",
                                         out$n_identities > 1 ~ "overlap", TRUE ~ "matched")
  out$n_identities[is.na(out$n_identities)] <- 0L
  out$..i <- NULL
  out
}

# ---- BigQuery tables -> the preliminary analysis objects ---------------------------------

# Area ids of the preliminary Q1 summaries (select_q1_areas() in r/functions_gfwr.R: no
# Papahanaumokuakea, no REGION-US) plus the Hawaii EEZ (part of the WCPFC denominators), and of the
# Papahanaumokuakea figures (its areas plus the Hawaii EEZ).
report_q1_area_ids <- function(areas_all) c(select_q1_areas(areas_all)$area_id, "EEZ-HI")
report_pm_area_ids <- function(areas_all) c(areas_all$area_id[areas_all$site_code %in% "PM"], "EEZ-HI")

# Fishing hours by area x period x month x flag x gear, in the format of the preliminary
# hours_by_area (summarise_hours_by_area()): calendar-year periods by month (time_range "YYYY-MM") and
# the exact 2025 reopening window (period W2025, from the reopening-dates flag). Only rows with fishing,
# as in the GFW gridded fishing-hours data the preliminary analysis used.
build_bq_hours_by_area <- function(a, areas_all, area_ids) {
  at <- sf::st_drop_geometry(areas_all)[, c("area_id", "area_type")]
  a <- a |>
    dplyr::filter(area_id %in% area_ids, fishing_hours > 0) |>
    dplyr::left_join(at, by = "area_id") |>
    dplyr::mutate(time_range = format(month, "%Y-%m"), year = as.integer(format(month, "%Y")),
                  geartype = vessel_class)
  yr <- a |>
    dplyr::group_by(layer, area_id, area_type, year, time_range, flag, geartype) |>
    dplyr::summarise(fishing_hours = sum(fishing_hours), .groups = "drop") |>
    dplyr::mutate(period_type = "year", period_id = paste0("Y", year))
  w <- a |>
    dplyr::filter(in_reopening_dates, year == 2025) |>
    dplyr::group_by(layer, area_id, area_type, year, flag, geartype) |>
    dplyr::summarise(fishing_hours = sum(fishing_hours), .groups = "drop") |>
    dplyr::mutate(period_type = "reopening_window", period_id = "W2025", time_range = "2025")
  dplyr::bind_rows(yr, w) |>
    dplyr::select(layer, area_id, area_type, period_type, period_id, year, time_range, flag, geartype, fishing_hours)
}

# Vessels with fishing per area x month (and the 2025 window), in the format of the preliminary
# vessel reports: vessel_id (here the ssvid), upper-case geartype (as GFW 4Wings), hours = fishing
# hours. Same layers as the preliminary vessel reports (monument, eez, as_sector, region).
build_bq_vessels <- function(a, areas_all, area_ids, layers = c("monument", "eez", "as_sector", "region")) {
  at <- sf::st_drop_geometry(areas_all)[, c("area_id", "area_type")]
  a <- a |>
    dplyr::filter(area_id %in% area_ids, layer %in% layers, fishing_hours > 0) |>
    dplyr::left_join(at, by = "area_id") |>
    dplyr::mutate(date = format(month, "%Y-%m"), year = as.integer(format(month, "%Y")),
                  vessel_id = ssvid, geartype = toupper(vessel_class))
  yr <- a |>
    dplyr::group_by(vessel_id, flag, geartype, date, year, layer, area_id, area_type) |>
    dplyr::summarise(hours = sum(fishing_hours), .groups = "drop") |>
    dplyr::mutate(period_type = "year", period_id = paste0("Y", year))
  w <- a |>
    dplyr::filter(in_reopening_dates, year == 2025) |>
    dplyr::group_by(vessel_id, flag, geartype, year, layer, area_id, area_type) |>
    dplyr::summarise(hours = sum(fishing_hours), .groups = "drop") |>
    dplyr::mutate(period_type = "reopening_window", period_id = "W2025", date = "2025")
  dplyr::bind_rows(yr, w)
}

# 0.1 deg fishing-hour bins per period, as the preliminary grid_bins (build_grid_bins()): one table
# (lon, lat, h) per calendar year Y2015..Y2026, the exact window W2025 and Jan2025toMar2025.
build_bq_grid_bins <- function(g) {
  g$yr <- format(g$month, "%Y")
  g$ym <- format(g$month, "%Y-%m")
  agg <- function(x) x |>
    dplyr::group_by(lon = lon_bin, lat = lat_bin) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  out <- lapply(split(g, g$yr), agg)
  names(out) <- paste0("Y", names(out))
  out$W2025 <- agg(g[g$yr == "2025" & g$in_reopening_dates, ])
  out$Jan2025toMar2025 <- agg(g[g$ym %in% c("2025-01", "2025-02", "2025-03"), ])
  out
}

# Cells with US fishing inside the reopened band during the 2025 window (the preliminary red cells).
# Here from the pings themselves (monument_area_id), not from cell centres.
build_bq_red_cells <- function(g) {
  g |>
    dplyr::filter(format(month, "%Y") == "2025", in_reopening_dates,
                  grepl("^PIHMNM-.*-expansion$", monument_area_id)) |>
    dplyr::group_by(lon = lon_bin, lat = lat_bin) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
}

# Fishing hours per gear and 0.1 deg cell, 2015 - Sep 2026 (the preliminary gear_bins)
build_bq_gear_bins <- function(g) {
  g |>
    dplyr::mutate(gear = gear_group(vessel_class)) |>
    dplyr::group_by(gear, lon = lon_bin, lat = lat_bin) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
}

# Trips behind the 2025 band hours, with the band fishing hours recomputed from the BigQuery daily
# table: the trips themselves (departure / return, from GFW API port visits) come from the preliminary
# analysis, matched by MMSI = ssvid, until they are rebuilt from BigQuery voyages.
build_bq_band_trips <- function(trips, daily) {
  daily <- dplyr::filter(daily, fishing_hours > 0)
  trips$band_fishing_hours <- vapply(seq_len(nrow(trips)), function(i) {
    x <- daily[daily$ssvid == as.character(trips$mmsi[i]) & daily$area_id == trips$area_id[i] &
                 daily$date >= as.Date(trips$departure[i]) & daily$date <= as.Date(trips$return[i]), ]
    sum(x$fishing_hours)
  }, numeric(1))
  trips
}

# ---- Figures that needed their own version ------------------------------------------

# Papahanaumokuakea before / after the 2016 expansion. Same figure as fig_gg_pmnm_map(), but the
# "before" cells (fishing inside the 2016 expansion, Jan 2015 - Aug 2016) come from the pings
# themselves (monument_area_id), and "after" from all US fishing Sep 2016 - Sep 2026.
fig_bq_pmnm_map <- function(g, areas_all, wcpfc, high_seas, land, path) {
  agg <- function(x) x |>
    dplyr::group_by(lon = lon_bin, lat = lat_bin) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  split_date <- as.Date("2016-09-01")
  pre <- agg(g[g$month < split_date & g$monument_area_id %in% "PMNM-PM-expansion", ])
  post <- agg(g[g$month >= split_date, ])
  n_pre <- as.numeric(split_date - as.Date("2015-01-01"))
  n_post <- as.numeric(as.Date("2026-10-01") - split_date)
  crs <- gg_unit_crs("PM"); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  e0 <- gg_unit_ext[["PM"]]; lon <- ifelse(post$lon > 0, post$lon - 360, post$lon)
  post <- post[lon >= e0$x[1] - 0.1 & lon <= e0$x[2] & post$lat >= e0$y[1] - 0.1 & post$lat <= e0$y[2] & post$h > 0, ]
  bc <- gg_cells(post, 0.1, crs, n_post)
  rc <- gg_cells(pre, 0.1, crs, n_pre)
  reds7 <- c("#fbd5d0", "#f5aaa1", "#ec8073", "#de5a4f", "#c0392b", "#952418", "#5e140c")
  rs <- gg_cell_size(0.1, crs); units <- "hours per day\nper 0.1° cell, ×10⁻³"
  p <- gg_unit_map(bc, L, "PM", crs, fill_nrow = 7, line_nrow = 4, fill_direction = "vertical",
                   fill_title = paste0("All US fishing,\nSep 2016 - Sep 2026,\n", units)) +
    ggplot2::labs(title = "Papahānaumokuākea: before and after the 2016 expansion") +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = rc, ggplot2::aes(x, y, fill = v), width = rs[1], height = rs[2]) +
    gg_linear_fill(reds7, 0.1, paste0("Inside the 2016 expansion\nbefore the proclamation,\nJan 2015 - Aug 2016,\n", units),
                   1000, 2, "vertical") +
    ggplot2::theme(legend.position = "right", legend.box = "vertical", legend.justification = c(0, 0.5),
                   legend.box.just = "left", legend.spacing.y = grid::unit(6, "pt"))
  gg_save(p, path, 10.4, 6.4, dpi = 230, trim = TRUE)
}

# Daily US fishing hours inside one band unit, coloured by trip (trips that left port before the
# reopening began vs later trips). Same figure as fig_gg_unit_daily(), from the BigQuery daily table.
# Trips come from the preliminary analysis (GFW API port visits; band_trips_2025.csv), matched by
# MMSI = ssvid, until the trips are rebuilt from BigQuery voyages. Days with band fishing that fall in
# no trip are kept and shown as "No matching trip" (the preliminary version stopped instead).
fig_bq_unit_daily <- function(daily, trips, area, from, to, path) {
  d <- dplyr::filter(daily, area_id == area, fishing_hours > 0) |> dplyr::mutate(day = date)
  tr <- dplyr::filter(trips, area_id == area) |>
    dplyr::mutate(ssvid = as.character(mmsi), dep = as.Date(departure), ret = as.Date(return))
  j <- dplyr::left_join(d, dplyr::select(tr, ssvid, dep, ret), by = "ssvid", relationship = "many-to-many") |>
    dplyr::mutate(in_trip = !is.na(dep) & day >= dep & day <= ret)
  j <- dplyr::bind_rows(
    dplyr::filter(j, in_trip),
    dplyr::anti_join(d, dplyr::filter(j, in_trip), by = c("ssvid", "day")) |> dplyr::mutate(dep = as.Date(NA))
  )
  early <- tr$dep < gg_window[1]
  labs <- c(sprintf("First %d trips", sum(early)), sprintf("%d later trips", sum(!early)), "No matching trip")
  j$group <- factor(dplyr::case_when(is.na(j$dep) ~ labs[3], j$dep < gg_window[1] ~ labs[1], TRUE ~ labs[2]),
                    levels = rev(labs))
  h <- dplyr::summarise(dplyr::group_by(j, day, group), hours = sum(fishing_hours), .groups = "drop")
  h <- h[h$day >= as.Date(from) & h$day <= as.Date(to), ]
  starts <- seq(as.Date(cut(as.Date(from), "month")), as.Date(to) + 1, by = "month")
  starts <- starts[starts > as.Date(from) & starts <= as.Date(to)]
  edges <- c(as.Date(from) - 0.5, starts - 0.5, as.Date(to) + 0.5)
  mids <- edges[-length(edges)] + diff(edges) / 2
  starts <- starts - 0.5
  shown <- labs[labs %in% as.character(h$group)]
  p <- ggplot2::ggplot(h, ggplot2::aes(day, hours, fill = group)) +
    ggplot2::annotate("rect", xmin = gg_window[1] - 0.5, xmax = gg_window[2] - 0.5, ymin = -Inf, ymax = Inf, fill = gg_col$shade) +
    ggplot2::geom_col(width = 1) +
    ggplot2::scale_fill_manual(values = stats::setNames(c(gg_col$mon, "#ec8f86", "#9aa7b0"), labs), breaks = shown, name = NULL) +
    ggplot2::scale_x_date(breaks = mids, labels = format(mids, "%b"), minor_breaks = starts, expand = c(0, 0),
                          limits = c(as.Date(from) - 0.5, as.Date(to) + 0.5), guide = ggplot2::guide_axis(minor.ticks = TRUE)) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.06))) +
    ggplot2::labs(title = "US apparent fishing hours per day inside the band", subtitle = "Shaded: reopening, Apr 25 - Aug 8, 2025",
                  x = NULL, y = "Apparent fishing hours per day") +
    gg_theme(19) + ggplot2::theme(axis.title.y = ggplot2::element_text(size = 15), panel.grid.minor = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                                  plot.title.position = "plot", axis.ticks.length.x = grid::unit(0, "pt"),
                                  axis.minor.ticks.length.x = grid::unit(6, "pt"),
                                  # legend inside the shaded reopening area (its right edge, Aug 8, is about 7% from the axis end)
                                  legend.position = "inside", legend.position.inside = c(if (gg_titles()) 0.98 else 0.91, 0.96),
                                  legend.justification = c(1, 1),
                                  legend.direction = "horizontal", legend.background = ggplot2::element_blank(),
                                  legend.key.size = grid::unit(14, "pt"), legend.text = ggplot2::element_text(size = 15))
  # document version: wider (same height)
  gg_save(p, path, if (gg_titles()) 6.4 else 8, 3.45)
}

# ---- Numbers for the report (computed the same way for both analyses) ----------------------

# Facts quoted in the preliminary slides, computed from the objects the figures use. Called once with
# the preliminary objects (pipeline 00 store) and once with the BigQuery ones, so every number in the
# report can be shown next to its preliminary value.
#   q1: build_q1_data(); hw: hours by area (Q1 areas + Hawaii EEZ); vessels: vessel table;
#   reopening: summarise_reopening(); hpm: hours by area for Papahanaumokuakea (+ Hawaii EEZ);
#   trips: band trips (area_id, mmsi, band_fishing_hours, departure).
compute_report_facts <- function(q1, hw, vessels, reopening, hpm, trips) {
  hy <- dplyr::filter(hw, period_type == "year") |> dplyr::mutate(gear = gear_group(geartype), month = time_range)
  w <- dplyr::filter(hw, period_type == "reopening_window")
  vy <- dplyr::filter(vessels, period_type == "year") |> dplyr::mutate(gear = gear_group(geartype))
  vw <- dplyr::filter(vessels, period_type == "reopening_window") |> dplyr::mutate(gear = gear_group(geartype))
  is_band <- function(id) grepl("^PIHMNM-.*-expansion$", id)
  unit <- function(code) sprintf("PIHMNM-%s-expansion", code)
  closed <- function(m) m >= "2015-01" & m <= "2024-12"
  months_all <- q1_months()
  monthly <- function(d) {
    s <- dplyr::summarise(dplyr::group_by(d, month), h = sum(fishing_hours), .groups = "drop")
    out <- stats::setNames(rep(0, length(months_all)), months_all)
    out[s$month[s$month %in% months_all]] <- s$h[s$month %in% months_all]
    out
  }
  closed_stats <- function(m) list(max = max(m[closed(names(m))]), n = sum(m[closed(names(m))] > 0))
  f <- list()

  # Reopened band, 2025 window
  f$band_w_h <- sum(w$fishing_hours[is_band(w$area_id)])
  for (u in c("JO", "JV", "WK")) {
    f[[paste0(tolower(u), "_w_h")]] <- sum(w$fishing_hours[w$area_id == unit(u)])
    f[[paste0(tolower(u), "_w_v")]] <- dplyr::n_distinct(vw$vessel_id[vw$area_id == unit(u)])
    f[[paste0(tolower(u), "_trips")]] <- sum(trips$area_id == unit(u))
  }
  f$band_w_v <- dplyr::n_distinct(vw$vessel_id[is_band(vw$area_id)])
  f$band_w_ps_v <- dplyr::n_distinct(vw$vessel_id[is_band(vw$area_id) & vw$gear == "purse_seine"])
  f$band_trips <- sum(is_band(trips$area_id))

  # Band over time
  bm <- monthly(dplyr::filter(hy, is_band(area_id)))
  cs <- closed_stats(bm); f$band_closed_max_h <- cs$max; f$band_closed_months <- cs$n
  bmv <- dplyr::filter(vy, is_band(area_id)) |> dplyr::group_by(date) |>
    dplyr::summarise(v = dplyr::n_distinct(vessel_id), .groups = "drop")
  f$band_closed_max_v <- max(c(0, bmv$v[closed(bmv$date)]))
  f$band_may25_h <- bm[["2025-05"]]
  f$band_may25_v <- max(c(0, bmv$v[bmv$date == "2025-05"]))
  f$band_after_h <- sum(bm[names(bm) >= "2025-09"])
  yr_h <- tapply(bm, substr(names(bm), 1, 4), sum)
  f$band_closed_max_year_h <- max(yr_h[names(yr_h) <= "2024"])

  # Relative terms (WCPFC = the six study EEZs + Hawaii EEZ + high seas + other EEZs, both gears)
  tot <- sapply(months_all, function(m) val(q1$total_month, month = m))
  mon <- sapply(months_all, function(m) val(q1$mon_month, month = m))
  sh <- ifelse(tot > 0, 100 * mon / tot, 0)
  in_win <- months_all >= "2025-04" & months_all <= "2025-08"
  f$share_may25 <- sh[["2025-05"]]
  f$share_max_outside <- max(sh[!in_win])
  wmon <- sum(w$fishing_hours[w$layer == "monument" & grepl("^PIHMNM-", w$area_id)])
  wtot <- sum(w$fishing_hours[w$layer == "eez" | w$area_id %in% c("REGION-HS", "REGION-OTHER")])
  f$share_w <- 100 * wmon / wtot
  f$fleet_w_ll <- dplyr::n_distinct(vw$vessel_id[vw$layer %in% c("eez", "region") & vw$gear == "longline"])

  # Johnston and Jarvis while closed
  for (u in c("JO", "JV")) {
    cs <- closed_stats(monthly(dplyr::filter(hy, area_id == unit(u))))
    f[[paste0(tolower(u), "_closed_max_h")]] <- cs$max
    f[[paste0(tolower(u), "_closed_months")]] <- cs$n
  }
  jv_closed <- dplyr::filter(hy, area_id == unit("JV"), closed(month))
  f$jv_closed_ps_share <- if (sum(jv_closed$fishing_hours) > 0)
    100 * sum(jv_closed$fishing_hours[jv_closed$gear == "purse_seine"]) / sum(jv_closed$fishing_hours) else NA
  jvb <- dplyr::filter(hy, grepl("^PIHMNM-JV-buf", area_id))
  f$jv_buf_ps_share <- 100 * sum(jvb$fishing_hours[jvb$gear == "purse_seine"]) / sum(jvb$fishing_hours)
  if (f$jo_trips > 0 && "band_fishing_hours" %in% names(trips)) {
    jt <- dplyr::filter(trips, area_id == unit("JO")) |> dplyr::arrange(departure)
    f$jo_first8_share <- 100 * sum(utils::head(jt$band_fishing_hours, 8)) / sum(jt$band_fishing_hours)
  }

  # Other PIHMNM units and Rose Atoll
  f$hb_pk_mon_h <- sum(hy$fishing_hours[hy$area_id %in% c("PIHMNM-HB-core", "PIHMNM-PK-core")])
  ra <- dplyr::filter(hy, area_id == "RAMNM-RA-core")
  f$ra_mon_h <- sum(ra$fishing_hours)
  f$ra_mon_max_year_h <- if (nrow(ra)) max(tapply(ra$fishing_hours, ra$year, sum)) else 0
  sec <- dplyr::filter(hy, layer == "as_sector") |> dplyr::group_by(area_id) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop") |> dplyr::arrange(dplyr::desc(h))
  f$as_top_sector <- sec$area_id[1]
  f$as_top_sector_share <- 100 * sec$h[1] / sum(sec$h)

  # Papahanaumokuakea
  py <- dplyr::filter(hpm, period_type == "year")
  pe <- dplyr::filter(py, area_id == "PMNM-PM-expansion")
  f$pm_exp_before_h <- sum(pe$fishing_hours[pe$time_range < "2016-09"])
  f$pm_exp_after_h <- sum(pe$fishing_hours[pe$time_range >= "2016-09"])
  f$pm_core_h <- sum(py$fishing_hours[py$area_id == "PMNM-PM-core"])

  # Fleet context (Jan 2015 - Sep 2026)
  dom <- dplyr::filter(hy, layer == "eez" | area_id %in% c("REGION-HS", "REGION-OTHER"))
  pct <- function(g, ids) { x <- dplyr::filter(dom, gear == g); 100 * sum(x$fishing_hours[ids(x)]) / sum(x$fishing_hours) }
  f$ps_other_pct <- pct("purse_seine", function(x) x$area_id == "REGION-OTHER")
  f$ps_hs_pct <- pct("purse_seine", function(x) x$area_id == "REGION-HS")
  f$ps_us_pct <- pct("purse_seine", function(x) x$layer == "eez")
  f$ll_hs_pct <- pct("longline", function(x) x$area_id == "REGION-HS")
  f$ll_hi_pct <- pct("longline", function(x) x$area_id == "EEZ-HI")
  f$ll_as_pct <- pct("longline", function(x) x$area_id == "EEZ-AS")
  fy <- q1$fleet_year
  v_of <- function(g, y) val(fy, "vessels", gear = g, year = y)
  f$ps_v_2018 <- v_of("purse_seine", 2018); f$ps_v_2025 <- v_of("purse_seine", 2025)
  llv <- sapply(2016:2025, function(y) v_of("longline", y))
  f$ll_v_min <- min(llv); f$ll_v_max <- max(llv)
  hy_g <- function(g, y) sum(dom$fishing_hours[dom$gear == g & dom$year == y])
  f$ps_h_change <- 100 * (hy_g("purse_seine", 2025) / hy_g("purse_seine", 2018) - 1)
  f$ll_h_change <- 100 * (hy_g("longline", 2025) / hy_g("longline", 2019) - 1)
  f
}

# Labels of the facts shown in the benchmark tables (same order as the report sections)
report_fact_labels <- function() c(
  band_w_h = "Band, 2025 window: apparent fishing hours", band_w_v = "Band, 2025 window: US vessels",
  jo_w_h = "Johnston band, 2025 window: hours", jo_w_v = "Johnston band, 2025 window: vessels",
  jv_w_h = "Jarvis band, 2025 window: hours", jv_w_v = "Jarvis band, 2025 window: vessels",
  wk_w_h = "Wake band, 2025 window: hours", band_w_ps_v = "Band, 2025 window: purse seiners",
  band_after_h = "Band, Sep 2025 - Sep 2026: hours", band_may25_h = "Band, May 2025: hours",
  band_may25_v = "Band, May 2025: vessels", band_closed_max_h = "Band closed (2015-2024): max hours in a month",
  band_closed_months = "Band closed: months with fishing (of 120)", band_closed_max_v = "Band closed: max vessels in a month",
  band_closed_max_year_h = "Band closed: max hours in a year", share_w = "Share inside PIHMNM, 2025 window (%)",
  share_may25 = "Share inside PIHMNM, May 2025 (%)", share_max_outside = "Share inside PIHMNM, max outside Apr-Aug 2025 (%)",
  fleet_w_ll = "US drifting longliners fishing in WCPFC, 2025 window",
  jo_closed_max_h = "Johnston closed: max hours in a month", jo_closed_months = "Johnston closed: months with fishing",
  jo_first8_share = "Johnston: share of band hours from the first 8 trips (%)",
  jv_closed_max_h = "Jarvis closed: max hours in a month", jv_closed_months = "Jarvis closed: months with fishing",
  jv_buf_ps_share = "Jarvis 0-50 km buffers: purse seine share of hours (%)",
  hb_pk_mon_h = "Howland & Baker, Kingman & Palmyra monuments: hours",
  ra_mon_h = "Rose Atoll monument: hours", ra_mon_max_year_h = "Rose Atoll monument: max hours in a year",
  pm_exp_before_h = "Papahānaumokuākea expansion, Jan 2015 - Aug 2016: hours",
  pm_exp_after_h = "Papahānaumokuākea expansion, Sep 2016 - Sep 2026: hours",
  pm_core_h = "Papahānaumokuākea 2006 monument: hours",
  ps_other_pct = "Purse seine hours in other EEZs (%)", ps_hs_pct = "Purse seine hours on the high seas (%)",
  ps_us_pct = "Purse seine hours in US EEZs (%)", ll_hs_pct = "Longline hours on the high seas (%)",
  ll_hi_pct = "Longline hours in the Hawaiʻi EEZ (%)", ll_as_pct = "Longline hours in the American Samoa EEZ (%)",
  ps_v_2018 = "US purse seiners, 2018", ps_v_2025 = "US purse seiners, 2025",
  ll_v_min = "US drifting longliners per year, min (2016-2025)", ll_v_max = "US drifting longliners per year, max (2016-2025)",
  ps_h_change = "Purse seine hours, 2018 to 2025 (% change)", ll_h_change = "Longline hours, 2019 to 2025 (% change)"
)

# Formats a facts table for display (Metric, Preliminary, BigQuery, Difference)
format_facts_table <- function(tb) {
  fmt <- function(x) ifelse(is.na(x), "n/a", ifelse(abs(x) < 10 & x != round(x), formatC(x, format = "f", digits = 1),
                                                     format(round(x), big.mark = ",", trim = TRUE)))
  data.frame(Metric = tb$what, Preliminary = fmt(tb$prelim), BigQuery = fmt(tb$bq),
             Difference = ifelse(is.na(tb$diff), "n/a", ifelse(abs(tb$diff) < 0.05, "0", fmt(tb$diff))),
             check.names = FALSE)
}

# US vessels and hours per year and gear in the WCPFC area (BigQuery), for the data coverage table
report_coverage_table <- function(a) {
  w <- dplyr::filter(a, area_id == "WCPFC") |>
    dplyr::mutate(year = as.integer(format(month, "%Y")), gear = gear_group(vessel_class))
  s <- w |>
    dplyr::group_by(year, gear) |>
    dplyr::summarise(vessels = dplyr::n_distinct(ssvid[fishing_hours > 0]), fishing_hours = sum(fishing_hours),
                     hours = sum(hours), pings = sum(pings), .groups = "drop")
  ll <- dplyr::filter(s, gear == "longline"); ps <- dplyr::filter(s, gear == "purse_seine")
  yrs <- sort(unique(s$year))
  pick <- function(d, y, col) { v <- d[[col]][d$year == y]; if (length(v)) v else 0 }
  data.frame(
    Year = ifelse(yrs == 2026, "2026 (Jan-Sep)", ifelse(yrs == 2015, "2015*", as.character(yrs))),
    `Drifting longliners` = sapply(yrs, function(y) pick(ll, y, "vessels")),
    `Longline apparent fishing hours` = sapply(yrs, function(y) pick(ll, y, "fishing_hours")),
    `Tuna purse seiners` = sapply(yrs, function(y) pick(ps, y, "vessels")),
    `Purse seine apparent fishing hours` = sapply(yrs, function(y) pick(ps, y, "fishing_hours")),
    `AIS positions` = sapply(yrs, function(y) sum(s$pings[s$year == y])),
    check.names = FALSE
  )
}

# Analysis areas per layer (number of areas, total area, examples), for the data chapter
report_areas_table <- function(areas_all) {
  a <- sf::st_drop_geometry(areas_all)
  what <- c(monument = "Monument cores (pre-expansion layout) and expansions (2014 PIHMNM band, 2016 Papahānaumokuākea)",
            buffer = "0-10, 10-25 and 25-50 km rings outside each monument unit",
            eez = "Whole US Pacific EEZs (HI, AS, JO, JV, HB, PK, WK)",
            as_sector = "American Samoa EEZ sectors (North, Central, South-east)",
            region = "US EEZs, high seas and other EEZs of the WCPFC Convention Area")
  s <- a |> dplyr::group_by(layer) |>
    dplyr::summarise(n = dplyr::n(), km2 = sum(area_km2), .groups = "drop")
  s <- s[match(names(what), s$layer), ]
  data.frame(Layer = s$layer, Areas = s$n, `Total area (km²)` = format(round(s$km2), big.mark = ","),
             Description = unname(what[s$layer]), check.names = FALSE)
}

# Side-by-side table of the facts: label, preliminary, BigQuery, difference
facts_table <- function(prelim, bq, labels) {
  num <- function(x) if (is.null(x) || length(x) == 0) NA_real_ else suppressWarnings(as.numeric(x))
  d <- data.frame(key = names(labels), what = unname(labels))
  d$prelim <- sapply(d$key, function(k) num(prelim[[k]]))
  d$bq <- sapply(d$key, function(k) num(bq[[k]]))
  d$diff <- d$bq - d$prelim
  d
}

# ---- Identity, monument fishing and transit tables ------------------------------------------

# Final identifiers after match_identity_by_time(): the registry identity at that time when there is
# one (first record if several), else the AIS-broadcast name / callsign / IMO from GFW's vessel summary.
# Keeps the AIS name (ais_shipname), name_source ("registry" / "AIS") and, when several registry
# records cover the time, the other records in identity_notes.
finalize_identity <- function(d) {
  first_of <- function(x) sub(" / .*$", "", x)
  reg <- d$identity_match != "no registry match"
  dplyr::mutate(d,
    ais_shipname = shipname,
    shipname = ifelse(reg, first_of(reg_shipname), shipname),
    imo = ifelse(reg & !is.na(reg_imo), first_of(reg_imo), imo),
    callsign = ifelse(reg & !is.na(reg_callsign), first_of(reg_callsign), callsign),
    flag = ifelse(reg, first_of(reg_flag), "USA"),
    name_source = ifelse(reg, "registry", ifelse(is.na(ais_shipname), NA, "AIS")),
    identity_notes = ifelse(identity_match == "overlap", paste("Registry records:", reg_shipname), NA_character_)
  )
}

read_monument_fishing_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    ssvid = "c", vessel_id = "c", shipname = "c", callsign = "c", imo = "c", trip_id = "c",
    first_fishing_ping = "T", last_fishing_ping = "T", departure_time = "T", arrival_time = "T",
    .default = readr::col_guess()))
}
read_transits_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    ssvid = "c", vessel_id = "c", shipname = "c", callsign = "c", imo = "c", trip_id = "c",
    first_ping = "T", last_ping = "T", departure_time = "T", arrival_time = "T", .default = readr::col_guess()))
}

# Monument fishing rows with final identifiers and, for the same vessel, area and trip, the non-fishing
# (transit) time inside the area from the transit table
build_monument_fishing <- function(fishing, transits, ident) {
  f <- finalize_identity(match_identity_by_time(fishing, ident, "first_fishing_ping", "last_fishing_ping"))
  tr <- transits |>
    dplyr::group_by(ssvid, area_id, trip_id) |>
    dplyr::summarise(transit_hours_inside = sum(hours), transit_km_inside = 1.852 * sum(distance_nm),
                     transit_hours_moving_inside = sum(hours_moving), .groups = "drop")
  dplyr::left_join(f, tr, by = c("ssvid", "area_id", "trip_id")) |>
    dplyr::mutate(dplyr::across(dplyr::starts_with("transit_"), ~ dplyr::coalesce(.x, 0)))
}

build_transits <- function(transits, ident) {
  finalize_identity(match_identity_by_time(transits, ident, "first_ping", "last_ping"))
}

# Unit code (JO, JV, WK, HB, PK, RA, PM) and readable zone of each monument / buffer area
report_unit_areas <- function(areas_all) {
  a <- sf::st_drop_geometry(areas_all)
  a <- a[a$layer %in% c("monument", "buffer"), c("area_id", "layer", "area_type", "monument", "site_code", "area_km2")]
  a$zone <- dplyr::case_when(
    a$area_type == "core" & a$monument == "PIHMNM" ~ "Monument 0-50 nm (2009)",
    a$area_type == "expansion" & a$monument == "PIHMNM" ~ "Monument 50-200 nm band (2014)",
    a$area_type == "core" & a$monument == "PMNM" ~ "Monument (2006)",
    a$area_type == "expansion" & a$monument == "PMNM" ~ "Monument 2016 expansion",
    a$area_type == "core" ~ "Monument",
    a$area_type == "buffer_00_10km" ~ "0-10 km",
    a$area_type == "buffer_10_25km" ~ "10-25 km",
    a$area_type == "buffer_25_50km" ~ "25-50 km")
  a
}

# Monument fishing table for one unit, formatted for the report
report_fishing_table <- function(mf, unit_areas, code, status) {
  ids <- unit_areas$area_id[unit_areas$site_code == code]
  d <- mf[mf$area_id %in% ids & mf$area_status == status, ]
  if (!nrow(d)) return(NULL)
  zone <- stats::setNames(unit_areas$zone, unit_areas$area_id)
  fmt_t <- function(x) ifelse(is.na(x), "", format(x, "%Y-%m-%d %H:%M", tz = "UTC"))
  port <- function(p, iso) ifelse(is.na(p), "", paste0(tools::toTitleCase(tolower(p)), " (", iso, ")"))
  d <- d[order(d$first_fishing_ping), ]
  data.frame(
    Area = unname(zone[d$area_id]),
    Vessel = ifelse(is.na(d$shipname), "(unknown)", d$shipname),
    MMSI = d$ssvid, IMO = ifelse(is.na(d$imo), "", d$imo),
    Gear = unname(gg_gear[gear_group(d$vessel_class)]),
    `First fishing ping (UTC)` = fmt_t(d$first_fishing_ping), `Last fishing ping (UTC)` = fmt_t(d$last_fishing_ping),
    `Span (h)` = round(d$span_hours, 1), `Fishing h` = round(d$fishing_hours, 1),
    `Transit h inside` = round(d$transit_hours_inside, 1),
    Departure = paste(port(d$departure_port, d$departure_iso3), fmt_t(d$departure_time)),
    Arrival = paste(port(d$arrival_port, d$arrival_iso3), fmt_t(d$arrival_time)),
    check.names = FALSE)
}

# Transit summary for one unit: per monument part and buffer ring, 2015 - Sep 2026
report_transit_summary <- function(tr, unit_areas, code) {
  ua <- unit_areas[unit_areas$site_code == code, ]
  d <- tr[tr$area_id %in% ua$area_id, ]
  if (!nrow(d)) return(NULL)
  s <- d |>
    dplyr::group_by(area_id) |>
    dplyr::summarise(hours = sum(hours), hours_moving = sum(hours_moving), km = 1.852 * sum(distance_nm),
                     km_moving = 1.852 * sum(distance_nm_moving), vessels = dplyr::n_distinct(ssvid),
                     trips = dplyr::n_distinct(trip_id), .groups = "drop") |>
    dplyr::left_join(ua[, c("area_id", "zone")], by = "area_id")
  ord <- c("Monument 0-50 nm (2009)", "Monument 50-200 nm band (2014)", "Monument (2006)", "Monument 2016 expansion",
           "Monument", "0-10 km", "10-25 km", "25-50 km")
  s <- s[order(match(s$zone, ord)), ]
  data.frame(Area = s$zone, `Non-fishing hours` = round(s$hours), `Of which moving > 4 kn` = round(s$hours_moving),
             `Distance (km)` = round(s$km), `Mean speed moving (kn)` = round(s$km_moving / 1.852 / pmax(s$hours_moving, 1e-9), 1),
             Vessels = s$vessels, Trips = s$trips, check.names = FALSE)
}

# Most frequent departure -> arrival port pairs of the trips transiting a unit's monument areas
report_transit_routes <- function(tr, unit_areas, code, n = 5) {
  ids <- unit_areas$area_id[unit_areas$site_code == code & unit_areas$layer == "monument"]
  d <- unique(tr[tr$area_id %in% ids, c("trip_id", "departure_port", "departure_iso3", "arrival_port", "arrival_iso3")])
  if (!nrow(d)) return(NULL)
  p <- function(x, iso) paste0(tools::toTitleCase(tolower(x)), " (", iso, ")")
  r <- as.data.frame(table(Route = paste(p(d$departure_port, d$departure_iso3), "→", p(d$arrival_port, d$arrival_iso3))))
  r <- r[order(-r$Freq), ][seq_len(min(n, nrow(r))), ]
  names(r)[2] <- "Trips"
  r
}

# ---- Figures for the new subsections ----------------------------------------------------

# Fishing hours per 1,000 km2 per year inside a monument unit and in its 0-10 / 10-25 / 25-50 km buffer
# rings (hours in the area / area of the area), by gear. Shows whether effort concentrates at the line.
fig_bq_buffer_density <- function(hours, unit_areas, code, path) {
  ua <- unit_areas[unit_areas$site_code == code, ]
  h <- dplyr::filter(hours, period_type == "year", area_id %in% ua$area_id) |>
    dplyr::mutate(gear = gear_group(geartype)) |>
    dplyr::group_by(area_id, year, gear) |>
    dplyr::summarise(hours = sum(fishing_hours), .groups = "drop") |>
    dplyr::mutate(area_id = as.character(area_id), year = as.integer(year), gear = as.character(gear))
  gears <- intersect(names(gg_gear), unique(h$gear)); if (!length(gears)) gears <- "longline"
  grid <- expand.grid(area_id = ua$area_id, year = 2015:2026, gear = gears, stringsAsFactors = FALSE)
  d <- dplyr::left_join(grid, h, by = c("area_id", "year", "gear")) |>
    dplyr::mutate(hours = dplyr::coalesce(hours, 0)) |>
    dplyr::left_join(ua[, c("area_id", "zone", "area_km2")], by = "area_id") |>
    dplyr::mutate(density = 1000 * hours / area_km2, gear = factor(gg_gear[gear], levels = gg_gear))
  zones <- c("Monument 0-50 nm (2009)", "Monument 50-200 nm band (2014)", "Monument (2006)", "Monument 2016 expansion",
             "Monument", "0-10 km", "10-25 km", "25-50 km")
  cols <- c(`Monument 0-50 nm (2009)` = "#7f1d14", `Monument 50-200 nm band (2014)` = gg_col$mon,
            `Monument (2006)` = "#7f1d14", `Monument 2016 expansion` = gg_col$mon, Monument = gg_col$mon, gg_rings)
  d$zone <- factor(d$zone, levels = intersect(zones, unique(d$zone)))
  title <- sprintf("%s: apparent fishing hours per 1,000 km² inside the monument and its buffer areas", gg_unit_name[[code]])
  p <- ggplot2::ggplot(d, ggplot2::aes(year, density, colour = zone)) +
    ggplot2::geom_line(linewidth = 0.9) + ggplot2::geom_point(size = 1.8) +
    ggplot2::facet_wrap(~gear, ncol = 1, scales = "free_y", drop = TRUE) +
    ggplot2::scale_colour_manual(values = cols[levels(d$zone)], name = NULL) +
    ggplot2::scale_x_continuous(breaks = 2015:2026, labels = function(x) gg_year_labels(as.character(x))) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0.02, 0.08))) +
    ggplot2::labs(title = title, subtitle = "US apparent fishing hours in each area / its area (km²), per year. Buffer areas: rings outside the monument boundary",
                  x = NULL, y = "Hours per 1,000 km²") +
    gg_theme(12) + ggplot2::theme(legend.position = "bottom", panel.grid.minor = ggplot2::element_blank())
  if (sum(d$hours) == 0) p <- p + ggplot2::annotate("text", x = 2020.5, y = 0.5, label = "No US fishing in these areas, 2015 - Sep 2026", size = 5, colour = gg_col$ink2)
  gg_save(p, path, 10, 3.2 + 2.4 * length(unique(d$gear)), dpi = 180, note = TRUE)
}

# US fishing hours per buffer ring (0-10 / 10-25 / 25-50 km outside the monument boundary), by unit, gear and
# year, with every unit x ring x gear x year (zeros included). Inside the monuments is left out.
buffer_ring_hours <- function(hours, unit_areas, years = 2015:2026) {
  rings <- unit_areas[unit_areas$layer == "buffer", c("area_id", "site_code", "zone", "area_km2")]
  h <- dplyr::filter(hours, period_type == "year", area_id %in% rings$area_id) |>
    dplyr::mutate(gear = gear_group(geartype), year = as.integer(year)) |>
    dplyr::group_by(area_id, year, gear) |>
    dplyr::summarise(hours = sum(fishing_hours), .groups = "drop")
  grid <- tidyr::expand_grid(area_id = rings$area_id, year = years, gear = names(gg_gear))
  dplyr::left_join(grid, h, by = c("area_id", "year", "gear")) |>
    dplyr::mutate(hours = dplyr::coalesce(hours, 0)) |>
    dplyr::left_join(rings, by = "area_id")
}

ring_density_plot <- function(d, title, subtitle) {
  d$zone <- factor(d$zone, levels = names(gg_rings))
  ggplot2::ggplot(d, ggplot2::aes(year, density, colour = zone)) +
    ggplot2::geom_line(linewidth = 0.9) + ggplot2::geom_point(size = 1.6) +
    ggplot2::scale_colour_manual(values = gg_rings, name = "Distance outside the monument boundary") +
    # document version: a label every second year
    ggplot2::scale_x_continuous(breaks = if (gg_titles()) 2015:2026 else seq(2016, 2026, 2),
                                labels = function(x) gg_year_labels(as.character(x))) +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0.02, 0.08))) +
    ggplot2::expand_limits(y = 0) +
    ggplot2::labs(title = title, subtitle = subtitle, x = NULL, y = "Apparent fishing hours per 1,000 km²") +
    gg_theme(12) + ggplot2::theme(legend.position = "bottom", panel.grid.minor = ggplot2::element_blank(),
                                  plot.margin = ggplot2::margin(5.5, if (gg_titles()) 5.5 else 16, 5.5, 5.5))
}

# All monument units together: US fishing hours per 1,000 km2 per year in each buffer ring, pooled over every
# unit (hours in all the units' rings at that distance / their total area), by gear.
# sites: the units to pool (site codes), NULL = all 7. PIHMNM only: c("JO", "JV", "WK", "HB", "PK").
fig_bq_buffer_density_all <- function(hours, unit_areas, path, sites = NULL) {
  r <- buffer_ring_hours(hours, unit_areas)
  if (!is.null(sites)) r <- dplyr::filter(r, site_code %in% sites)
  n_units <- length(unique(r$site_code))
  unit_list <- c(JO = "Johnston", JV = "Jarvis", WK = "Wake", HB = "Howland & Baker", PK = "Kingman & Palmyra",
                 RA = "Rose Atoll", PM = "Papahānaumokuākea")
  d <- r |>
    dplyr::group_by(gear, zone, year) |>
    dplyr::summarise(density = 1000 * sum(hours) / sum(area_km2), .groups = "drop") |>
    dplyr::mutate(gear = factor(gg_gear[gear], levels = gg_gear))
  p <- ring_density_plot(d, sprintf("US fishing intensity just outside the monuments, %s together",
                                     if (is.null(sites)) "all monument units" else sprintf("%d monument units", n_units)),
                         paste(sprintf("Apparent fishing hours in the buffer rings of %d monument units / total ring area, per year.", n_units),
                               paste("Units:", paste(unit_list[names(unit_list) %in% unique(r$site_code)], collapse = ", ")),
                               sep = "\n")) +
    ggplot2::facet_wrap(~gear, ncol = 1, scales = "free_y")
  gg_save(p, path, 10, 7.6, dpi = 180, note = TRUE)
}

# One panel per unit x gear with at least `min_hours` US fishing hours in its buffer rings in 2016 - Sep 2026;
# the others are listed in the text, not drawn. Returns the figure path.
fig_bq_buffer_density_units <- function(hours, unit_areas, path, min_hours = 500) {
  r <- buffer_ring_hours(hours, unit_areas)
  keep <- r |>
    dplyr::filter(year >= 2016) |>
    dplyr::group_by(site_code, gear) |>
    dplyr::summarise(total = sum(hours), .groups = "drop") |>
    dplyr::filter(total >= min_hours)
  d <- dplyr::semi_join(r, keep, by = c("site_code", "gear")) |>
    dplyr::mutate(density = 1000 * hours / area_km2,
                  panel = paste0(gg_unit_name[site_code], ": ", tolower(gg_gear[gear])))
  d$panel <- factor(d$panel, levels = unique(d$panel[order(d$gear, d$site_code)]))
  p <- ring_density_plot(d, "US fishing intensity just outside each monument",
                         sprintf("Apparent fishing hours in each buffer ring / its area, per year. Only units and gears with at least %s apparent fishing hours in the rings in 2016 - Sep 2026",
                                 scales::comma(min_hours))) +
    ggplot2::facet_wrap(~panel, ncol = 2, scales = "free_y")
  gg_save(p, path, 12, 2.4 + 2.8 * ceiling(nlevels(d$panel) / 2), dpi = 180, note = TRUE)
}

# US fishing inside monument areas while they were closed to commercial fishing, 0.1 deg cells (total hours,
# Jan 2015 - Sep 2026). Closed: the PIHMNM 50-200 nm bands except Apr 25 - Aug 8, 2025 (in_reopening_dates flags
# those month-days in every year, so only 2025 counts as open), the Papahanaumokuakea 2016 expansion from
# Sep 2016 (closed Aug 26, 2016: no fishing inside it in Aug 26-31, 2016), and the cores always. Totals match the
# trip table (monument_fishing, area_status == "closed").
closed_fishing_cells <- function(grid) {
  grid |>
    dplyr::filter(!is.na(monument_area_id), fishing_hours > 0) |>
    dplyr::mutate(year = as.integer(format(month, "%Y")),
                  closed = dplyr::case_when(
                    grepl("^PIHMNM-.*-expansion$", monument_area_id) ~ !(in_reopening_dates & year == 2025),
                    monument_area_id == "PMNM-PM-expansion" ~ month >= as.Date("2016-09-01"),
                    TRUE ~ TRUE)) |>
    dplyr::filter(closed)
}

# 2 x 2 maps of US fishing inside the monuments while closed (monument boundaries and land only, cells clipped to
# the monument areas). transit = the transit grid (US non-fishing hours per cell and year): drawn underneath in
# purple, to show whether the fishing cells sit on transit routes (possible transit misclassified as fishing) or
# off them.
fig_bq_closed_fishing_map <- function(grid, monument_fishing, areas_all, wcpfc, high_seas, land, path,
                                      codes = c("JO", "JV", "RA", "PM"), transit = NULL, transit_continuous = FALSE,
                                      transit_log = TRUE) {
  cl <- closed_fishing_cells(grid)
  cl$site_code <- sub("^[A-Z]+-([A-Z]{2})-.*$", "\\1", cl$monument_area_id)
  mf <- dplyr::filter(monument_fishing, area_status == "closed")
  mf$site_code <- sub("^[A-Z]+-([A-Z]{2})-.*$", "\\1", mf$area_id)
  br <- c(0, 1, 2.5, 5, 10, Inf); labs <- c("<1", "1-2.5", "2.5-5", "5-10", "10+")
  # blues, as for fishing while closed elsewhere in the report (red is kept for the reopening)
  blues <- gg_blues[3:7]
  transit_br <- c(0, 1, 5, 25, Inf)
  transit_fill <- c(`<1` = "#ece4f2", `1-5` = "#d6c5e5", `5-25` = "#b79bd2", `25+` = "#8e6bb4")
  gear_lab <- c(drifting_longlines = "drifting longline", tuna_purse_seines = "tuna purse seine")
  area_lab <- c(JO = "50-200 nm band", JV = "50-200 nm band", RA = "monument", PM = "2016 expansion and original monument")
  # Rose Atoll zoomed in on the monument (the default unit extent shows the whole AS EEZ)
  ext <- list(RA = list(x = c(-169.9, -166.5), y = c(-16.3, -13.0)))
  legend_done <- FALSE
  panels <- lapply(codes, function(code) {
    crs <- gg_unit_crs(code); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
    e0 <- if (is.null(ext[[code]])) gg_unit_ext[[code]] else ext[[code]]
    e <- gg_ext(e0$x, e0$y, crs); cs <- gg_cell_size(0.1, crs)
    b <- cl[cl$site_code == code, ] |>
      dplyr::group_by(lon = lon_bin, lat = lat_bin) |>
      dplyr::summarise(h = sum(fishing_hours), ids = list(unique(monument_area_id)), .groups = "drop")
    if (code == "PM") b$lon <- ifelse(b$lon > 0, b$lon - 360, b$lon)
    b$k <- gg_cut(b$h, br, labs)
    cells <- clip_cells_to_areas(b, L$mon, crs)
    s <- mf[mf$site_code == code, ]
    yrs <- range(as.integer(format(s$first_fishing_ping, "%Y")))
    gears <- paste(unique(gear_lab[cl$vessel_class[cl$site_code == code]]), collapse = ", ")
    sub <- sprintf("%s h, %d vessels, %d trips, %s%s, %s", scales::comma(sum(b$h), 1), dplyr::n_distinct(s$ssvid),
                   dplyr::n_distinct(s$trip_id), yrs[1], if (yrs[2] > yrs[1]) paste0("-", yrs[2]) else "", gears)
    under <- list()
    if (!is.null(transit)) {
      t <- transit |> dplyr::group_by(lon = lon_bin, lat = lat_bin) |> dplyr::summarise(h = sum(hours), .groups = "drop")
      if (code == "PM") t$lon <- ifelse(t$lon > 0, t$lon - 360, t$lon)
      tc <- gg_in_ext(gg_cells(t[t$h > 0, ], 0.1, crs), e)
      tc$k <- gg_cut(tc$v, transit_br, names(transit_fill))
      under <- if (transit_continuous) {
        # continuous purple gradient on a log scale (same limits in every panel, so one colour bar)
        # transit_log = FALSE: linear scale, 0 to 100+ h
        list(ggplot2::geom_tile(data = tc, ggplot2::aes(x, y, fill = pmin(pmax(v, if (transit_log) 0.1 else 0), 100)),
                                width = cs[1], height = cs[2]),
             # the 7 purples of the transit maps (fig_bq_transit_map), as one continuous gradient
             ggplot2::scale_fill_gradientn(colours = c("#efe6f5", "#d8c3e6", "#bd9bd3", "#9e72bd", "#7f4ea3", "#5f3184", "#3d1a5c"),
                                           trans = if (transit_log) "log10" else "identity",
                                          limits = if (transit_log) c(0.1, 100) else c(0, 100),
                                          breaks = if (transit_log) c(0.1, 1, 10, 100) else c(0, 25, 50, 75, 100),
                                          labels = if (transit_log) c("<0.1", "1", "10", "100+") else c("0", "25", "50", "75", "100+"),
                                          name = "US non-fishing (transit) hours per 0.1° cell, 2015 - Sep 2026",
                                          guide = ggplot2::guide_colourbar(title.position = "top", barwidth = grid::unit(18, "lines"))),
             ggnewscale::new_scale_fill())
      } else {
        # one layer per transit class with a fixed fill (no second fill scale)
        Filter(Negate(is.null), lapply(names(transit_fill), function(k) {
          d <- tc[tc$k == k, ]
          if (nrow(d)) ggplot2::geom_tile(data = d, ggplot2::aes(x, y), fill = transit_fill[[k]], width = cs[1], height = cs[2])
        }))
      }
    }
    # with transit underneath: the fishing cells as one blue outline (no fill), so the transit shows through
    fish <- if (!is.null(transit)) {
      old <- suppressMessages(sf::sf_use_s2(FALSE))
      u <- sf::st_union(sf::st_buffer(sf::st_geometry(cells), 1))
      suppressMessages(sf::sf_use_s2(old))
      # bright blue over a thin white halo, so it stands out on any purple shade
      list(ggplot2::geom_sf(data = u, fill = NA, colour = "white", linewidth = 1.5),
           ggplot2::geom_sf(data = u, fill = NA, colour = "#0047ff", linewidth = 0.85))
    } else ggplot2::geom_sf(data = cells, ggplot2::aes(fill = k, colour = k), linewidth = 0.15)
    ggplot2::ggplot() + under + fish +
      ggplot2::scale_colour_manual(values = stats::setNames(blues, labs), limits = labs, guide = "none") +
      ggplot2::geom_sf(data = L$mon, fill = NA, colour = gg_col$ink, linewidth = 0.5) +
      ggplot2::geom_sf(data = L$land, fill = gg_col$land, colour = gg_col$land_line, linewidth = 0.1) +
      ggplot2::scale_fill_manual(values = stats::setNames(blues, labs), limits = labs, drop = FALSE,
                                 name = "US apparent fishing hours per 0.1° cell, Jan 2015 - Sep 2026, while closed",
                                 guide = ggplot2::guide_legend(nrow = 1, title.position = "left")) +
      ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
      ggplot2::scale_x_continuous(breaks = if (code == "PM") c(180, -175, -170, -165, -160) else scales::breaks_pretty(4)) +
      ggplot2::labs(title = if (gg_titles()) sprintf("%s: %s", gg_unit_name[[code]], area_lab[[code]]) else gg_unit_name[[code]],
                    subtitle = sub, x = NULL, y = NULL) +
      gg_theme(12) +
      ggplot2::theme(panel.background = ggplot2::element_rect(fill = gg_col$ocean), panel.grid = ggplot2::element_blank(),
                     plot.title = ggplot2::element_text(size = 13, face = "bold"),
                     plot.subtitle = ggplot2::element_text(size = 11, colour = gg_col$ink2), legend.position = "bottom") +
      # one legend only, from the first map with every class (see fig_bq_closed_fishing_overview)
      (if ((transit_continuous || (is.null(transit) && all(labs %in% cells$k))) && !legend_done) { legend_done <<- TRUE; ggplot2::theme() }
       else ggplot2::theme(legend.position = "none"))
  })
  p <- (if (is.null(transit) || transit_continuous) patchwork::wrap_plots(c(panels, list(patchwork::guide_area())), design = "AB\nCD\nEE",
                                                    heights = c(1, 1, if (transit_continuous) 0.11 else 0.06), guides = "collect")
        else patchwork::wrap_plots(panels, ncol = 2)) +
    patchwork::plot_annotation(
      title = "US fishing inside the monuments while they were closed to commercial fishing, Jan 2015 - Sep 2026",
      subtitle = paste("AIS positions classified as fishing by GFW, summed per 0.1° cell (cells cut to the monument boundary). Closed: the 50-200 nm bands",
                       "except Apr 25 - Aug 8, 2025, the Papahānaumokuākea expansion from Aug 26, 2016, and the original monuments always.",
                       "No US fishing inside Wake, Howland & Baker or Kingman & Palmyra. Apparent fishing only: not confirmed violations.",
                       if (!is.null(transit)) paste("Blue outline: 0.1° cells with US fishing while closed.",
                                                    if (transit_continuous) "Purple: US non-fishing (transit) hours per 0.1° cell, 2015 - Sep 2026."
                                                    else "Purple: US non-fishing (transit) hours per 0.1° cell, 2015 - Sep 2026, in four shades: <1, 1-5, 5-25 and 25+ h."),
                       sep = "\n"),
      theme = ggplot2::theme(plot.title = ggplot2::element_text(size = 15, face = "bold"),
                             plot.subtitle = ggplot2::element_text(size = 11.5, colour = gg_col$ink2)))
  gg_save(p, path, 13, 13.8, dpi = 180)
}

# 0.1 deg cells (lon / lat lower-left corners, list column ids = monument area_ids the cell has pings in) as
# polygons in `crs`, cut to those monument areas (mon: projected monument areas with area_id)
clip_cells_to_areas <- function(b, mon, crs, res = 0.1) {
  old <- suppressMessages(sf::sf_use_s2(FALSE)); on.exit(suppressMessages(sf::sf_use_s2(old)), add = TRUE)
  polys <- lapply(seq_len(nrow(b)), function(i) {
    x <- b$lon[i]; y <- b$lat[i]
    sf::st_polygon(list(rbind(c(x, y), c(x + res, y), c(x + res, y + res), c(x, y + res), c(x, y))))
  })
  g <- sf::st_transform(sf::st_sfc(polys, crs = 4326), crs)
  # densify the cell edges so they stay straight after projection
  g <- sf::st_segmentize(g, 1000)
  out <- lapply(seq_len(nrow(b)), function(i) {
    m <- sf::st_union(sf::st_geometry(mon[mon$area_id %in% b$ids[[i]], ]))
    suppressWarnings(sf::st_intersection(g[i], sf::st_make_valid(m)))
  })
  keep <- lengths(out) > 0
  sf::st_sf(k = b$k[keep], v = b$h[keep], geometry = do.call(c, out[keep]))
}

# Matching ramps for the context map: blues for the fishing inside and greys for the fishing outside, with the same
# HCL lightness per class (greys = the blues without colour), so a class reads equally dark in both
context_ramps <- function(l = c(90, 80, 70, 60, 50), chroma = c(40, 60, 75, 85, 90), hue = 255) {
  list(blue = grDevices::hcl(hue, chroma, l, fixup = TRUE), grey = grDevices::hcl(hue, 0, l))
}

# US fishing outside the monuments (grid rows with no monument_area_id), Jan 2015 - Sep 2026, per 0.1 deg cell, as
# grey layers for a map in `crs` with extent `e` (projected). Cells crossing a monument boundary are cut so the grey
# stays outside it (those rows only hold the pings outside).
outside_fishing_layers <- function(grid, mon, crs, e, shift = FALSE, res = 0.1) {
  # same lightness as the blues of the fishing inside (context_ramps), linear 0 to 100+ h
  greys <- stats::setNames(context_ramps()$grey, c("<1", "1-5", "5-25", "25-100", "100+"))
  o <- dplyr::filter(grid, is.na(monument_area_id), fishing_hours > 0) |>
    dplyr::group_by(lon = lon_bin, lat = lat_bin) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  if (shift) o$lon <- ifelse(o$lon > 0, o$lon - 360, o$lon)
  o <- gg_in_ext(gg_cells(o, res, crs), list(x = e$x + c(-2e4, 2e4), y = e$y + c(-2e4, 2e4)))
  if (!nrow(o)) return(list())
  o$k <- gg_cut(o$h, c(0, 1, 5, 25, 100, Inf), names(greys))
  old <- suppressMessages(sf::sf_use_s2(FALSE)); on.exit(suppressMessages(sf::sf_use_s2(old)), add = TRUE)
  polys <- lapply(seq_len(nrow(o)), function(i) {
    x <- o$lon[i]; y <- o$lat[i]
    sf::st_polygon(list(rbind(c(x, y), c(x + res, y), c(x + res, y + res), c(x, y + res), c(x, y))))
  })
  g <- sf::st_segmentize(sf::st_transform(sf::st_sfc(polys, crs = 4326), crs), 1000)
  m <- sf::st_make_valid(sf::st_union(sf::st_geometry(mon)))
  hit <- lengths(sf::st_intersects(g, m)) > 0
  if (any(hit)) g[hit] <- suppressWarnings(sf::st_difference(g[hit], m))
  d <- sf::st_sf(v = o$h, geometry = g)
  d <- d[!sf::st_is_empty(d), ]
  # own fill and colour scale (with a legend), then fresh scales for the layers drawn on top
  list(ggplot2::geom_sf(data = d, ggplot2::aes(fill = v, colour = v), linewidth = 0.1),
       gg_linear_fill(unname(greys), 100, "US apparent fishing hours per 0.1° cell, Jan 2015 - Sep 2026, outside the monuments",
                      order = 2, aesthetics = c("fill", "colour")),
       ggnewscale::new_scale_fill(), ggnewscale::new_scale_colour())
}

# Overview of US fishing inside the monuments while closed: one thin monthly strip per area on top (open periods
# shaded), and one zoomed map per area in a single row underneath (monument boundaries and land only).
# context = TRUE: US fishing outside the monuments (same span) drawn underneath in light greys, cut away from the
# monument areas, as context for the fishing inside.
fig_bq_closed_fishing_overview <- function(grid, monument_fishing, areas_all, wcpfc, high_seas, land, path,
                                           codes = c("JO", "JV", "RA", "PM"), context = FALSE) {
  cl <- closed_fishing_cells(grid)
  cl$site_code <- sub("^[A-Z]+-([A-Z]{2})-.*$", "\\1", cl$monument_area_id)
  mf <- dplyr::filter(monument_fishing, area_status == "closed")
  mf$site_code <- sub("^[A-Z]+-([A-Z]{2})-.*$", "\\1", mf$area_id)
  # context = TRUE: one scale for the fishing inside and outside (outside cells reach a few hundred hours)
  br <- if (context) c(0, 1, 5, 25, 100, Inf) else c(0, 1, 2.5, 5, 10, Inf)
  labs <- if (context) c("<1", "1-5", "5-25", "25-100", "100+") else c("<1", "1-2.5", "2.5-5", "5-10", "10+")
  # blues, as for fishing while closed elsewhere in the report (red is kept for the reopening)
  reds <- if (context) context_ramps()$blue else gg_blues[3:7]
  gear_lab <- c(drifting_longlines = "drifting longline", tuna_purse_seines = "tuna purse seine")
  area_lab <- c(JO = "Johnston, 50-200 nm band", JV = "Jarvis, 50-200 nm band", RA = "Rose Atoll",
                PM = "Papahānaumokuākea, 2016 expansion and original monument")
  # zoomed on the fishing cells (with a margin), not the whole unit
  ext <- list(JO = list(x = c(-171, -164.4), y = c(12.9, 19.8)), JV = list(x = c(-163.4, -156.9), y = c(-3.9, 2.6)),
              RA = list(x = c(-169.4, -166.9), y = c(-15.7, -13.3)), PM = list(x = c(-171.6, -161.6), y = c(18.6, 28.8)))
  info <- vapply(codes, function(code) {
    s <- mf[mf$site_code == code, ]
    yrs <- range(as.integer(format(s$first_fishing_ping, "%Y")))
    sprintf("%s h, %d vessels, %d trips, %s", scales::comma(sum(cl$fishing_hours[cl$site_code == code]), 1),
            dplyr::n_distinct(s$ssvid), dplyr::n_distinct(s$trip_id),
            paste(unique(gear_lab[cl$vessel_class[cl$site_code == code]]), collapse = ", "))
  }, "")
  # document version: Papahānaumokuākea without the area detail (in the caption), so the strip fits the page
  slab <- area_lab[codes]; if (!gg_titles()) slab[codes == "PM"] <- "Papahānaumokuākea"
  strip <- stats::setNames(paste0(slab, ": ", info), codes)

  # monthly strips
  months <- seq(as.Date("2015-01-01"), as.Date("2026-09-01"), by = "month")
  mo <- cl |> dplyr::group_by(site_code, month) |> dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  mo <- tidyr::expand_grid(site_code = codes, month = months) |>
    dplyr::left_join(mo, by = c("site_code", "month")) |> dplyr::mutate(h = dplyr::coalesce(h, 0))
  mo$area <- factor(strip[mo$site_code], levels = strip)
  open <- dplyr::bind_rows(
    data.frame(site_code = c("JO", "JV"), x0 = as.Date("2025-04-01"), x1 = as.Date("2025-09-01")),
    data.frame(site_code = "PM", x0 = as.Date("2015-01-01"), x1 = as.Date("2016-09-01")))
  open <- open[open$site_code %in% codes, ]
  open$area <- factor(strip[open$site_code], levels = strip)
  bars <- ggplot2::ggplot(mo) +
    ggplot2::geom_rect(data = open, ggplot2::aes(xmin = x0, xmax = x1, ymin = -Inf, ymax = Inf), fill = gg_col$shade) +
    ggplot2::geom_col(ggplot2::aes(month + 14, h), width = 26, fill = gg_blues[4]) +
    ggplot2::facet_wrap(~area, ncol = 1, scales = "free_y") +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.15)), breaks = scales::breaks_pretty(if (gg_titles()) 3 else 2)) +
    ggplot2::labs(x = NULL, y = "Apparent fishing hours per month") +
    gg_theme(12) + gg_bars_theme() + gg_month_axis() +
    # document version: strip titles at the size of the map titles below
    ggplot2::theme(strip.text = ggplot2::element_text(hjust = 0, face = "bold", size = if (gg_titles()) 11.5 else 9.5))

  # maps: cells, monument boundaries and land only
  legend_done <- FALSE
  maps <- lapply(codes, function(code) {
    crs <- gg_unit_crs(code); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
    e <- gg_ext(ext[[code]]$x, ext[[code]]$y, crs); cs <- gg_cell_size(0.1, crs)
    b <- cl[cl$site_code == code, ] |>
      dplyr::group_by(lon = lon_bin, lat = lat_bin) |>
      dplyr::summarise(h = sum(fishing_hours), ids = list(unique(monument_area_id)), .groups = "drop")
    if (code == "PM") b$lon <- ifelse(b$lon > 0, b$lon - 360, b$lon)
    b$k <- gg_cut(b$h, br, labs)
    # every ping in these rows is inside the monument (ST_COVERS on its exact position), so each 0.1 deg cell is
    # clipped to the monument area(s) it has pings in: no colour outside the boundary where no fishing was counted
    cells <- clip_cells_to_areas(b, L$mon, crs)
    under <- if (context) outside_fishing_layers(grid, L$mon, crs, e, code == "PM") else list()
    # linear gradient from 0 to the top class (10 h, or 100 h with the outside fishing as context), fill and outline
    ggplot2::ggplot() + under +
      ggplot2::geom_sf(data = cells, ggplot2::aes(fill = v, colour = v), linewidth = 0.15) +
      gg_linear_fill(reds, utils::tail(br[is.finite(br)], 1),
                     if (gg_titles()) "US apparent fishing hours per 0.1° cell, Jan 2015 - Sep 2026, while closed"
                     else "US apparent fishing hours per 0.1° cell while closed",
                     title_position = if (gg_titles()) "top" else "left",
                     order = 1, aesthetics = c("fill", "colour")) +
      # document version: colour bar as in the Johnston figure (framed, ticks, title on the left), so the top label
      # (10+) is not cut at the page edge
      (if (!gg_titles()) list(
        ggplot2::guides(fill = ggplot2::guide_colourbar(
          title.position = "left", title.vjust = 0.9, direction = "horizontal", order = 1,
          barwidth = grid::unit(11, "lines"), barheight = grid::unit(0.8, "lines"),
          theme = ggplot2::theme(legend.frame = ggplot2::element_rect(colour = "black", linewidth = 0.4),
                                 legend.ticks = ggplot2::element_line(colour = "black", linewidth = 0.4)))),
        ggplot2::theme(legend.title = ggplot2::element_text(margin = ggplot2::margin(r = 10)),
                       legend.text = ggplot2::element_text(margin = ggplot2::margin(t = 6))))) +
      ggplot2::geom_sf(data = L$mon, fill = NA, colour = gg_col$ink, linewidth = 0.5) +
      ggplot2::geom_sf(data = L$land, fill = gg_col$land, colour = gg_col$land_line, linewidth = 0.1) +
      ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
      ggplot2::scale_x_continuous(breaks = scales::breaks_pretty(if (gg_titles()) 3 else 2)) +
      ggplot2::scale_y_continuous(breaks = scales::breaks_pretty(3)) +
      ggplot2::labs(title = sub(",.*$", "", area_lab[[code]]), x = NULL, y = NULL) +
      gg_theme(11) +
      ggplot2::theme(panel.background = ggplot2::element_rect(fill = gg_col$ocean), panel.grid = ggplot2::element_blank(),
                     plot.title = ggplot2::element_text(size = if (gg_titles()) 12.5 else 9.5, face = "bold"), legend.position = "bottom") +
      # one legend only, from the first map
      (if (!legend_done) { legend_done <<- TRUE; ggplot2::theme(legend.box = "horizontal", legend.spacing.x = grid::unit(30, "pt")) }
       else ggplot2::theme(legend.position = "none"))
  })
  # map widths in proportion to their aspect ratios, so the row has one height
  asp <- vapply(codes, function(code) {
    e <- gg_ext(ext[[code]]$x, ext[[code]]$y, gg_unit_crs(code)); diff(e$x) / diff(e$y)
  }, 0)
  row <- patchwork::wrap_plots(maps, nrow = 1, widths = asp)
  # the map legend goes in its own slot under the maps (guide_area), so it does not squeeze the map row
  p <- (patchwork::wrap_plots(bars, row, patchwork::guide_area(), ncol = 1, heights = c(if (gg_titles()) 1.45 else 2.3, 1, 0.12),
                              guides = "collect") &
         # collected legends (inside and outside colour bars) side by side under the maps
         ggplot2::theme(legend.box = "horizontal", legend.spacing.x = grid::unit(40, "pt"))) +
    patchwork::plot_annotation(
      title = "US fishing inside the monuments while they were closed to commercial fishing, Jan 2015 - Sep 2026",
      subtitle = paste("AIS positions classified as fishing by GFW. Top: hours per month in each area (shaded: open to fishing, not counted).",
                       "Bottom: hours per 0.1° cell, maps zoomed on the fishing. No US fishing inside Wake, Howland & Baker or Kingman & Palmyra.",
                       "Apparent fishing only: not confirmed violations.",
                       if (context) "Grey: US fishing outside the monuments over the same period, for context.",
                       sep = "\n"),
      caption = gg_2015_note,
      theme = ggplot2::theme(plot.title = ggplot2::element_text(size = 15, face = "bold"),
                             plot.subtitle = ggplot2::element_text(size = 11.5, colour = gg_col$ink2),
                             plot.caption = ggplot2::element_text(size = 10, colour = gg_col$ink2, hjust = 0)))
  gg_save(p, path, 15, if (gg_titles()) 10.8 else 13.5, dpi = 180)
}

# ---- Ping-level checks of the fishing inside the monuments while closed ----------------------------------------
# (data/bq_gfw_analysis/closed_fishing_pings_us.csv.gz, sql/report_closed_fishing_pings_us.sql: every position of
# each vessel from 24 h before to 24 h after its closed-area fishing on a trip)

read_closed_fishing_pings_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(
    window_id = "c", unit = "c", ssvid = "c", vessel_class = "c", seg_id = "c", area_id = "c", area_status = "c",
    is_fishing = "l", .default = "?"))
}

pc_unit_name <- c(`PIHMNM-JO` = "Johnston", `PIHMNM-JV` = "Jarvis", `RAMNM-RA` = "Rose Atoll", `PMNM-PM` = "Papahānaumokuākea")
closed_dist_br <- c(0, 1, 2, 10, 25, 50, 100, Inf)
closed_dist_labs <- c("< 1 km", "1-2 km", "2-10 km", "10-25 km", "25-50 km", "50-100 km", "> 100 km")

# Closed-area fishing pings (fishing, inside a monument area while it was closed)
closed_fishing_only <- function(p) dplyr::filter(p, is_fishing, area_status %in% "closed")

# Hours of fishing while closed by distance from the monument's outer boundary (exact ping positions), per monument
# and in total: hours and % of the monument's hours per class, plus the median and 90th percentile distance
closed_fishing_distance_table <- function(p) {
  cf <- closed_fishing_only(p) |>
    dplyr::mutate(monument = unname(pc_unit_name[unit]),
                  d = factor(closed_dist_labs[findInterval(dist_boundary_km, closed_dist_br)], levels = closed_dist_labs))
  one <- function(x, name) {
    h <- tapply(x$hours, x$d, sum); h[is.na(h)] <- 0
    w <- x$hours / sum(x$hours); o <- order(x$dist_boundary_km); cw <- cumsum(w[o])
    q <- function(pr) x$dist_boundary_km[o][which(cw >= pr)[1]]
    data.frame(Monument = name, Hours = round(sum(x$hours)),
               t(stats::setNames(sprintf("%.0f (%.0f%%)", h, 100 * h / sum(h)), closed_dist_labs)),
               `Median km` = round(q(0.5)), `90% within km` = round(q(0.9)), check.names = FALSE)
  }
  rbind(do.call(rbind, lapply(split(cf, cf$monument)[unname(pc_unit_name)[unname(pc_unit_name) %in% cf$monument]],
                              function(x) one(x, x$monument[1]))),
        one(cf, "All"))
}

# Cumulative share of the hours fished while closed against the distance inside the boundary, one line per monument
fig_bq_closed_fishing_distance <- function(p, path) {
  cf <- closed_fishing_only(p) |> dplyr::mutate(monument = factor(unname(pc_unit_name[unit]), levels = unname(pc_unit_name)))
  cum <- cf |>
    dplyr::arrange(monument, dist_boundary_km) |>
    dplyr::group_by(monument) |>
    dplyr::mutate(share = 100 * cumsum(hours) / sum(hours)) |>
    dplyr::ungroup()
  lab <- cf |> dplyr::group_by(monument) |> dplyr::summarise(h = sum(hours), .groups = "drop") |>
    dplyr::mutate(l = sprintf("%s (%s h)", monument, scales::comma(h, 1)))
  cols <- c(Johnston = "#c0392b", Jarvis = gg_col$ps, `Rose Atoll` = "#7f4ea3", `Papahānaumokuākea` = gg_col$ll)
  p <- ggplot2::ggplot(cum, ggplot2::aes(dist_boundary_km, share, colour = monument)) +
    ggplot2::annotate("rect", xmin = 0, xmax = 2, ymin = -Inf, ymax = Inf, fill = "#c9d9e6") +
    ggplot2::geom_vline(xintercept = 2, linetype = "22", colour = gg_col$ink2, linewidth = 0.4) +
    # label written vertically just right of the 2 km line, high enough to clear the lines
    ggplot2::annotate("text", x = 2, y = 97, label = "within 2 km", angle = 90, hjust = 1, vjust = 1.4, size = 3.4,
                      colour = gg_col$ink2) +
    ggplot2::geom_step(linewidth = 0.9) +
    ggplot2::scale_colour_manual(values = cols, labels = stats::setNames(lab$l, as.character(lab$monument)), name = NULL) +
    ggplot2::scale_x_continuous(breaks = c(0, 25, 50, 100, 150, 200), expand = ggplot2::expansion(c(0, 0.02))) +
    ggplot2::scale_y_continuous(breaks = seq(0, 100, 25), labels = function(x) paste0(x, "%"), expand = c(0, 0)) +
    ggplot2::coord_cartesian(ylim = c(0, 100)) +
    ggplot2::labs(title = "How far inside the boundary the fishing while closed happened",
                  subtitle = paste("Share of each monument's apparent fishing hours while closed fished within a given distance of its outer boundary",
                                   "(exact AIS positions).", sep = "\n"),
                  x = "Distance inside the monument's outer boundary (km)", y = "Cumulative share of apparent fishing hours") +
    gg_theme(12) + ggplot2::theme(legend.position = "bottom", panel.grid.minor = ggplot2::element_blank())
  gg_save(p, path, 10, 6.2, dpi = 180)
}

# Speed of the fishing while closed vs the same vessels' other positions in the same windows (fishing outside the
# closed areas, and moving without fishing), by gear: hours per 0.5-knot speed bin, as a share of each group's hours.
# Transit wrongly classified as fishing would show fishing positions at transit speeds.
fig_bq_closed_fishing_speed <- function(p, path) {
  d <- p |>
    dplyr::filter(!is.na(speed_knots), hours > 0, hours <= 12) |>
    dplyr::mutate(group = dplyr::case_when(
      is_fishing & area_status %in% "closed" ~ "Fishing inside the closed area",
      is_fishing ~ "Fishing elsewhere (same vessels, +/- 24 h)",
      speed_knots >= 1 ~ "Not fishing, moving (same vessels, +/- 24 h)",
      TRUE ~ NA_character_),
      gear = ifelse(grepl("longline", vessel_class), "Drifting longline", "Tuna purse seine")) |>
    dplyr::filter(!is.na(group)) |>
    dplyr::mutate(group = factor(group, levels = c("Fishing inside the closed area", "Fishing elsewhere (same vessels, +/- 24 h)",
                                                   "Not fishing, moving (same vessels, +/- 24 h)")),
                  bin = pmin(floor(speed_knots * 2) / 2, 15))
  s <- d |> dplyr::group_by(gear, group, bin) |> dplyr::summarise(h = sum(hours), .groups = "drop") |>
    dplyr::group_by(gear, group) |> dplyr::mutate(share = 100 * h / sum(h)) |> dplyr::ungroup()
  med <- d |> dplyr::group_by(gear, group) |>
    dplyr::summarise(m = stats::median(speed_knots), h = sum(hours), .groups = "drop")
  cols <- c(`Fishing inside the closed area` = gg_blues[5], `Fishing elsewhere (same vessels, +/- 24 h)` = "#9aa7b0",
            `Not fishing, moving (same vessels, +/- 24 h)` = "#8e6bb4")
  # speeds below which these vessels rarely transit (green band): fishing inside the closed areas there is hard to
  # explain as misclassified transit
  band <- data.frame(gear = c("Drifting longline", "Tuna purse seine"), cut = c(5.5, 5))
  ins <- dplyr::filter(d, group == "Fishing inside the closed area") |> dplyr::left_join(band, by = "gear")
  lab <- ins |> dplyr::group_by(gear) |>
    dplyr::summarise(l = sprintf("Fishing inside below %s kn: %s of %s h (%s%%)", cut[1], round(sum(hours[speed_knots < cut])),
                                 round(sum(hours)), round(100 * sum(hours[speed_knots < cut]) / sum(hours))), .groups = "drop")
  p <- ggplot2::ggplot(s, ggplot2::aes(bin + 0.25, share, colour = group)) +
    ggplot2::geom_rect(data = band, ggplot2::aes(xmin = 0, xmax = cut, ymin = -Inf, ymax = Inf), fill = "#d9f0d3",
                       alpha = 0.8, inherit.aes = FALSE) +
    ggplot2::geom_text(data = lab, ggplot2::aes(x = 15, y = Inf, label = l), hjust = 1, vjust = 1.5, size = 3.6,
                       colour = "#1e6b2b", inherit.aes = FALSE) +
    ggplot2::geom_step(ggplot2::aes(x = bin), linewidth = 0.9, direction = "hv") +
    ggplot2::geom_vline(data = med, ggplot2::aes(xintercept = m, colour = group), linetype = "22", linewidth = 0.6,
                        show.legend = FALSE) +
    ggplot2::facet_wrap(~ gear, ncol = 1, scales = "free_y") +
    ggplot2::scale_colour_manual(values = cols, name = NULL,
                                 guide = ggplot2::guide_legend(ncol = if (gg_titles()) 3 else 1)) +
    ggplot2::scale_x_continuous(breaks = seq(0, 15, 2.5), labels = function(x) ifelse(x == 15, "15+", x),
                                expand = ggplot2::expansion(c(0, 0.01))) +
    ggplot2::scale_y_continuous(labels = function(x) paste0(x, "%"), expand = ggplot2::expansion(c(0, 0.08))) +
    ggplot2::labs(title = "Speed of the fishing inside closed areas vs the same vessels' other activity",
                  subtitle = paste("Share of each group's hours per 0.5-knot speed bin, positions from 24 h before to 24 h after each",
                                   "closed-area fishing episode (AIS, GFW fishing model). Dashed lines: medians.",
                                   "Green: speeds below which these vessels rarely transit (longline 5.5 kn, purse seine 5 kn).", sep = "\n"),
                  x = "Speed (knots)", y = "Share of hours") +
    gg_theme(12) + ggplot2::theme(legend.position = "bottom", panel.grid.minor = ggplot2::element_blank())
  gg_save(p, path, 10, 8, dpi = 180)
}

# One map per monument of the fishing while closed (positions with a speed, no AIS gap > 12 h, as in the speed
# figure): each 0.1 deg cell coloured by the share of its fishing hours below the speeds at which these vessels
# rarely transit (longline < 5.5 kn, purse seine < 5 kn; the green band of the speed figure). Cells cut to the
# monument boundary.
fig_bq_closed_fishing_speed_map <- function(p, areas_all, wcpfc, high_seas, land, path, cuts = c(longline = 5.5, purse_seine = 5)) {
  d <- closed_fishing_only(p) |>
    dplyr::filter(!is.na(speed_knots), hours > 0, hours <= 12) |>
    dplyr::mutate(cut = ifelse(grepl("longline", vessel_class), cuts[["longline"]], cuts[["purse_seine"]]),
                  slow = speed_knots < cut, code = sub("^[A-Z]+-([A-Z]{2})$", "\\1", unit),
                  lon_bin = round(floor(round(lon / 0.1, 6)) * 0.1, 6), lat_bin = round(floor(round(lat / 0.1, 6)) * 0.1, 6))
  codes <- c("JO", "JV", "RA", "PM")
  ext <- list(JO = list(x = c(-171, -164.4), y = c(12.9, 19.8)), JV = list(x = c(-163.4, -156.9), y = c(-3.9, 2.6)),
              RA = list(x = c(-169.4, -166.9), y = c(-15.7, -13.3)), PM = list(x = c(-171.6, -161.6), y = c(18.6, 28.8)))
  # cells with some fishing below transit speeds: purple (little) to blue (all), no white midpoint; cells with all
  # their fishing at transit speeds (0%) apart, in solid orange
  cols <- gg_blues[2:7]
  zero_col <- "#d95f02"
  first <- TRUE
  maps <- lapply(codes, function(code) {
    crs <- gg_unit_crs(code); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
    e <- gg_ext(ext[[code]]$x, ext[[code]]$y, crs)
    x <- d[d$code == code, ]
    b <- x |> dplyr::group_by(lon = lon_bin, lat = lat_bin) |>
      dplyr::summarise(tot = sum(hours), h = 100 * sum(hours[slow]) / sum(hours), ids = list(unique(area_id)), .groups = "drop")
    if (code == "PM") b$lon <- ifelse(b$lon > 0, b$lon - 360, b$lon)
    b$k <- "x"
    cells <- clip_cells_to_areas(b, L$mon, crs)
    sub <- sprintf("%s of %s h below transit speeds (%s%%)", scales::comma(sum(x$hours[x$slow]), 1),
                   scales::comma(sum(x$hours), 1), round(100 * sum(x$hours[x$slow]) / sum(x$hours)))
    # cells with all their fishing at transit speeds (0%) drawn apart, in orange on top
    zero <- cells[cells$v < 1e-7, ]; rest <- cells[cells$v >= 1e-7, ]
    zero$lab <- rep("0%", nrow(zero))
    g <- ggplot2::ggplot() +
      ggplot2::geom_sf(data = rest, ggplot2::aes(fill = v, colour = v), linewidth = 0.15) +
      # oob squish: shares of exactly 100% can come out a hair above it in floating point
      ggplot2::scale_fill_gradientn(colours = cols, limits = c(0, 100), oob = scales::squish, breaks = seq(25, 100, 25),
                                    labels = function(z) paste0(z, "%"), aesthetics = c("fill", "colour"),
                                    name = "Share of the cell's apparent fishing hours below transit speeds (longline < 5.5 kn, purse seine < 5 kn)",
                                    guide = ggplot2::guide_colourbar(title.position = "top", order = 2, barwidth = grid::unit(22, "lines"),
                                                                     barheight = grid::unit(0.8, "lines"))) +
      ggnewscale::new_scale_fill() + ggnewscale::new_scale_colour() +
      ggplot2::geom_sf(data = zero, ggplot2::aes(fill = lab, colour = lab), linewidth = 0.15) +
      # the 0% key sits just left of the colour bar, as its starting point
      ggplot2::scale_fill_manual(values = c(`0%` = zero_col), name = " ", aesthetics = c("fill", "colour"), drop = FALSE,
                                 limits = "0%",
                                 guide = ggplot2::guide_legend(order = 1, title.position = "top", label.position = "bottom",
                                                               keywidth = grid::unit(1.6, "lines"), keyheight = grid::unit(0.8, "lines"))) +
      ggplot2::geom_sf(data = L$mon, fill = NA, colour = gg_col$ink, linewidth = 0.5) +
      ggplot2::geom_sf(data = L$land, fill = gg_col$land, colour = gg_col$land_line, linewidth = 0.1) +
      ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
      ggplot2::scale_x_continuous(breaks = scales::breaks_pretty(if (gg_titles()) 3 else 2)) +
      ggplot2::scale_y_continuous(breaks = scales::breaks_pretty(3)) +
      ggplot2::labs(title = gg_unit_name[[code]], subtitle = sub, x = NULL, y = NULL) +
      gg_theme(11) +
      ggplot2::theme(panel.background = ggplot2::element_rect(fill = gg_col$ocean), panel.grid = ggplot2::element_blank(),
                     plot.title = ggplot2::element_text(size = if (gg_titles()) 12.5 else 9.5, face = "bold"),
                     plot.subtitle = ggplot2::element_text(size = 10, colour = gg_col$ink2),
                     legend.position = if (first) "bottom" else "none")
    first <<- FALSE
    g
  })
  asp <- vapply(codes, function(code) { e <- gg_ext(ext[[code]]$x, ext[[code]]$y, gg_unit_crs(code)); diff(e$x) / diff(e$y) }, 0)
  p <- (patchwork::wrap_plots(c(maps, list(patchwork::guide_area())), design = "ABCD\nEEEE", widths = asp,
                              heights = c(1, if (gg_titles()) 0.12 else 0.2), guides = "collect") &
         # colour bar and the orange key side by side
         ggplot2::theme(legend.box = "horizontal", legend.box.just = "bottom", legend.spacing.x = grid::unit(4, "pt"))) +
    patchwork::plot_annotation(
      title = "Fishing inside the monuments while closed, by speed",
      subtitle = paste("Each 0.1° cell coloured by the share of its apparent fishing hours at speeds below which these vessels rarely transit (blue)",
                       "(light: little, dark: all). Orange: cells with all their fishing at transit speeds (0%). Positions with a speed and no AIS gap > 12 h, as in the speed figure. Cells cut to the monument boundary.",
                       sep = "\n"),
      theme = ggplot2::theme(plot.title = ggplot2::element_text(size = 15, face = "bold"),
                             plot.subtitle = ggplot2::element_text(size = 11.5, colour = gg_col$ink2)))
  # document version: less height, so the map titles and the legend sit close to the maps
  gg_save(p, path, 15, if (gg_titles()) 6.6 else 5.1, dpi = 180)
}

# ---- Fleet effort trends ---------------------------------------------------------------------------------------
# US grounds of one gear: the 1 degree cells where the US fleet of that gear fished on average at least `min_h`
# hours a year in either period, `early` or `late` (the same rule as the public comment change map,
# fig_pc_ll_change_map(), so both figures cover the same cells)
us_grounds_cells <- function(g, early = 2016:2020, late = 2021:2025, min_h = 10) {
  g |>
    dplyr::filter(flag_group == "USA", year %in% c(early, late)) |>
    dplyr::mutate(per = ifelse(year %in% early, "e", "l")) |>
    dplyr::group_by(gear, lon1, lat1, per) |>
    dplyr::summarise(h = sum(fishing_hours) / ifelse(per[1] == "e", length(early), length(late)), .groups = "drop") |>
    dplyr::group_by(gear, lon1, lat1) |>
    dplyr::summarise(h = max(h), .groups = "drop") |>
    dplyr::filter(h >= min_h) |>
    dplyr::select(gear, lon1, lat1)
}

# Longline cells are kept only inside the longline comparison area of the public comment (160E - 150W, 25S - 45N,
# pc_box in r/functions_public_comment.R): it leaves out the South Pacific albacore grounds east of New Zealand
# (38-46S), fished by US trollers / pole-and-line vessels that GFW classifies as drifting longliners.
ll_box <- list(lon = c(160, 210), lat = c(-25, 45))
# box = FALSE: no longline box (maps that show every cell in their frame)
read_effort_grid_1deg_year <- function(path, box = TRUE) {
  readr::read_csv(path, show_col_types = FALSE) |>
    dplyr::mutate(gear = gear_group(vessel_class), lon360 = ifelse(lon1 < 0, lon1 + 360, lon1)) |>
    dplyr::filter(gear %in% names(gg_gear),
                  !box | gear != "longline" | (lon360 >= ll_box$lon[1] & lon360 < ll_box$lon[2] &
                                          lat1 >= ll_box$lat[1] & lat1 < ll_box$lat[2])) |>
    dplyr::select(-lon360)
}

# Fishing hours per year, US vs non-US, inside the US grounds of each gear (us_grounds_cells), one panel per gear
# (purse seine = tuna purse seines + other purse seines). Unknown flags left out. 2026: January - September.
# min_h = 0: every cell with any US fishing of that gear in `years`
fig_bq_fleet_effort <- function(grid_path, path, early = 2016:2020, late = 2021:2025, min_h = 10) {
  g <- read_effort_grid_1deg_year(grid_path)
  cells <- us_grounds_cells(g, early, late, min_h)
  d <- g |>
    dplyr::semi_join(cells, by = c("gear", "lon1", "lat1")) |>
    dplyr::filter(flag_group %in% c("USA", "foreign")) |>
    dplyr::mutate(fleet = factor(ifelse(flag_group == "USA", "US", "Non-US"), levels = c("Non-US", "US"))) |>
    dplyr::group_by(year, gear, fleet) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  n <- dplyr::count(cells, gear)
  cov <- g |> dplyr::filter(flag_group == "USA", year %in% c(early, late)) |>
    dplyr::left_join(dplyr::mutate(cells, inside = TRUE), by = c("gear", "lon1", "lat1")) |>
    dplyr::group_by(gear) |>
    dplyr::summarise(pct = round(100 * sum(fishing_hours[inside %in% TRUE]) / sum(fishing_hours)), .groups = "drop")
  yr <- function(x) gg_year_labels(as.character(x))
  one <- function(gr, col) {
    x <- dplyr::filter(d, gear == gr)
    # label over each US bar: US share of all (US + non-US) apparent fishing hours that year
    us <- x |> dplyr::group_by(year) |> dplyr::mutate(pct = 100 * h / sum(h)) |> dplyr::ungroup() |>
      dplyr::filter(fleet == "US")
    ttl <- if (!gg_titles()) gg_gear[[gr]] else
      sprintf("%s: the %s one-degree cells where US %s fished (%s%% of their hours in those years)", gg_gear[[gr]],
              n$n[n$gear == gr], if (gr == "longline") "longliners" else "purse seiners", cov$pct[cov$gear == gr])
    ggplot2::ggplot(x, ggplot2::aes(factor(year), h / 1000, fill = fleet)) +
      ggplot2::geom_col(width = 0.75) +
      ggplot2::geom_text(data = us, ggplot2::aes(factor(year), h / 1000, label = paste0(round(pct), "%")),
                         # bold, and a darker shade of the purse seine yellow so it reads on white
                         vjust = -0.4, size = 3, fontface = "bold",
                         colour = if (gr == "purse_seine") "#a87900" else col) +
      ggplot2::scale_fill_manual(values = c(`Non-US` = "#c9ced3", US = col), name = NULL) +
      ggplot2::scale_x_discrete(labels = yr) +
      ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(c(0, 0.06))) +
      ggplot2::labs(title = ttl, x = NULL, y = "Apparent fishing hours (thousands)") +
      gg_theme(12) + gg_bars_theme() +
      # document version: legend above the panel on the right, the panel title on the same row on the left
      (if (!gg_titles()) ggplot2::theme(legend.position = "top", legend.justification = "right", legend.direction = "horizontal",
                                        legend.margin = ggplot2::margin(0, 0, 0, 0),
                                        legend.box.spacing = grid::unit(2, "pt"),
                                        plot.title = ggplot2::element_text(size = 12.5, face = "bold", margin = ggplot2::margin(b = -15))) else
      ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.01, 0.99), legend.justification = c(0, 1),
                     legend.background = ggplot2::element_blank(), legend.direction = "horizontal",
                     plot.title = ggplot2::element_text(size = 12.5)))
  }
  p <- patchwork::wrap_plots(one("longline", gg_col$ll), one("purse_seine", gg_col$ps), ncol = 1) +
    patchwork::plot_annotation(
      title = "Apparent fishing hours per year in the US fishing grounds, US and non-US fleets",
      subtitle = sprintf(paste("US fishing grounds: one-degree cells where the US fleet of each gear fished at least %s hours a year on average",
                               "in %s-%s or in %s-%s (as in the change maps). WCPFC Convention Area, longline within 160°E-150°W and 25°S-45°N.",
                               "Numbers: US share of all apparent fishing hours that year. Vessels with unknown flag left out.", sep = "\n"),
                         min_h, min(early), max(early), min(late), max(late)),
      theme = ggplot2::theme(plot.title = ggplot2::element_text(face = "bold", size = 15),
                             plot.subtitle = ggplot2::element_text(size = 11.5, colour = gg_col$ink2)))
  gg_save(p, path, 11, 9.8, dpi = 180, note = TRUE)
}

# Where a fleet fishes, one map per gear (stacked), with the preliminary fleet-map styling. Separate maps
# so neither gear hides the other (e.g. the large non-US purse seine fleet under the longline layer).
fig_bq_fleet_map <- function(gear_bins, areas_all, wcpfc, high_seas, land, path, title, subtitle) {
  crs <- gg_crs(0, -150)
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  ext <- gg_ext(c(98, -128), c(-55, 52), crs)
  cs <- gg_cell_size(0.1, crs, pad = 1)
  gear_ramp <- function(col) grDevices::colorRampPalette(c("#f2f2f2", col, "#101010"))(11)[2:8]
  one <- function(g, col, label, show_lines) {
    x <- gg_clip_cells(dplyr::filter(gear_bins, gear == g), wcpfc)
    x <- gg_cells(x, 0.1, crs, 1)
    ggplot2::ggplot() +
      ggplot2::geom_tile(data = x, ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2]) +
      gg_linear_fill(gear_ramp(col), 500, paste(label, "apparent fishing hours per 0.1° cell"), order = 1) +
      gg_lines(L, ext, 0.6, wcpfc = TRUE, mon_names = FALSE) +
      ggplot2::guides(colour = if (show_lines) ggplot2::guide_legend(nrow = 1, order = 9, override.aes = list(linewidth = 0.8)) else "none") +
      ggplot2::scale_x_continuous(breaks = c(100, 120, 140, 160, 180, -160, -140)) +
      ggplot2::coord_sf(crs = crs, xlim = ext$x, ylim = ext$y, expand = FALSE) +
      ggplot2::labs(title = label, x = NULL, y = NULL) +
      gg_theme(13) + ggplot2::theme(legend.position = "bottom", legend.box = "vertical", legend.box.just = "left",
                                    legend.justification = "left", legend.key.spacing.x = grid::unit(8, "pt"))
  }
  p <- patchwork::wrap_plots(one("longline", gg_col$ll, "Drifting longline", FALSE),
                             one("purse_seine", gg_col$ps, "Tuna purse seine", TRUE), ncol = 1) +
    patchwork::plot_annotation(title = title, subtitle = subtitle,
                               theme = ggplot2::theme(plot.title = ggplot2::element_text(face = "bold", size = 17),
                                                      plot.subtitle = ggplot2::element_text(size = 13, colour = gg_col$ink2)))
  gg_save(p, path, 9, 15.5, dpi = 180, trim = TRUE)
}

# Per monument unit: fishing tables (closed / open), transit summary and main routes, plus a few numbers
# for the text. One list per unit code, read by the report chapters.
build_unit_tables <- function(mf, tr, unit_areas, codes = c("JO", "JV", "WK", "HB", "PK", "RA", "PM")) {
  stats::setNames(lapply(codes, function(code) {
    ids <- unit_areas$area_id[unit_areas$site_code == code]
    mon <- unit_areas$area_id[unit_areas$site_code == code & unit_areas$layer == "monument"]
    f <- mf[mf$area_id %in% ids, ]
    tm <- tr[tr$area_id %in% mon, ]
    list(
      closed = report_fishing_table(mf, unit_areas, code, "closed"),
      open = report_fishing_table(mf, unit_areas, code, "open"),
      transit = report_transit_summary(tr, unit_areas, code),
      routes = report_transit_routes(tr, unit_areas, code),
      n = list(
        closed_rows = sum(f$area_status == "closed"), closed_vessels = dplyr::n_distinct(f$ssvid[f$area_status == "closed"]),
        closed_hours = sum(f$fishing_hours[f$area_status == "closed"]),
        open_rows = sum(f$area_status == "open"), open_vessels = dplyr::n_distinct(f$ssvid[f$area_status == "open"]),
        open_hours = sum(f$fishing_hours[f$area_status == "open"]),
        transit_hours = sum(tm$hours), transit_moving = sum(tm$hours_moving), transit_vessels = dplyr::n_distinct(tm$ssvid),
        transit_trips = dplyr::n_distinct(tm$trip_id), transit_km = 1.852 * sum(tm$distance_nm)
      )
    )
  }), codes)
}

# Full monument fishing table (all units, open and closed), for the appendix
report_fishing_table_all <- function(mf, unit_areas) {
  out <- lapply(c("closed", "open"), function(st) {
    x <- lapply(c("JO", "JV", "WK", "HB", "PK", "RA", "PM"), function(k) {
      t <- report_fishing_table(mf, unit_areas, k, st)
      if (is.null(t)) return(NULL)
      cbind(Unit = gg_unit_name[[k]], Status = st, t)
    })
    dplyr::bind_rows(x)
  })
  dplyr::bind_rows(out)
}

# ---- Overview section (report 1.1) ----------------------------------------------------

# US fishing hours per 0.1 deg cell in the WCPFC Convention Area, January 2015 - September 2026, one colour ramp per
# fleet (gear), with one inset of the monuments region (Wake to Rose Atoll, and all of Papahānaumokuākea).
# Longline is drawn over purse seine, both with some transparency, as on the fleet map (fig_gg_fleet()).
fig_bq_where_fleet_map <- function(gear_bins, areas_all, wcpfc, high_seas, land, path) {
  crs <- gg_crs(0, -150); dg <- 6378137 * pi / 180
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  ramp <- function(col) grDevices::colorRampPalette(c("#f2f2f2", col, "#101010"))(11)[2:8]
  cells <- function(g) gg_cells(gg_clip_cells(dplyr::filter(gear_bins, gear == g), wcpfc), 0.1, crs)
  ps <- cells("purse_seine"); ll <- cells("longline")
  cs <- gg_cell_size(0.1, crs, pad = 1); a <- 0.8
  main <- list(x = sf::st_bbox(L$wc)[c(1, 3)] + c(-1, 1) * dg, y = sf::st_bbox(L$wc)[c(2, 4)] + c(-1, 1) * dg)
  layers <- function(e, lw = 1) list(
    gg_ocean(L),
    ggplot2::geom_tile(data = ps, ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2], alpha = a),
    gg_linear_fill(ramp(gg_col$ps), 500, "Tuna purse seine, hours per 0.1° cell", order = 2),
    ggnewscale::new_scale_fill(),
    ggplot2::geom_tile(data = ll, ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2], alpha = a),
    gg_linear_fill(ramp(gg_col$ll), 500, "Drifting longline, hours per 0.1° cell", order = 1),
    gg_lines(L, e, lw, nrow = 2, mon_names = TRUE))
  # region inset: the PIHMNM units, Rose Atoll and all of Papahānaumokuākea
  reg <- gg_ext(c(161, -155), c(-19, 33.5), crs)
  asp <- diff(reg$x) / diff(reg$y)
  H <- diff(main$y); gap <- 4 * dg
  hr <- 0.85 * H; wr <- hr * asp; ymid <- mean(main$y)
  r_reg <- list(x = main$x[2] + gap + c(0, wr), y = ymid + c(-1, 1) * hr / 2)
  lab <- function(lon, lat, text, ...) { p <- gg_proj(lon, lat, crs); ggplot2::annotate("text", x = p[1, 1], y = p[1, 2], label = text, ...) }
  box <- function(e, lw = 0.6) ggplot2::annotate("rect", xmin = e$x[1], xmax = e$x[2], ymin = e$y[1], ymax = e$y[2],
                                                 fill = NA, colour = gg_col$ink, linewidth = lw)
  seg <- function(x1, y1, x2, y2) ggplot2::annotate("segment", x = x1, y = y1, xend = x2, yend = y2, colour = gg_col$ink,
                                                    linewidth = 0.6, linetype = "dashed")
  inset <- ggplot2::ggplot() + layers(reg, 1.3) +
    lab(166.6, 15.2, "Wake", size = 3.4, fontface = "bold") + lab(-169.5, 12.2, "Johnston", size = 3.4, fontface = "bold") +
    lab(-160, -5.8, "Jarvis", size = 3.4, fontface = "bold") + lab(-176.5, -4.4, "Howland\n& Baker", size = 3) +
    lab(-162.4, 9.4, "Kingman\n& Palmyra", size = 3) + lab(-168.2, -18.2, "Rose Atoll", size = 3) +
    lab(-172, 32.3, "Papahānaumokuākea", size = 3.4, fontface = "bold") +
    ggplot2::coord_sf(crs = crs, xlim = reg$x, ylim = reg$y, expand = FALSE, datum = NA) +
    ggplot2::theme_void() + ggplot2::theme(legend.position = "none", plot.margin = ggplot2::margin(0, 0, 0, 0),
      panel.border = ggplot2::element_rect(fill = NA, colour = gg_col$ink, linewidth = 0.7),
      panel.background = ggplot2::element_rect(fill = "white", colour = NA))
  # build the grob on a throwaway device (see fig_gg_where_map())
  grDevices::pdf(NULL); inset_g <- ggplot2::ggplotGrob(inset); grDevices::dev.off()
  p <- ggplot2::ggplot() + layers(main) +
    ggplot2::annotate("rect", xmin = main$x[2], xmax = Inf, ymin = -Inf, ymax = Inf, fill = "white") +
    box(main, 0.4) + box(reg) +
    ggplot2::annotation_custom(inset_g, r_reg$x[1], r_reg$x[2], r_reg$y[1], r_reg$y[2]) +
    seg(reg$x[2], reg$y[2], r_reg$x[1], r_reg$y[2]) + seg(reg$x[2], reg$y[1], r_reg$x[1], r_reg$y[1]) +
    ggplot2::scale_x_continuous(breaks = c(120, 140, 160, 180, -160, -140)) +
    ggplot2::coord_sf(crs = crs, xlim = c(main$x[1], r_reg$x[2] + dg), ylim = main$y, expand = FALSE) +
    ggplot2::labs(x = NULL, y = NULL) + gg_theme(11) +
    ggplot2::theme(panel.border = ggplot2::element_blank(), panel.background = ggplot2::element_blank(),
                   legend.box = "horizontal", legend.box.just = "top", legend.spacing.x = grid::unit(18, "pt"))
  gg_save(p, path, 14, 7, dpi = 200)
}

# All monument units in one figure, one row per unit (panel labels A, B, ...): US apparent fishing hours (left) and
# distinct US vessels with fishing (middle) per 0.1 deg cell, and US transit (non-fishing, in trip) hours per cell (right),
# January 2015 - September 2026, both gears. Each measure on one linear scale shared by all rows (hours and vessels: 0 to
# the maximum over all maps; transits: 0 to 100+ h, as they gather in a few corridors). Column headings on top, and one
# horizontal colour bar under each column at the bottom. Boundary lines are described in the caption (no line legend).
# vgrid: the vessel grid download (sql/report_vessel_grid_us.sql); tgrid: transit_grid (sql/report_transit_grid_us.sql)
fig_bq_units_hours_vessels <- function(bins, vgrid, tgrid, areas_all, wcpfc, high_seas, land, codes, path) {
  greens <- c("#e5f5e0", "#c7e9c0", "#a1d99b", "#74c476", "#41ab5d", "#238b45", "#005a32")
  purples <- c("#efe6f5", "#d8c3e6", "#bd9bd3", "#9e72bd", "#7f4ea3", "#5f3184", "#3d1a5c")
  vbins <- list(V = dplyr::transmute(vgrid, lon = lon_bin, lat = lat_bin, h = vessels),
                T = dplyr::summarise(dplyr::rename(tgrid, lon = lon_bin, lat = lat_bin), h = sum(hours), .by = c(lon, lat)))
  d <- lapply(stats::setNames(codes, codes), function(code) {
    crs <- gg_unit_crs(code)
    e <- gg_ext(gg_unit_ext[[code]]$x, gg_unit_ext[[code]]$y, crs)
    list(crs = crs, e = e, L = gg_layers_data(areas_all, wcpfc, high_seas, land, crs),
         hrs = gg_in_ext(gg_per_day_cells(bins, sprintf("Y%d", 2015:2026), 1, code, crs), e),
         ves = gg_in_ext(gg_per_day_cells(vbins, "V", 1, code, crs), e),
         tra = gg_in_ext(gg_per_day_cells(vbins, "T", 1, code, crs), e))
  })
  cap_h <- max(unlist(lapply(d, function(x) x$hrs$v))); cap_v <- max(unlist(lapply(d, function(x) x$ves$v)))
  cols <- list(list(cells = "hrs", pal = gg_blues, cap = cap_h, head = "Apparent fishing hours", unit = "Apparent fishing hours per 0.1° cell"),
               list(cells = "ves", pal = greens, cap = cap_v, head = "Number of vessels", unit = "Vessels per 0.1° cell"),
               list(cells = "tra", pal = purples, cap = 100, head = "Transit hours", unit = "Transit hours per 0.1° cell"))
  centre <- ggplot2::element_text(hjust = 0.5, face = "bold", size = 16, margin = ggplot2::margin(b = 8))
  # maps without legends: the colour bars go in a row of their own, one under each column
  panel <- function(code, k, m) {
    x <- d[[code]]; cl <- cols[[m]]
    p <- gg_unit_map(x[[cl$cells]], x$L, code, x$crs, base = 12, mon_names = FALSE, fill_values = cl$pal,
                     fill_cap = cl$cap, fill_title = cl$head, rings = FALSE) + ggplot2::guides(colour = "none", fill = "none")
    if (k == 1) p <- p + ggplot2::labs(title = cl$head) + ggplot2::theme(plot.title = centre)
    # unit label above the left map of each row
    p + ggplot2::labs(subtitle = if (m == 1) sprintf("%s. %s", LETTERS[k], gg_unit_name[[code]]) else " ") +
      ggplot2::theme(plot.subtitle = ggplot2::element_text(face = "bold", size = 15))
  }
  maps <- unlist(lapply(seq_along(codes), function(k) lapply(1:3, function(m) panel(codes[k], k, m))), recursive = FALSE)
  # a colour bar alone, as wide as the column, centred under it
  bar <- function(cl) {
    ggplot2::ggplot(data.frame(v = c(0, cl$cap)), ggplot2::aes(0, 0, fill = v)) +
      ggplot2::geom_tile(alpha = 0) +
      gg_linear_fill(cl$pal, cl$cap, cl$unit) +
      ggplot2::guides(fill = ggplot2::guide_colourbar(title.position = "top", title.hjust = 0.5, direction = "horizontal",
                                                      barwidth = grid::unit(18, "lines"), barheight = grid::unit(1.1, "lines"))) +
      ggplot2::theme_void(14) +
      ggplot2::theme(legend.position = "inside", legend.position.inside = c(0.5, 0.5),
                     legend.title = ggplot2::element_text(size = 15), legend.text = ggplot2::element_text(size = 13))
  }
  hs <- vapply(d, function(x) diff(x$e$y) / diff(x$e$x), 0)
  p <- patchwork::wrap_plots(c(maps, lapply(cols, bar)), ncol = 3, heights = c(hs, 0.18))
  gg_save(p, path, 15, 4.6 * sum(hs) + 0.5 * length(codes) + 1.8, dpi = 150)
}

# US drifting longline fishing on the high seas east of New Zealand (south of 30 S, appendix A): map of fishing hours
# per 0.1 deg cell (left), hours per calendar month (seasonality, top right) and vessels per year with their share of
# the US longliners fishing in the WCPFC Convention Area that year (bottom right). Jan 2015 - Sep 2026.
# g: effort_grid_us; v: the per vessel x month download (sql/report_nz_longline_vessels_us.sql); fy: q1_data$fleet_year
fig_bq_nz_longline <- function(g, v, fy, areas_all, wcpfc, high_seas, land, path) {
  ext <- list(x = c(-190, -128), y = c(-48, -28))
  crs <- gg_crs(-38, -160); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  e <- gg_ext(ext$x, ext$y, crs)
  m <- dplyr::filter(g, vessel_class == "drifting_longlines") |>
    dplyr::mutate(lon = ifelse(lon_bin > 0, lon_bin - 360, lon_bin)) |>
    dplyr::filter(lon >= ext$x[1] - 0.1, lon <= ext$x[2], lat_bin >= ext$y[1] - 0.1, lat_bin <= ext$y[2]) |>
    dplyr::group_by(lon, lat = lat_bin) |> dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  cells <- gg_in_ext(gg_cells(m, 0.1, crs), e)
  cs <- gg_cell_size(0.1, crs)
  map <- ggplot2::ggplot() + gg_ocean(L) +
    ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2]) +
    gg_linear_fill(grDevices::colorRampPalette(c("#f2f2f2", gg_col$ll, "#101010"))(11)[2:8], max(cells$v),
                   "US drifting longline, apparent fishing hours per 0.1° cell") +
    gg_lines(L, e, 1, wcpfc = TRUE, nrow = 2, mon_names = FALSE) +
    ggplot2::scale_x_continuous(breaks = c(180, -170, -160, -150, -140, -130)) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::labs(title = "Where", x = NULL, y = NULL) + gg_theme(12) +
    ggplot2::theme(legend.position = "bottom", legend.box = "vertical", legend.box.just = "left",
                   panel.background = ggplot2::element_rect(fill = gg_col$ocean), panel.grid = ggplot2::element_blank())
  mo <- dplyr::summarise(dplyr::group_by(v, m = as.integer(format(month, "%m"))), h = sum(fishing_hours), .groups = "drop") |>
    dplyr::right_join(data.frame(m = 1:12), by = "m") |> dplyr::mutate(h = dplyr::coalesce(h, 0))
  p_mo <- ggplot2::ggplot(mo, ggplot2::aes(factor(m, labels = month.abb), h)) +
    ggplot2::geom_col(fill = gg_col$ll, width = 0.75) +
    ggplot2::scale_y_continuous(labels = scales::comma, expand = ggplot2::expansion(c(0, 0.05))) +
    ggplot2::labs(title = "When: apparent fishing hours per calendar month, all years", x = NULL, y = "Hours") +
    gg_theme(12) + gg_bars_theme()
  yr <- dplyr::summarise(dplyr::group_by(v, year = as.integer(format(month, "%Y"))), vessels = dplyr::n_distinct(ssvid),
                         .groups = "drop") |>
    dplyr::left_join(dplyr::transmute(dplyr::filter(fy, gear == "longline"), year, fleet = vessels), by = "year") |>
    dplyr::mutate(lab = sprintf("%.0f%%", 100 * vessels / fleet))
  p_yr <- ggplot2::ggplot(yr, ggplot2::aes(factor(year), vessels)) + gg_year_axis() +
    ggplot2::geom_col(fill = gg_col$ll, width = 0.75) +
    ggplot2::geom_text(ggplot2::aes(label = lab), vjust = -0.4, size = 3.6, colour = gg_col$ink2) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.15))) +
    ggplot2::labs(title = "Who: vessels per year (labels: % of all US longliners that year)",
                  x = NULL, y = "Vessels") +
    gg_theme(12) + gg_bars_theme()
  p <- patchwork::wrap_plots(map, patchwork::wrap_plots(p_mo, p_yr, ncol = 1), nrow = 1, widths = c(1.15, 1))
  gg_save(p, path, 15, 6.5, dpi = 200, note = TRUE)
}

# Summary by zone and gear (SOW component 1c, appendix A), January 2015 - September 2026: apparent fishing hours, their
# share of the gear's hours in the WCPFC Convention Area, vessels (distinct MMSIs with fishing in the zone) and their
# share of the gear's vessels, and transit hours (non-fishing, in trip, no long AIS gap). Each monument is one row (all
# its areas, open periods included). Zones that contain a monument (Hawaiʻi EEZ, American Samoa south-east sector, the
# Howland & Baker and Kingman & Palmyra EEZs) are given without it: a vessel's hours there are its hours in the zone
# minus its hours in the monument, and the vessel counts when that difference is positive.
# e: effort_by_area_us; tr: transits (monuments, per vessel x area x trip); tz: transits_by_zone (per vessel x zone)
build_zone_summary <- function(e, tr, tz) {
  mon <- c(`Johnston Atoll` = "PIHMNM-JO", `Jarvis Island` = "PIHMNM-JV", `Wake Island` = "PIHMNM-WK",
           `Howland & Baker` = "PIHMNM-HB", `Kingman & Palmyra` = "PIHMNM-PK", `Rose Atoll` = "RAMNM-RA",
           `Papahānaumokuākea` = "PMNM-PM")
  unit <- function(x) sub("-(core|expansion)$", "", x)
  # hours per gear, vessel and area (monument areas of a unit summed into the unit)
  fish <- dplyr::filter(e, fishing_hours > 0) |>
    dplyr::mutate(gear = gear_group(vessel_class), area = ifelse(layer == "monument", unit(area_id), area_id)) |>
    dplyr::summarise(h = sum(fishing_hours), .by = c(gear, ssvid, area))
  trans <- dplyr::bind_rows(
    dplyr::filter(tr, grepl("-(core|expansion)$", area_id)) |> dplyr::mutate(area = unit(area_id)),
    dplyr::mutate(tz, area = area_id)) |>
    dplyr::mutate(gear = gear_group(vessel_class)) |>
    dplyr::summarise(h = sum(hours), .by = c(gear, ssvid, area))
  # other EEZs are not a zone polygon: WCPFC minus US EEZs minus high seas per vessel, as in sql/pihcmnm_effort_by_area.sql
  other <- dplyr::filter(trans, area %in% c("WCPFC", "REGION-US", "REGION-HS")) |>
    dplyr::summarise(h = sum(h[area == "WCPFC"]) - sum(h[area != "WCPFC"]), .by = c(gear, ssvid)) |>
    dplyr::mutate(area = "REGION-OTHER")
  trans <- dplyr::bind_rows(trans, other)
  zone <- function(d, ids, minus = NULL) {
    x <- dplyr::summarise(dplyr::filter(d, area %in% ids), h = sum(h), .by = c(gear, ssvid))
    if (!is.null(minus)) {
      m <- dplyr::summarise(dplyr::filter(d, area %in% minus), m = sum(h), .by = c(gear, ssvid))
      x <- dplyr::left_join(x, m, by = c("gear", "ssvid")) |> dplyr::mutate(h = h - dplyr::coalesce(m, 0)) |> dplyr::select(-m)
    }
    dplyr::summarise(dplyr::filter(x, h > 1e-6), hours = sum(h), vessels = dplyr::n_distinct(ssvid), .by = gear)
  }
  zones <- c(as.list(stats::setNames(lapply(mon, function(k) list(k)), names(mon))), list(
    `Howland & Baker EEZ, 50-200 nm` = list("EEZ-HB", "PIHMNM-HB"),
    `Kingman & Palmyra EEZ, 50-200 nm` = list("EEZ-PK", "PIHMNM-PK"),
    `American Samoa EEZ, north sector` = list("AS-N"),
    `American Samoa EEZ, central sector` = list("AS-C"),
    `American Samoa EEZ, south-east sector (without Rose Atoll)` = list("AS-SE", "RAMNM-RA"),
    `Hawaiʻi EEZ (without Papahānaumokuākea)` = list("EEZ-HI", "PMNM-PM"),
    `Other EEZs` = list("REGION-OTHER"), `High seas` = list("REGION-HS"), `WCPFC Convention Area` = list("WCPFC")))
  rows <- dplyr::bind_rows(lapply(names(zones), function(k) {
    z <- zones[[k]]
    dplyr::full_join(zone(fish, z[[1]], if (length(z) > 1) z[[2]]),
                     dplyr::select(zone(trans, z[[1]], if (length(z) > 1) z[[2]]), gear, transit_hours = hours), by = "gear") |>
      dplyr::mutate(zone = k)
  }))
  tot <- dplyr::filter(rows, zone == "WCPFC Convention Area") |> dplyr::select(gear, th = hours, tv = vessels)
  # every zone for both gears, also with no fishing or no transit
  expand.grid(zone = names(zones), gear = c("longline", "purse_seine"), stringsAsFactors = FALSE) |>
    dplyr::left_join(rows, by = c("zone", "gear")) |>
    dplyr::left_join(tot, by = "gear") |>
    dplyr::mutate(dplyr::across(c(hours, transit_hours), ~ dplyr::coalesce(.x, 0)), vessels = dplyr::coalesce(vessels, 0L),
                  pct_hours = 100 * hours / th, pct_vessels = 100 * vessels / tv,
                  zone = factor(zone, levels = names(zones))) |>
    dplyr::arrange(gear, zone) |>
    dplyr::select(gear, zone, hours, pct_hours, vessels, pct_vessels, transit_hours)
}

# US fishing during the 2025 reopening (Apr 25 - Aug 8, both gears), hours per 0.1 deg cell on a linear scale (0 to 25+):
# the monuments region, with the same extent as the inset of the fleet map (fig_bq_where_fleet_map()), and zooms on
# Johnston Atoll and Jarvis Island (boxes on the region map). bins: grid_bins (W2025 = the reopening dates of 2025).
fig_bq_reopening_map <- function(bins, areas_all, wcpfc, high_seas, land, path) {
  crs <- gg_crs(0, -150); dg <- 6378137 * pi / 180
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  cells <- gg_cells(gg_clip_cells(sum_bins(bins, "W2025"), wcpfc), 0.1, crs)
  cs <- gg_cell_size(0.1, crs)
  reg <- gg_ext(c(161, -155), c(-19, 33.5), crs)
  jo <- gg_ext(c(-176.5, -162.5), c(10.5, 23), crs); jv <- gg_ext(c(-165, -155), c(-5, 4), crs)
  lab <- function(lon, lat, text, ...) { p <- gg_proj(lon, lat, crs); ggplot2::annotate("text", x = p[1, 1], y = p[1, 2], label = text, ...) }
  box <- function(e, lw = 0.6) ggplot2::annotate("rect", xmin = e$x[1], xmax = e$x[2], ymin = e$y[1], ymax = e$y[2],
                                                 fill = NA, colour = gg_col$ink, linewidth = lw)
  seg <- function(x1, y1, x2, y2) ggplot2::annotate("segment", x = x1, y = y1, xend = x2, yend = y2, colour = gg_col$ink,
                                                    linewidth = 0.6, linetype = "dashed")
  layers <- function(e, lw = 1) list(
    gg_ocean(L),
    ggplot2::geom_tile(data = gg_in_ext(cells, e), ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2]),
    gg_linear_fill(gg_blues, 25, "US apparent fishing hours per 0.1° cell, Apr 25 - Aug 8, 2025"),
    gg_lines(L, e, lw, nrow = 2, wcpfc = FALSE, mon_names = FALSE))
  # zoom maps as grobs on the same canvas, so dashed lines can join them to their boxes on the region map
  inset <- function(e, extra) {
    p <- ggplot2::ggplot() + layers(e, 1.3) + extra +
      ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE, datum = NA) +
      ggplot2::theme_void() + ggplot2::theme(legend.position = "none", plot.margin = ggplot2::margin(0, 0, 0, 0),
        panel.border = ggplot2::element_rect(fill = NA, colour = gg_col$ink, linewidth = 0.7),
        panel.background = ggplot2::element_rect(fill = gg_col$ocean, colour = NA))
    # build the grob on a throwaway device (see fig_gg_where_map())
    grDevices::pdf(NULL); on.exit(grDevices::dev.off(), add = TRUE)
    ggplot2::ggplotGrob(p)
  }
  # layout: the zooms in one column right of the region map, Johnston over Jarvis, centred on its height
  asp <- function(e) diff(e$x) / diff(e$y)
  H <- diff(reg$y); gap <- 4 * dg; hz <- (H - 3 * gap) / 2; wcol <- hz * max(asp(jo), asp(jv)); ymid <- mean(reg$y)
  c0 <- reg$x[2] + 3 * gap
  r_jo <- list(x = c0 + (wcol - hz * asp(jo)) / 2 + c(0, hz * asp(jo)), y = ymid + gap / 2 + c(0, hz))
  r_jv <- list(x = c0 + (wcol - hz * asp(jv)) / 2 + c(0, hz * asp(jv)), y = ymid - gap / 2 - c(hz, 0))
  p <- ggplot2::ggplot() + layers(reg) +
    ggplot2::annotate("rect", xmin = reg$x[2], xmax = Inf, ymin = -Inf, ymax = Inf, fill = "white") +
    box(reg, 0.5) + box(jo) + box(jv) +
    lab(166.6, 15.2, "Wake", size = 3.6, fontface = "bold") +
    lab(-169.5, 9.6, "Johnston", size = 3.6, fontface = "bold") + lab(-160, -5.8, "Jarvis", size = 3.6, fontface = "bold") +
    lab(-176.5, -4.4, "Howland\n& Baker", size = 3.2) + lab(-162.4, 9.4, "Kingman\n& Palmyra", size = 3.2) +
    lab(-168.2, -18.2, "Rose Atoll", size = 3.2) + lab(-172, 32.3, "Papahānaumokuākea", size = 3.6, fontface = "bold") +
    ggplot2::annotation_custom(inset(jo, lab(-174, 11.2, "Johnston", size = 3.8, fontface = "bold")),
                               r_jo$x[1], r_jo$x[2], r_jo$y[1], r_jo$y[2]) +
    ggplot2::annotation_custom(inset(jv, lab(-160, 3.4, "Jarvis", size = 3.8, fontface = "bold")),
                               r_jv$x[1], r_jv$x[2], r_jv$y[1], r_jv$y[2]) +
    seg(jo$x[2], jo$y[2], r_jo$x[1], r_jo$y[2]) + seg(jo$x[2], jo$y[1], r_jo$x[1], r_jo$y[1]) +
    seg(jv$x[2], jv$y[2], r_jv$x[1], r_jv$y[2]) + seg(jv$x[2], jv$y[1], r_jv$x[1], r_jv$y[1]) +
    ggplot2::coord_sf(crs = crs, xlim = c(reg$x[1], c0 + wcol + dg), ylim = reg$y, expand = FALSE, datum = NA) +
    ggplot2::labs(x = NULL, y = NULL) + gg_theme(12) +
    ggplot2::theme(panel.border = ggplot2::element_blank(), panel.background = ggplot2::element_blank(),
                   panel.grid = ggplot2::element_blank(), legend.position = "bottom", legend.box = "horizontal")
  gg_save(p, path, 12, 8.2, dpi = 200)
}

# ---- Papahānaumokuākea and the Hawaiʻi longline fleet (report 1.3, SOW question 4) --------

# The Hawaiʻi longline fleet, as a proxy for the Hawaii Longline Association, defined by its trips: the fishing of US
# drifting longliners on trips that start and end at a Hawaiʻi port (anchorages in the main Hawaiian Islands: Honolulu,
# Barbers Point, Hilo, Kahului, Lahaina, ...), January 2015 - September 2026.
# te: fishing hours by trip and area of the Hawaiʻi trips, with each trip's duration and distance
# (sql/report_hi_ll_trip_effort_us.sql); ports: all US longline trips by vessel and port pair
# (sql/report_ll_trip_ports_us.sql). Periods and years are those of the trip's departure.
# Returns:
# - zones: fishing hours and vessels by zone and period (before the expansion, trips leaving Jan 2015 - Aug 2016;
#   after, Sep 2016 - Sep 2026), with shares of the fleet's hours and vessels. The Hawaiʻi EEZ is given without the
#   monument and the rings.
# - years: per year, the fleet's hours and vessels, those inside the monument (2006 monument and 2016 expansion) and
#   inside or within 50 km of it.
# - trips: per year of departure, Hawaiʻi trips with fishing, their median duration (days) and distance (km), and the
#   trips with fishing in the 2016 expansion.
build_pmnm_fleet <- function(te, ports) {
  x <- dplyr::mutate(te, period = ifelse(departure_time < as.POSIXct("2016-09-01", tz = "UTC"), "before", "after"),
                     year = as.integer(format(departure_time, "%Y"))) |>
    dplyr::filter(year >= 2015)
  mon <- c("PMNM-PM-core", "PMNM-PM-expansion"); rings <- paste0("PMNM-PM-buf", c(10, 25, 50))
  region <- x$layer == "region"
  # hours per vessel in a zone, optionally minus its hours in other zones (Hawaiʻi EEZ without the monument and rings)
  zone <- function(label, ids, minus = NULL) {
    v <- dplyr::summarise(dplyr::filter(x, area_id %in% ids), h = sum(fishing_hours), .by = c(period, ssvid))
    if (!is.null(minus)) v <- dplyr::left_join(v, dplyr::summarise(dplyr::filter(x, area_id %in% minus), m = sum(fishing_hours),
                                                                     .by = c(period, ssvid)), by = c("period", "ssvid")) |>
      dplyr::mutate(h = h - dplyr::coalesce(m, 0))
    dplyr::summarise(dplyr::filter(v, h > 1e-6), hours = sum(h), vessels = dplyr::n_distinct(ssvid), .by = period) |>
      dplyr::mutate(zone = label)
  }
  zones <- dplyr::bind_rows(
    zone("Papahānaumokuākea (2006 monument and 2016 expansion)", mon),
    zone("0-10 km ring", rings[1]), zone("10-25 km ring", rings[2]), zone("25-50 km ring", rings[3]),
    zone("Inside or within 50 km of the monument", c(mon, rings)),
    zone("Rest of the Hawaiʻi EEZ", "EEZ-HI", c(mon, rings)),
    zone("High seas", "REGION-HS"), zone("Other EEZs", "REGION-OTHER"),
    zone("WCPFC Convention Area", c("REGION-US", "REGION-HS", "REGION-OTHER")))
  tot <- dplyr::filter(zones, zone == "WCPFC Convention Area") |> dplyr::select(period, th = hours, tv = vessels)
  zones <- dplyr::left_join(zones, tot, by = "period") |>
    dplyr::mutate(pct_hours = 100 * hours / th, pct_vessels = 100 * vessels / tv) |> dplyr::select(-th, -tv)
  years <- dplyr::summarise(x,
    fleet_hours = sum(fishing_hours[layer == "region"]), fleet_vessels = dplyr::n_distinct(ssvid[layer == "region"]),
    in_hours = sum(fishing_hours[area_id %in% mon]), in_vessels = dplyr::n_distinct(ssvid[area_id %in% mon]),
    near_hours = sum(fishing_hours[area_id %in% c(mon, rings)]),
    near_vessels = dplyr::n_distinct(ssvid[area_id %in% c(mon, rings)]), .by = year) |>
    dplyr::arrange(year)
  # one row per trip (every trip here has fishing: rows are kept only with fishing hours)
  tr <- dplyr::summarise(x, year = dplyr::first(year), ssvid = dplyr::first(ssvid), duration_hours = dplyr::first(duration_hours),
                         distance_km = dplyr::first(distance_km), in_expansion = any(area_id == "PMNM-PM-expansion"),
                         .by = trip_id) |>
    dplyr::summarise(trips = dplyr::n(), vessels = dplyr::n_distinct(ssvid), median_days = stats::median(duration_hours) / 24,
                     median_km = stats::median(distance_km, na.rm = TRUE), trips_in_expansion = sum(in_expansion), .by = year) |>
    dplyr::arrange(year)
  ports$fishing_hours[is.na(ports$fishing_hours)] <- 0
  hi <- ports$departure_hawaii %in% TRUE & ports$arrival_hawaii %in% TRUE
  list(zones = zones, years = years, trips = tr, n_fleet = dplyr::n_distinct(x$ssvid[region]),
       fleet_share_ll_hours = 100 * sum(ports$fishing_hours[hi]) / sum(ports$fishing_hours))
}

# The Hawaiʻi longline fleet and its ports (appendix of report 1.3), from all US longline trips by vessel and port
# pair (sql/report_ll_trip_ports_us.sql). Only trips with apparent fishing (inside the WCPFC Convention Area) count.
# Hawaiʻi trips start and end at a Hawaiʻi port. Returns the vessels with at least one Hawaiʻi trip (the fleet), the
# share of their trips and fishing hours on Hawaiʻi trips (pooled and per vessel), their other trips, and the US
# longliners with no Hawaiʻi trip.
build_hawaii_fleet <- function(ports) {
  d <- dplyr::mutate(ports, fishing_hours = dplyr::coalesce(fishing_hours, 0), trips = trips_fishing,
                     hi = departure_hawaii %in% TRUE & arrival_hawaii %in% TRUE,
                     hi_end = departure_hawaii %in% TRUE | arrival_hawaii %in% TRUE,
                     pago = departure_port %in% "PAGO PAGO HARBOR" | arrival_port %in% "PAGO PAGO HARBOR") |>
    dplyr::filter(trips > 0)
  v <- dplyr::summarise(d, hi_trips = sum(trips[hi]), n_trips = sum(trips), hi_hours = sum(fishing_hours[hi]),
                        hours = sum(fishing_hours), pago_trips = sum(trips[pago]), .by = ssvid) |>
    dplyr::mutate(hi_share = hi_trips / n_trips, hi_hours_share = hi_hours / hours)
  h <- dplyr::filter(v, hi_trips > 0); o <- dplyr::filter(v, hi_trips == 0)
  oh <- dplyr::filter(d, ssvid %in% h$ssvid, !hi)
  mixed <- h$hi_share < 1
  list(n_all = nrow(v), trips_all = sum(v$n_trips), hours_all = sum(v$hours),
       n = nrow(h), trips = sum(h$n_trips), hi_trips = sum(h$hi_trips), hi_hours = sum(h$hi_hours), hours = sum(h$hours),
       n_only_hi = sum(!mixed), mean_share_mixed = mean(h$hi_share[mixed]), mean_hours_share_mixed = mean(h$hi_hours_share[mixed]),
       least = h[which.min(h$hi_share), c("hi_trips", "n_trips", "hi_share", "hi_hours_share")],
       other_trips = sum(oh$trips), other_trips_hi_end = sum(oh$trips[oh$hi_end]), other_trips_pago = sum(oh$trips[oh$pago]),
       n_other = nrow(o), n_other_pago_only = sum(o$pago_trips == o$n_trips), n_other_some_pago = sum(o$pago_trips > 0 & o$pago_trips < o$n_trips),
       other_hours = sum(o$hours))
}


# Papahānaumokuākea in the format of the Johnston figure of the public comment (report 1.3): US longline apparent
# fishing hours per month inside the 2016 expansion (top, one blue, shaded: before the proclamation of Aug 26, 2016),
# and all US apparent fishing per day per 0.1 deg cell before the expansion (Jan 2015 - Aug 2016, left) and after it
# (Sep 2016 - Sep 2026, right), one blue on a linear scale, with only the monument boundaries.
# pm_hours: hours_pm (monthly hours by area); g: effort_grid_us
fig_bq_pmnm_band <- function(pm_hours, g, areas_all, wcpfc, high_seas, land, path, cont_max = 0.1) {
  code <- "PM"; crs <- gg_unit_crs(code); L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  split <- as.Date("2016-09-01")
  bins <- lapply(list(B = g$month < split, A = g$month >= split), function(k)
    dplyr::summarise(dplyr::rename(g[k, ], lon = lon_bin, lat = lat_bin), h = sum(fishing_hours), .by = c(lon, lat)))
  cl <- c("Jan 2015 - Aug 2016 (before the expansion)", "Sep 2016 - Sep 2026 (closed)")
  cells <- dplyr::bind_rows(
    dplyr::mutate(gg_per_day_cells(bins, "B", as.numeric(split - as.Date("2015-01-01")), code, crs), period = cl[1]),
    dplyr::mutate(gg_per_day_cells(bins, "A", as.numeric(as.Date("2026-10-01") - split), code, crs), period = cl[2]))
  cells$period <- factor(cells$period, levels = cl)
  map <- gg_unit_map(cells, L, code, crs, facet = TRUE, line_nrow = 1, base = 15, box = "horizontal", mon_names = FALSE,
                     fill_cap = cont_max, fill_mult = 1000, fill_title_position = "left", monuments_only = TRUE,
                     fill_title = "US apparent fishing, hours per day per 0.1° cell, ×10⁻³") +
    ggplot2::guides(colour = "none",
                    fill = ggplot2::guide_colourbar(title.position = "left", title.vjust = 0.9, direction = "horizontal",
                                                    barwidth = grid::unit(12, "lines"), barheight = grid::unit(0.8, "lines"),
                                                    theme = ggplot2::theme(legend.frame = ggplot2::element_rect(colour = "black", linewidth = 0.4),
                                                                           legend.ticks = ggplot2::element_line(colour = "black", linewidth = 0.4)))) +
    ggplot2::theme(legend.location = "panel", legend.justification.bottom = "center",
                   legend.title = ggplot2::element_text(size = 13, margin = ggplot2::margin(r = 10)),
                   legend.text = ggplot2::element_text(size = 11, margin = ggplot2::margin(t = 6)))
  m <- dplyr::filter(pm_hours, period_type == "year", area_id == "PMNM-PM-expansion") |>
    dplyr::mutate(date = as.Date(paste0(time_range, "-01"))) |>
    dplyr::summarise(hours = sum(fishing_hours), .by = date)
  bars <- ggplot2::ggplot(m, ggplot2::aes(date + 14, hours)) +
    ggplot2::annotate("rect", xmin = as.Date("2015-01-01"), xmax = split, ymin = -Inf, ymax = Inf, fill = gg_col$shade) +
    ggplot2::geom_col(width = 26, fill = gg_blues[4]) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(c(0, 0.1)), labels = scales::label_comma()) +
    ggplot2::labs(x = NULL, y = "Apparent fishing hours", caption = gg_2015_note) + gg_theme(15) + gg_bars_theme() +
    gg_month_axis() +
    ggplot2::theme(axis.title.y = ggplot2::element_text(size = 11),
                   plot.caption = ggplot2::element_text(size = 10, colour = gg_col$ink2, hjust = 0), plot.caption.position = "plot")
  # size the figure so the two map panels span the same width as the monthly chart
  e <- gg_ext(gg_unit_ext[[code]]$x, gg_unit_ext[[code]]$y, crs)
  W <- 12; panel_w <- (W - 0.9) / 2; map_h <- panel_w / (diff(e$x) / diff(e$y)); bars_h <- 2.3
  p <- patchwork::wrap_plots(bars, map, ncol = 1, heights = c(bars_h, map_h))
  gg_save(p, path, W, bars_h + map_h + 3.1)
}
