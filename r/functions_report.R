# Helpers for the BigQuery report (pipeline 02, _targets_02_report.R).
#
# The report replicates the gfwr preliminary analysis (slides/gfwr_preliminary_analysis.md) with the
# BigQuery data, as a benchmark. To keep the figures identical, the BigQuery tables are reshaped into
# the same objects the preliminary figure functions read (hours_by_area, vessels, q1_data, grid bins,
# red cells, gear bins), and those functions (r/functions_figures_gg.R, r/functions_figures_q1.R) are
# reused unchanged. Only two figures needed their own version here: the Papahanaumokuakea map (it read
# the preliminary 0.01 deg cache) and the daily chart of the reopened band (it read daily API reports).
# This file is NOT sourced by pipeline 00, so nothing here affects the preliminary pipeline.

# ---- Downloads ----------------------------------------------------------------------

# Last-modified time of a BigQuery table (free metadata call). Downloads depend on it, so they run
# again when pipeline 01 rebuilds the table.
bq_table_modified <- function(bq_project, bq_dataset, table) {
  bigrquery::bq_table_meta(bigrquery::bq_table(bq_project, bq_dataset, table))$lastModifiedTime
}

# Runs `sql` (its dry-run estimate is logged first) and writes the result to a CSV, gzipped when the
# path ends in .gz. Returns the path (for format = "file" targets).
download_bq_query_to_csv <- function(sql, path, billing_project) {
  bq_dry_run_check(sql, billing_project, max_gb = Inf)
  tb <- bigrquery::bq_project_query(billing_project, sql)
  d <- bigrquery::bq_table_download(tb, n_max = Inf, bigint = "numeric", quiet = TRUE)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(d, path)
  path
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
  bc <- gg_cells(post, 0.1, crs, n_post); bc$k <- gg_cut(bc$v, gg_int_br, gg_int_labs)
  rc <- gg_cells(pre, 0.1, crs, n_pre); rc$k <- gg_cut(rc$v, gg_int_br, gg_int_labs)
  reds7 <- c("#fbd5d0", "#f5aaa1", "#ec8073", "#de5a4f", "#c0392b", "#952418", "#5e140c")
  rs <- gg_cell_size(0.1, crs); units <- "hours per day\nper 0.1° cell, ×10⁻³"
  p <- gg_unit_map(bc, L, "PM", crs, fill_nrow = 7, line_nrow = 4) +
    ggplot2::labs(title = "Papahānaumokuākea: before and after the 2016 expansion") +
    ggplot2::guides(fill = ggplot2::guide_legend(title = paste0("All US fishing,\nSep 2016 - Sep 2026,\n", units), ncol = 1,
                                                 title.position = "top", order = 1)) +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = rc, ggplot2::aes(x, y, fill = k), width = rs[1], height = rs[2]) +
    ggplot2::scale_fill_manual(values = stats::setNames(reds7, gg_int_labs), drop = TRUE,
      name = paste0("Inside the 2016 expansion\nbefore the proclamation,\nJan 2015 - Aug 2016,\n", units),
      guide = ggplot2::guide_legend(ncol = 1, title.position = "top", order = 2)) +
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
    ggplot2::labs(title = "US fishing hours per day inside the band", subtitle = "Shaded: reopening, Apr 25 - Aug 8, 2025",
                  x = NULL, y = NULL) +
    gg_theme(19) + ggplot2::theme(panel.grid.minor = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                                  plot.title.position = "plot", axis.ticks.length.x = grid::unit(0, "pt"),
                                  axis.minor.ticks.length.x = grid::unit(6, "pt"),
                                  legend.position = "inside", legend.position.inside = c(0.98, 0.96), legend.justification = c(1, 1),
                                  legend.direction = "horizontal", legend.background = ggplot2::element_blank(),
                                  legend.key.size = grid::unit(14, "pt"), legend.text = ggplot2::element_text(size = 15))
  gg_save(p, path, 6.4, 3.45)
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
  band_w_h = "Band, 2025 window: fishing hours", band_w_v = "Band, 2025 window: US vessels",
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
    `Longline fishing hours` = sapply(yrs, function(y) pick(ll, y, "fishing_hours")),
    `Tuna purse seiners` = sapply(yrs, function(y) pick(ps, y, "vessels")),
    `Purse seine fishing hours` = sapply(yrs, function(y) pick(ps, y, "fishing_hours")),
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
