# Functions for pipeline 03 (_targets_03_public_comment.R): analyses for the public comment.

# Readers ----

read_hi_ll_trips_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(ssvid = "c", trip_id = "c", vessel_id = "c",
                                                                       departure_anchorage_id = "c",
                                                                       arrival_anchorage_id = "c"))
}

read_ll_grid_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(month = "D", lon1 = "i", lat1 = "i",
                                                                       flag_group = "c", .default = "d"))
}

# Vessel names (AIS ship names) of the trips with fishing inside the monuments, from the report download
# (data/bq_gfw_analysis/monument_fishing_us.csv, pipeline 02), by trip_id
read_trip_vessel_names <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(.default = "c")) |>
    dplyr::filter(!is.na(trip_id)) |>
    dplyr::distinct(trip_id, shipname)
}

# Hawaii longline trips ----

# Trips used and comparison groups (Honolulu dates):
# - kept: trips with positions, fully inside the analysis period, not overlapping another trip of the same
#   MMSI, and at least `min_days` long (shorter Honolulu to Honolulu "trips" are moves within the port)
# - group A: the 2025 reopening trips that fished in the Johnston band while it was open
# - group B: the other trips overlapping the reopening dates in 2025
# - group C: trips overlapping the same dates (month-day) in 2016-2024
# - reliable = distance and fishing are well measured: coverage >= `min_coverage` (share of the trip's time
#   with positions in our AIS table) and at most `max_edge_share` of the trip in stretches with both ends near
#   the eastern WCPFC boundary (likely outside WCPFC, east of 150W, where our AIS table has no positions).
#   Duration (port times) is complete for every trip.
prepare_hi_ll_trips <- function(raw, reopening_dates, min_days = 2, min_coverage = 0.5, max_edge_share = 0.1) {
  r0 <- format(as.Date(reopening_dates[1]), "%m-%d")
  r1 <- format(as.Date(reopening_dates[2]), "%m-%d")
  reopening_year <- as.integer(format(as.Date(reopening_dates[1]), "%Y"))
  raw |>
    dplyr::filter(pings > 0, complete_in_period, overlapping_trips == 0, duration_hours >= min_days * 24) |>
    dplyr::mutate(
      days = duration_hours / 24,
      dep = as.Date(departure_time, tz = "Pacific/Honolulu"),
      arr = as.Date(arrival_time, tz = "Pacific/Honolulu"),
      year = as.integer(format(dep, "%Y")),
      win_start = as.Date(paste0(year, "-", r0)),
      win_end = as.Date(paste0(year, "-", r1)),
      in_window = dep <= win_end & arr >= win_start,
      reopening_band = dplyr::coalesce(fishing_hours_jo_band_open, 0) > 0,
      group = dplyr::case_when(
        reopening_band ~ "A",
        in_window & year == reopening_year ~ "B",
        in_window & year >= 2016 & year < reopening_year ~ "C",
        TRUE ~ NA_character_
      ),
      edge_share = edge_bridged_hours / duration_hours,
      reliable = coverage >= min_coverage & edge_share <= max_edge_share,
      km_per_day = distance_km / days
    )
}

pc_group_labels <- c(
  A = "2025 reopening trips that fished in the Johnston band",
  B = "Other trips during the 2025 reopening dates",
  C = "Trips during the same dates in 2016-2024"
)
pc_group_fill <- c(A = "#c0392b", B = "grey65", C = "#5d8aa8")

pc_theme <- function(base_size = 11) {
  ggplot2::theme_minimal(base_size = base_size) +
    ggplot2::theme(plot.title.position = "plot", strip.text = ggplot2::element_text(face = "bold"),
                   panel.grid.minor = ggplot2::element_blank())
}

# Document version of the trip boxplots (pc_fig): all panels in one row, the legend in one row with short labels,
# text sized for the page
pc_boxplot_doc <- function(p, values, short, scales = "free_y") {
  # short panel names (the caption says which trips each panel uses), no trip counts under the boxes
  short_panel <- c(`Trip duration (days)` = "Duration (days)", `Distance travelled (km)` = "Distance (km)",
                   `Farthest from Honolulu (km)` = "Farthest (km)", `Fishing hours per trip` = "Fishing hours",
                   `Share of fishing in the band (%)` = "In the band (%)",
                   `Share of the trip's fishing in the band (%)` = "In the band (%)")
  lab <- function(x) { k <- sub("\n.*$", "", x); ifelse(k %in% names(short_panel), short_panel[k], x) }
  p$layers <- Filter(function(l) !inherits(l$geom, "GeomText"), p$layers)
  p + ggplot2::facet_wrap(~ panel, scales = scales, nrow = 1, labeller = ggplot2::as_labeller(lab)) +
    ggplot2::scale_fill_manual(values = values, labels = short, name = NULL) +
    ggplot2::guides(fill = ggplot2::guide_legend(nrow = 1)) +
    pc_theme(10) +
    ggplot2::theme(axis.text.x = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                   legend.position = "bottom", legend.justification = "center",
                   strip.text = ggplot2::element_text(face = "bold", size = 9),
                   axis.text.y = ggplot2::element_text(size = 9), legend.text = ggplot2::element_text(size = 9.5),
                   legend.key.size = grid::unit(10, "pt"), legend.key.spacing.x = grid::unit(3, "pt"),
                   legend.margin = ggplot2::margin(0, 0, 0, 0))
}

# Box statistics computed here (whiskers at the 5th and 95th percentiles), so that a few extreme trips do not
# stretch the axes: geom_boxplot(stat = "identity")
pc_box_stats <- function(long, ...) {
  long |>
    dplyr::group_by(...) |>
    dplyr::summarise(n = dplyr::n(), ymin = stats::quantile(v, 0.05), lower = stats::quantile(v, 0.25),
                     middle = stats::median(v), upper = stats::quantile(v, 0.75), ymax = stats::quantile(v, 0.95),
                     .groups = "drop")
}

# Boxplots of the three groups: duration (all trips), distance, farthest point from Honolulu and fishing
# hours (well-measured trips only). Group A drawn as points too. n per box under each box.
fig_pc_johnston_trips_boxplots <- function(d, path) {
  g <- dplyr::filter(d, !is.na(group))
  long <- dplyr::bind_rows(
    dplyr::transmute(g, group, panel = "Trip duration (days)\nall trips", v = days),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Distance travelled (km)\nwell-measured trips", v = distance_km),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Farthest from Honolulu (km)\nwell-measured trips", v = max_km_from_departure),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Fishing hours per trip\nwell-measured trips", v = fishing_hours)
  ) |>
    dplyr::mutate(panel = factor(panel, levels = unique(panel)), group = factor(group, levels = c("A", "B", "C")))
  st <- pc_box_stats(long, panel, group)
  set.seed(1)
  p <- ggplot2::ggplot(st, ggplot2::aes(group, fill = group)) +
    ggplot2::geom_boxplot(ggplot2::aes(ymin = ymin, lower = lower, middle = middle, upper = upper, ymax = ymax),
                          stat = "identity", width = 0.6, alpha = 0.8) +
    ggplot2::geom_jitter(data = dplyr::filter(long, group == "A"), ggplot2::aes(group, v), width = 0.12, height = 0,
                         size = 1.3, colour = "grey15", inherit.aes = FALSE) +
    ggplot2::geom_text(ggplot2::aes(group, 0, label = paste0("n = ", scales::comma(n))), vjust = 1.6, size = 3,
                       colour = "grey30") +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(mult = c(0.12, 0.05))) +
    ggplot2::scale_fill_manual(values = pc_group_fill, labels = pc_group_labels, name = NULL) +
    ggplot2::expand_limits(y = 0) +
    ggplot2::facet_wrap(~ panel, scales = "free_y", nrow = 1) +
    ggplot2::labs(x = NULL, y = NULL,
                  title = "Hawaii longline trips during the 2025 reopening vs other trips",
                  subtitle = paste("US drifting longliners, Honolulu to Honolulu, trips of 2 days or more (BigQuery, GFW AIS). Same dates = trips overlapping Apr 25 - Aug 8.",
                                   "Boxes: median and 25th-75th percentiles, whiskers: 5th-95th percentiles. Points: the reopening trips.",
                                   "Well-measured = AIS positions for at least half of the trip and no long stretch east of 150W (outside the WCPFC area, not in the AIS data).",
                                   sep = "\n")) +
    pc_theme() +
    ggplot2::theme(axis.text.x = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                   legend.position = "bottom")
  # document version: one row of panels and a one-row legend, drawn at the printed size
  if (!gg_titles()) p <- pc_boxplot_doc(p, pc_group_fill, c(A = "Reopening trips in the Johnston band",
                                                           B = "Other 2025 trips, same dates", C = "Same dates, 2016-2024"))
  gg_save(p, path, if (gg_titles()) 12 else 6.5, if (gg_titles()) 5.5 else 2.9, dpi = 150)
}

# Same boxplots with group A split into two waves: trips that left Honolulu before the reopening start (the
# opening burst, 8 trips, Apr 8-24) and trips that left after it (11 trips). Points for both waves.
# reopening_vessels_only = TRUE: groups B and C keep only the trips of the vessels that fished in the Johnston
# band during the reopening (their other 2025 trips and their 2016-2024 trips on the same dates).
# add_outside_window = TRUE: two more groups, D = 2025 trips that do not overlap the reopening dates, E = 2016-2024
# trips that do not overlap the same dates (month-day).
fig_pc_johnston_trips_boxplots_waves <- function(d, reopening_dates, path, reopening_vessels_only = FALSE,
                                                 add_outside_window = FALSE) {
  r0 <- as.Date(reopening_dates[1])
  reopening_year <- as.integer(format(r0, "%Y"))
  g <- d |>
    dplyr::mutate(group = dplyr::case_when(
      group == "A" & dep < r0 ~ "A1",
      group == "A" ~ "A2",
      !is.na(group) ~ group,
      add_outside_window & !in_window & year == reopening_year ~ "D",
      add_outside_window & !in_window & year >= 2016 & year < reopening_year ~ "E",
      TRUE ~ NA_character_
    )) |>
    dplyr::filter(!is.na(group))
  if (reopening_vessels_only) {
    reopening_ssvids <- unique(g$ssvid[g$group %in% c("A1", "A2")])
    g <- dplyr::filter(g, ssvid %in% reopening_ssvids)
  }
  n_a1 <- sum(g$group == "A1")
  n_a2 <- sum(g$group == "A2")
  labels <- c(
    A1 = sprintf("Reopening trips, first wave (left Honolulu before %s, %d trips)", format(r0, "%b %d"), n_a1),
    A2 = sprintf("Reopening trips, later (left on or after %s, %d trips)", format(r0, "%b %d"), n_a2),
    B = pc_group_labels[["B"]], C = pc_group_labels[["C"]],
    D = "2025 trips outside the reopening dates", E = "2016-2024 trips outside the same dates"
  )
  if (reopening_vessels_only) {
    n_v <- length(reopening_ssvids)
    labels[["B"]] <- sprintf("Other trips during the 2025 reopening dates, same %d vessels", n_v)
    labels[["C"]] <- sprintf("Trips during the same dates in 2016-2024, same %d vessels", n_v)
    labels[["D"]] <- sprintf("2025 trips outside the reopening dates, same %d vessels", n_v)
    labels[["E"]] <- sprintf("2016-2024 trips outside the same dates, same %d vessels", n_v)
  }
  fill <- c(A1 = "#c0392b", A2 = "#ec9488", B = pc_group_fill[["B"]], D = "grey88", C = pc_group_fill[["C"]],
            E = "#b9cfdd")
  group_levels <- intersect(c("A1", "A2", "B", "D", "C", "E"), unique(g$group))
  labels <- labels[group_levels]
  fill <- fill[group_levels]
  long <- dplyr::bind_rows(
    dplyr::transmute(g, group, panel = "Trip duration (days)\nall trips", v = days),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Distance travelled (km)\nwell-measured trips", v = distance_km),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Farthest from Honolulu (km)\nwell-measured trips", v = max_km_from_departure),
    dplyr::transmute(dplyr::filter(g, reliable), group, panel = "Fishing hours per trip\nwell-measured trips", v = fishing_hours),
    dplyr::transmute(dplyr::filter(g, group %in% c("A1", "A2"), reliable, fishing_hours > 0), group,
                     panel = if (gg_titles()) "Share of the trip's fishing in the band (%)\nwell-measured reopening trips"
                             else "Share of fishing in the band (%)\nwell-measured reopening trips",
                     v = 100 * fishing_hours_jo_band_open / fishing_hours)
  ) |>
    dplyr::mutate(panel = factor(panel, levels = unique(panel)), group = factor(group, levels = group_levels))
  st <- pc_box_stats(long, panel, group)
  set.seed(1)
  p <- ggplot2::ggplot(st, ggplot2::aes(group, fill = group)) +
    ggplot2::geom_boxplot(ggplot2::aes(ymin = ymin, lower = lower, middle = middle, upper = upper, ymax = ymax),
                          stat = "identity", width = 0.6, alpha = 0.8) +
    ggplot2::geom_jitter(data = dplyr::filter(long, group %in% c("A1", "A2")), ggplot2::aes(group, v), width = 0.12,
                         height = 0, size = 1.3, colour = "grey15", inherit.aes = FALSE) +
    # document version: the number of trips alone under each box (the caption says what it is)
    ggplot2::geom_text(ggplot2::aes(group, 0, label = if (gg_titles()) paste0("n = ", scales::comma(n)) else scales::comma(n)),
                       vjust = 1.6, size = 2.8,
                       colour = "grey30") +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(mult = c(0.12, 0.05))) +
    ggplot2::scale_fill_manual(values = fill, labels = labels, name = NULL) +
    ggplot2::guides(fill = ggplot2::guide_legend(ncol = 2)) +
    ggplot2::expand_limits(y = 0) +
    ggplot2::facet_wrap(~ panel, scales = "free", nrow = 1) +
    ggplot2::labs(x = NULL, y = NULL,
                  title = paste("Hawaii longline trips during the 2025 reopening (first wave and later trips) vs other trips",
                                if (reopening_vessels_only) "of the same vessels" else ""),
                  subtitle = paste("US drifting longliners, Honolulu to Honolulu, trips of 2 days or more (BigQuery, GFW AIS). Same dates = trips overlapping Apr 25 - Aug 8.",
                                   "Boxes: median and 25th-75th percentiles, whiskers: 5th-95th percentiles. Points: the reopening trips.",
                                   "Well-measured = AIS positions for at least half of the trip and no long stretch east of 150W (outside the WCPFC area, not in the AIS data).",
                                   sep = "\n")) +
    pc_theme() +
    ggplot2::theme(axis.text.x = ggplot2::element_blank(), panel.grid.major.x = ggplot2::element_blank(),
                   legend.position = "bottom")
  # document version: one row of panels and a one-row legend with short labels (no trip counts under the boxes,
  # they would overlap), drawn at the printed size
  if (!gg_titles()) {
    short <- c(A1 = "First wave", A2 = "Later", B = "2025 same dates", D = "2025 other",
               C = "2016-24 same dates", E = "2016-24 other")[group_levels]
    p <- pc_boxplot_doc(p, fill, short, scales = "free")
  }
  gg_save(p, path, if (!gg_titles()) 6.5 else if (add_outside_window) 16 else 14,
          if (!gg_titles()) 2.9 else if (add_outside_window) 6.4 else 6, dpi = 150)
}

# Duration (all trips) and distance (well-measured trips) by year of departure, 2016 on, the reopening trips
# drawn as points over 2025.
fig_pc_hi_ll_trips_by_year <- function(d, path, first_year = 2016) {
  y <- dplyr::filter(d, year >= first_year)
  long <- dplyr::bind_rows(
    dplyr::transmute(y, year, reopening_band, panel = "Trip duration (days), all trips", v = days),
    dplyr::transmute(dplyr::filter(y, reliable), year, reopening_band, panel = "Distance travelled (km), well-measured trips", v = distance_km)
  ) |> dplyr::mutate(panel = factor(panel, levels = unique(panel)), year = factor(year))
  st <- pc_box_stats(dplyr::filter(long, !reopening_band), panel, year)
  set.seed(1)
  p <- ggplot2::ggplot(st, ggplot2::aes(year)) +
    ggplot2::geom_boxplot(ggplot2::aes(ymin = ymin, lower = lower, middle = middle, upper = upper, ymax = ymax),
                          stat = "identity", fill = "#5d8aa8", alpha = 0.6, width = 0.65) +
    ggplot2::geom_jitter(data = dplyr::filter(long, reopening_band), ggplot2::aes(year, v), colour = "#c0392b",
                         width = 0.15, height = 0, size = 1.4, inherit.aes = FALSE) +
    ggplot2::geom_text(ggplot2::aes(year, 0, label = scales::comma(n)), vjust = 1.6, size = 2.7, colour = "grey30") +
    ggplot2::scale_y_continuous(labels = scales::label_comma(), expand = ggplot2::expansion(mult = c(0.12, 0.05))) +
    ggplot2::expand_limits(y = 0) +
    ggplot2::facet_wrap(~ panel, scales = "free_y", ncol = 1) +
    ggplot2::labs(x = "Year of departure", y = NULL,
                  title = "Hawaii longline trips by year (Honolulu to Honolulu)",
                  subtitle = paste("Boxes: all other trips of 2 days or more (median, 25th-75th and 5th-95th percentiles, numbers = trips).",
                                   "Red points: the 19 reopening trips that fished in the Johnston band (2025). 2026: January - September.",
                                   "Well-measured as in the group comparison.", sep = "\n")) +
    pc_theme()
  ggplot2::ggsave(path, p, width = 11, height = 7.5, dpi = 150, bg = "white")
  path
}

# Where each reopening trip that fished in the Johnston band fished (region layer split, adds up to the trip's
# fishing hours in our AIS table).
fig_pc_johnston_trips_where <- function(d, names, path) {
  a <- dplyr::filter(d, group == "A") |>
    dplyr::left_join(names, by = "trip_id") |>
    dplyr::arrange(departure_time) |>
    dplyr::mutate(
      vessel = dplyr::coalesce(shipname, ssvid),
      lab = sprintf("%s (%s)%s", vessel, format(dep, "%b %d"), ifelse(reliable, "", " *")),
      `Johnston band (inside)` = fishing_hours_jo_band,
      `Johnston core (0-50 nm)` = fishing_hours_jo_core,
      `0-50 km outside the band` = fishing_hours_jo_buffers,
      `Other high seas` = fishing_hours_high_seas - fishing_hours_jo_buffers,
      `Hawaii EEZ` = fishing_hours_eez_hi,
      `Other US EEZs` = fishing_hours_us_eez - fishing_hours_jo_band - fishing_hours_jo_core - fishing_hours_eez_hi,
      `Other EEZs` = fishing_hours_other_eez
    )
  a$lab <- factor(a$lab, levels = rev(a$lab))
  cats <- c("Johnston band (inside)", "Johnston core (0-50 nm)", "0-50 km outside the band", "Other high seas", "Hawaii EEZ",
            "Other US EEZs", "Other EEZs")
  long <- tidyr::pivot_longer(a, dplyr::all_of(cats), names_to = "where", values_to = "h") |>
    dplyr::mutate(where = factor(where, levels = cats), h = pmax(h, 0))
  long <- dplyr::filter(long, where %in% cats[vapply(cats, function(k) sum(long$h[long$where == k]) > 0.5, TRUE)])
  tot <- sum(a$fishing_hours); band <- sum(a$fishing_hours_jo_band)
  p <- ggplot2::ggplot(long, ggplot2::aes(h, lab, fill = where)) +
    ggplot2::geom_col(width = 0.75) +
    ggplot2::scale_fill_manual(values = c(`Johnston band (inside)` = "#c0392b", `Johnston core (0-50 nm)` = "#7b241c",
                                          `0-50 km outside the band` = "#f39c12", `Other high seas` = "#5d8aa8",
                                          `Hawaii EEZ` = "#8fbc8f", `Other US EEZs` = "#c39bd3", `Other EEZs` = "grey70"),
                               name = NULL) +
    ggplot2::scale_x_continuous(labels = scales::label_comma()) +
    ggplot2::labs(x = "Fishing hours on the trip", y = NULL,
                  title = "Where the 2025 reopening trips that fished in the Johnston band fished",
                  subtitle = sprintf(paste("%d trips, %d vessels, Honolulu to Honolulu. %s fishing hours in total, %s (%.0f%%) inside the band.",
                                           "* = AIS positions for less than half of the trip.", sep = "\n"),
                                     nrow(a), dplyr::n_distinct(a$ssvid), scales::comma(round(tot)), scales::comma(round(band)),
                                     100 * band / tot)) +
    pc_theme() +
    ggplot2::theme(legend.position = "bottom")
  ggplot2::ggsave(path, p, width = 10, height = 7, dpi = 150, bg = "white")
  path
}

# Longline grounds: US vs non-US longliners (1 degree cells) ----
# Uses the map helpers of the report (r/functions_figures_gg.R: gg_crs, gg_sf, gg_land, gg_cells, gg_col, ...).

# Comparison area: where the US longline fleets fish (Hawaii and American Samoa) and around it, inside WCPFC:
# 160E - 150W, 25S - 45N (cells by their lower-left corner). East of 150W is outside WCPFC: no AIS data.
pc_box <- list(lon = c(160, -150), lat = c(-25, 45))
pc_fleets <- c(USA = "US longliners", foreign = "Non-US longliners")
pc_fleet_col <- c(`US longliners` = "#2a6fc4", `Non-US longliners` = "#e07b39")
pc_crs <- gg_crs(10, 180)
pc_year_lab <- function(x) ifelse(x == 2026, "2026\n(Jan-Sep)", as.character(x))
pc_lon_lab <- function(x) ifelse(x == 180, "180", ifelse(x < 180, paste0(x, "E"), paste0(360 - x, "W")))
pc_lat_lab <- function(x) ifelse(x == 0, "0", ifelse(x > 0, paste0(x, "N"), paste0(-x, "S")))

prepare_ll_grid <- function(raw, first_year = 2016) {
  raw |>
    dplyr::filter(flag_group %in% names(pc_fleets), fishing_hours > 0) |>
    dplyr::mutate(year = as.integer(format(month, "%Y")),
                  lon360 = ifelse(lon1 < 0, lon1 + 360, lon1),
                  fleet = factor(unname(pc_fleets[flag_group]), levels = pc_fleets)) |>
    dplyr::filter(year >= first_year, lon360 >= 160, lon360 < 210, lat1 >= -25, lat1 < 45)
}

# Map layers, projected once: land, US EEZs, monuments, WCPFC boundary, extent of the comparison area
pc_map_layers <- function(land, eez_file, zones_file, wcpfc_file, crs = pc_crs) {
  eez <- sf::st_read(eez_file, quiet = TRUE)
  eez <- eez[eez$type == "eez", ]
  mon <- sf::st_read(zones_file, quiet = TRUE)
  mon <- mon[mon$layer == "monument", ]
  list(land = gg_land(land, crs), eez = gg_sf(eez, crs), mon = gg_sf(mon, crs),
       wcpfc = gg_sf(sf::st_read(wcpfc_file, quiet = TRUE), crs), ext = gg_ext(pc_box$lon, pc_box$lat, crs))
}
pc_map_geoms <- function(L) list(
  ggplot2::geom_sf(data = L$land, fill = gg_col$land, colour = gg_col$land_line, linewidth = 0.15, inherit.aes = FALSE),
  ggplot2::geom_sf(data = L$eez, fill = NA, colour = gg_col$eez, linewidth = 0.25, inherit.aes = FALSE),
  ggplot2::geom_sf(data = L$mon, fill = NA, colour = gg_col$mon, linewidth = 0.3, inherit.aes = FALSE),
  ggplot2::geom_sf(data = L$wcpfc, fill = NA, colour = gg_col$wcpfc, linewidth = 0.4, linetype = "22", inherit.aes = FALSE),
  ggplot2::coord_sf(crs = pc_crs, xlim = L$ext$x, ylim = L$ext$y, expand = FALSE)
)
pc_note <- paste("Drifting longliners, fishing hours from GFW AIS (BigQuery), 1 degree cells, 160E - 150W and 25S - 45N.",
                 "East of 150W (dashed line, WCPFC boundary) there are no data.")

# 1. Where each fleet fished, by latitude and by longitude, each year as a share of that fleet's fishing hours
#    in the area that year (so the growth of AIS use by foreign fleets does not dominate), plus yearly totals.
fig_pc_ll_hovmoller <- function(g, path) {
  share <- function(pos) g |>
    dplyr::group_by(fleet, year, pos = {{ pos }}) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop_last") |>
    dplyr::mutate(share = 100 * h / sum(h)) |>
    dplyr::ungroup()
  # linear scale (as all the BigQuery report maps)
  fill <- ggplot2::scale_fill_viridis_c(option = "magma", direction = -1, limits = c(0, NA),
                                        name = "Share of the fleet's fishing hours that year (%)")
  lat <- share(lat1 + 0.5)
  lon <- share(lon360 + 0.5)
  p1 <- ggplot2::ggplot(lat, ggplot2::aes(year, pos, fill = share)) +
    ggplot2::geom_tile(width = 1, height = 1) +
    ggplot2::geom_hline(yintercept = 0, colour = "grey40", linewidth = 0.25) +
    ggplot2::geom_hline(yintercept = 21.3, colour = "grey40", linewidth = 0.25, linetype = "dotted") +
    ggplot2::facet_wrap(~ fleet) + fill +
    ggplot2::scale_x_continuous(breaks = 2016:2026, labels = pc_year_lab, expand = c(0, 0)) +
    ggplot2::scale_y_continuous(breaks = seq(-20, 40, 10), labels = pc_lat_lab, expand = c(0, 0)) +
    ggplot2::labs(x = NULL, y = "Latitude", subtitle = "By latitude (dotted line: Honolulu)") + gg_theme(10)
  p2 <- ggplot2::ggplot(lon, ggplot2::aes(pos, year, fill = share)) +
    ggplot2::geom_tile(width = 1, height = 1) +
    ggplot2::geom_vline(xintercept = 180, colour = "grey40", linewidth = 0.25) +
    ggplot2::geom_vline(xintercept = 202.1, colour = "grey40", linewidth = 0.25, linetype = "dotted") +
    ggplot2::facet_wrap(~ fleet) + fill +
    ggplot2::scale_x_continuous(breaks = seq(160, 210, 10), labels = pc_lon_lab, expand = c(0, 0)) +
    ggplot2::scale_y_reverse(breaks = 2016:2026, labels = function(x) sub("\n", " ", pc_year_lab(x)), expand = c(0, 0)) +
    ggplot2::labs(x = "Longitude", y = NULL, subtitle = "By longitude (dotted line: Honolulu, right edge: 150W)") + gg_theme(10)
  tot <- dplyr::summarise(dplyr::group_by(g, fleet, year), h = sum(fishing_hours), .groups = "drop")
  p3 <- ggplot2::ggplot(tot, ggplot2::aes(year, h, fill = fleet)) +
    ggplot2::geom_col(width = 0.7, show.legend = FALSE) +
    ggplot2::facet_wrap(~ fleet, scales = "free_y") +
    ggplot2::scale_fill_manual(values = pc_fleet_col) +
    ggplot2::scale_x_continuous(breaks = 2016:2026, labels = pc_year_lab) +
    ggplot2::scale_y_continuous(labels = scales::label_comma()) +
    ggplot2::labs(x = NULL, y = "Fishing hours", subtitle = "Total fishing hours in the area") + gg_theme(10)
  p <- (p1 / p2 / p3) + patchwork::plot_layout(heights = c(1.2, 1, 0.55), guides = "collect") +
    patchwork::plot_annotation(title = "Where US and non-US longliners fished, 2016 - Sep 2026",
                               subtitle = pc_note, theme = gg_theme(11)) &
    ggplot2::theme(legend.position = "bottom")
  ggplot2::ggsave(path, p, width = 11, height = 12, dpi = 150, bg = "white")
  path
}

# 2. Maps by period: fishing hours per year per cell, US (top) and non-US (bottom), each with its own scale
pc_periods <- c("2016-2018", "2019-2021", "2022-2024", "2025 - Sep 2026")
pc_period_years <- c(3, 3, 3, 1.75)
fig_pc_ll_period_maps <- function(g, L, path) {
  d <- g |>
    dplyr::mutate(period = factor(pc_periods[findInterval(year, c(2016, 2019, 2022, 2025))], levels = pc_periods)) |>
    dplyr::group_by(fleet, period, lon = lon1, lat = lat1) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop") |>
    dplyr::mutate(h = h / pc_period_years[as.integer(period)])
  cs <- gg_cell_size(1, pc_crs)
  one <- function(f, pal) {
    x <- gg_cells(dplyr::filter(d, fleet == f), 1, pc_crs)
    # linear scale (as all the BigQuery report maps), capped at the fleet's 99th percentile cell (above: top colour)
    q <- stats::quantile(x$v, 0.99, names = FALSE); cap <- max(pretty(c(0, q), 4)[pretty(c(0, q), 4) <= q])
    ggplot2::ggplot() +
      ggplot2::geom_tile(data = x, ggplot2::aes(x, y, fill = v), width = cs[1], height = cs[2]) +
      pc_map_geoms(L) +
      ggplot2::facet_wrap(~ period, nrow = 1) +
      gg_linear_fill(pal, cap, paste0(f, "\nfishing hours per year"), direction = "vertical") +
      ggplot2::labs(x = NULL, y = NULL) + gg_theme(9) +
      ggplot2::theme(legend.position = "right", legend.key.height = ggplot2::unit(1.2, "cm"))
  }
  p <- one("US longliners", gg_blues) / one("Non-US longliners", c("#fde0c5", "#f5b27a", "#e07b39", "#a84c12", "#5e2606")) +
    patchwork::plot_annotation(title = "US and non-US longline fishing grounds by period", subtitle = pc_note, theme = gg_theme(11))
  ggplot2::ggsave(path, p, width = 14, height = 8.5, dpi = 150, bg = "white")
  path
}

# 3. Change map: early vs late period, US change x non-US change in each cell where US longliners fished
#    (two-variable colours). less / more = late below 1/`ratio` or above `ratio` times early, similar otherwise.
#    Cells with less than `min_h` hours per year in both periods: fleet absent (non-US absent counts as "less").
pc_bivar <- c(`1-1` = "#e8e8e8", `2-1` = "#ace4e4", `3-1` = "#5ac8c8", `1-2` = "#dfb0d6", `2-2` = "#a5add3",
              `3-2` = "#5698b9", `1-3` = "#be64ac", `2-3` = "#8c62aa", `3-3` = "#3b4994")
# Change map of one gear from the pipeline 02 download (data/bq_gfw_analysis/effort_grid_1deg_year_fleets.csv.gz:
# fishing hours per 1 degree cell and year, all flags, whole WCPFC), so the cells match the US fishing grounds of the
# fleet effort figure (us_grounds_cells(), fig_bq_fleet_effort()). ext: map frame (lon, lat).
fig_pc_gear_change_map <- function(grid_path, L, path, gear = c("longline", "purse_seine"), ext, width, height) {
  gear <- match.arg(gear)
  g <- read_effort_grid_1deg_year(grid_path) |>
    dplyr::filter(gear == !!gear, flag_group %in% c("USA", "foreign")) |>
    dplyr::mutate(fleet = ifelse(flag_group == "USA", pc_fleets[["USA"]], pc_fleets[["foreign"]]))
  L$ext <- gg_ext(ext$lon, ext$lat, pc_crs)
  fig_pc_ll_change_map(g, L, path, gear = if (gear == "longline") "longliners" else "purse seiners", width = width, height = height)
}

# Both gears in one figure with one shared legend: longline (tall frame) left, purse seine (wide frame) right on top of
# the legend. Grid and cells as fig_pc_gear_change_map().
# k_pc, h_pc: layout constants of the document version (longline panel width factor, extra height for the panel
# titles), tuned so that both maps share one scale at the printed size
fig_pc_change_maps <- function(grid_path, L, path, early = 2016:2020, late = 2021:2025, ratio = 1.5, min_h = 10,
                               k_pc = 1.06, h_pc = 0.12, leg_top = 0, leg_shift = -24,
                               # same east edge as the purse seine frame (right-aligned, same scale), west edge cut to the data
                               ext_ll = list(lon = c(159.5, -141), lat = c(-25, 45)),
                               # purse seine frame cropped east-west to its cells (138E - 144W)
                               ext_ps = list(lon = c(136, -141), lat = c(-17, 13))) {
  one <- function(gr, ext) {
    g <- read_effort_grid_1deg_year(grid_path) |>
      dplyr::filter(gear == gr, flag_group %in% c("USA", "foreign")) |>
      dplyr::mutate(fleet = ifelse(flag_group == "USA", pc_fleets[["USA"]], pc_fleets[["foreign"]]))
    L$ext <- gg_ext(ext$lon, ext$lat, pc_crs)
    pc_change_map_parts(g, L, early, late, ratio, min_h)
  }
  ll <- one("longline", ext_ll); ps <- one("purse_seine", ext_ps)
  lab <- function(pt, ttl) pt$map + ggplot2::labs(
    title = ttl, subtitle = sprintf("Dark blue: %d cells, %s%% of US fishing hours in %d-%d", pt$cells, pt$pct, min(early), max(early))) +
    ggplot2::theme(plot.title = ggplot2::element_text(face = "bold", size = 12),
                   plot.subtitle = ggplot2::element_text(size = 9.5, colour = gg_col$ink2))
  # left column: shared legend (top) and purse seine map (bottom); right: the tall longline map
  # smaller legend box, larger text
  leg <- pc_change_legend(base = if (gg_titles()) 13 else 9) +
    ggplot2::labs(title = if (gg_titles()) "Change between the two periods") +
    ggplot2::theme(plot.title = ggplot2::element_text(face = "bold", size = 12))
  # short key to the colours discussed in the text, next to the legend
  key <- data.frame(y = 4:1, col = pc_bivar[c("1-3", "3-3", "3-1", "1-1")],
                    txt = c("Both fleets fished less", "US fished less,\nnon-US fished more",
                            "Both fleets fished more", "US fished more,\nnon-US less or none"))
  keyp <- ggplot2::ggplot(key) +
    ggplot2::geom_tile(ggplot2::aes(0, y, fill = I(col)), width = 0.5, height = 0.7) +
    ggplot2::geom_text(ggplot2::aes(0.45, y, label = txt), hjust = 0, size = 4.2, lineheight = 0.9, colour = gg_col$ink) +
    ggplot2::coord_cartesian(xlim = c(-0.3, 5), ylim = c(0.4, 4.6), expand = FALSE) +
    ggplot2::theme_void()
  # same map scale in both panels (same projection): panel widths and heights proportional to the projected frames;
  # the legend takes the height left above the purse seine map
  e_ll <- gg_ext(ext_ll$lon, ext_ll$lat, pc_crs); e_ps <- gg_ext(ext_ps$lon, ext_ps$lat, pc_crs)
  w_ll <- diff(e_ll$x); h_ll <- diff(e_ll$y); w_ps <- diff(e_ps$x); h_ps <- diff(e_ps$y)
  # top row: legend and colour key in the space west of the longline frame, longline map right-aligned with the purse
  # seine map; bottom row: purse seine map. Same east edge and the same scale in both maps.
  # legend: only the 3 x 3 box (the colour key `keyp` is not drawn)
  # document version: a spacer above the legend box, so its top lines up with the top of the longline map
  side <- if (gg_titles()) patchwork::wrap_plots(leg, patchwork::plot_spacer(), ncol = 1, heights = c(0.7, 2.05))
          else patchwork::wrap_plots(patchwork::plot_spacer(),
                                     leg + ggplot2::theme(plot.margin = ggplot2::margin(t = leg_shift, r = 4, b = 4, l = 4)),
                                     patchwork::plot_spacer(), ncol = 1,
                                     heights = c(leg_top + 0.001, 0.62, 2.13 - leg_top))
  # k: extra width for the longline panel, to make up for its latitude labels (same absolute width as in the wider
  # purse seine panel), so both maps end up at the same scale
  # document version (pc_fig): drawn at the printed width, so the label widths take a different share of the rows
  k <- if (gg_titles()) 1.045 else k_pc
  top <- patchwork::wrap_plots(side, lab(ll, "Drifting longline"), nrow = 1, widths = c(w_ps - k * w_ll, k * w_ll))
  p <- patchwork::wrap_plots(top, lab(ps, "Purse seine"), ncol = 1, heights = c(h_ll, h_ps)) +
    patchwork::plot_annotation(
      title = "Change in US and non-US fishing in the US fishing grounds",
      subtitle = sprintf(paste("Each one-degree cell where the US fleet of each gear fished at least %d h a year in %d-%d or %d-%d: change in US vs non-US",
                               "fishing hours per year between the two periods (more = x%.1f or above, less = below 1/%.1f). GFW AIS (BigQuery).",
                               "Longline within 160°E-150°W and 25°S-45°N. East of the WCPFC boundary (dashed line) there are no data.", sep = "\n"),
                         min_h, min(early), max(early), min(late), max(late), ratio, ratio),
      theme = gg_theme(11))
  W <- if (gg_titles()) 13 else pc_width()
  H <- W * (h_ll + h_ps) / w_ps + if (gg_titles()) 1.9 else h_pc # + titles
  gg_save(p, path, W, H, dpi = 150)
  path
}

# gear: "longliners" (default) or "purse seiners", for the titles; g needs fleet = pc_fleets[["USA"]] for the US rows
# Parts of a change map (map, legend, numbers of the dark blue cells), shared by the one-gear and two-gear figures
pc_change_map_parts <- function(g, L, early = 2016:2020, late = 2021:2025, ratio = 1.5, min_h = 10) {
  d <- g |>
    dplyr::filter(year %in% c(early, late)) |>
    dplyr::mutate(per = ifelse(year %in% early, "e", "l"), f = ifelse(fleet == pc_fleets[["USA"]], "us", "fo")) |>
    dplyr::group_by(f, per, lon = lon1, lat = lat1) |>
    # hours per year in each period (the two periods can differ in length)
    dplyr::summarise(h = sum(fishing_hours) / ifelse(per[1] == "e", length(early), length(late)), .groups = "drop") |>
    tidyr::pivot_wider(names_from = c(f, per), values_from = h, values_fill = 0)
  for (k in c("us_e", "us_l", "fo_e", "fo_l")) if (!k %in% names(d)) d[[k]] <- 0
  cls <- function(e, l) dplyr::case_when(pmax(e, l) < min_h ~ NA_integer_, l > ratio * e ~ 3L, l < e / ratio ~ 1L, TRUE ~ 2L)
  d <- d |>
    dplyr::mutate(us = cls(us_e, us_l), fo = dplyr::coalesce(cls(fo_e, fo_l), 1L)) |>
    dplyr::filter(!is.na(us)) |>
    # x = non-US (1 less or none, 2 similar, 3 more), y = US decline (1 more, 2 similar, 3 less)
    dplyr::mutate(key = paste0(fo, "-", 4L - us))
  hi <- dplyr::filter(d, key == "3-3")
  cs <- gg_cell_size(1, pc_crs)
  x <- gg_cells(dplyr::mutate(d, h = 1), 1, pc_crs)
  map <- ggplot2::ggplot() +
    ggplot2::geom_tile(data = x, ggplot2::aes(x, y, fill = key), width = cs[1], height = cs[2], show.legend = FALSE) +
    pc_map_geoms(L) +
    ggplot2::scale_fill_manual(values = pc_bivar) +
    ggplot2::labs(x = NULL, y = NULL) + gg_theme(10)
  list(map = map, leg = pc_change_legend(), cells = nrow(hi), pct = round(100 * sum(hi$us_e) / sum(d$us_e)))
}

pc_change_legend <- function(base = 9) {
  leg_d <- expand.grid(fo = 1:3, usd = 1:3) |> dplyr::mutate(key = paste0(fo, "-", usd))
  leg <- ggplot2::ggplot(leg_d, ggplot2::aes(fo, usd, fill = key)) +
    ggplot2::geom_tile(show.legend = FALSE) +
    ggplot2::scale_fill_manual(values = pc_bivar) +
    ggplot2::scale_x_continuous(breaks = 1:3, labels = c("less\nor none", "similar", "more"), expand = c(0, 0)) +
    ggplot2::scale_y_continuous(breaks = 1:3, labels = c("more", "similar", "less"), expand = c(0, 0)) +
    ggplot2::labs(x = "Non-US effort  →", y = "US effort  →") +
    ggplot2::coord_equal() + gg_theme(base) + ggplot2::theme(panel.grid = ggplot2::element_blank())
}

fig_pc_ll_change_map <- function(g, L, path, early = 2016:2020, late = 2021:2025, ratio = 1.5, min_h = 10,
                                 gear = "longliners", width = 12, height = 9) {
  pt <- pc_change_map_parts(g, L, early, late, ratio, min_h)
  map <- pt$map; leg <- pt$leg
  sub <- sprintf(paste("Each cell where US %s fished (at least %d h a year in one period): change in US vs non-US fishing hours per year,",
                       "%d-%d vs %d-%d (more = x%.1f or above, less = below 1/%.1f).",
                       "Dark blue: US effort fell while non-US effort rose (%d cells, %s%% of US fishing hours in %d-%d).",
                       "%s, GFW AIS (BigQuery). East of the WCPFC boundary (dashed line) there are no data.", sep = "\n"),
                 gear, min_h, min(early), max(early), min(late), max(late), ratio, ratio, pt$cells,
                 pt$pct, min(early), max(early),
                 if (gear == "longliners") "Drifting longliners" else "Purse seiners")
  p <- (map | leg) + patchwork::plot_layout(widths = c(5, 1)) +
    patchwork::plot_annotation(title = sprintf("Change in US and non-US %s fishing in the US fishing grounds",
                                               if (gear == "longliners") "longline" else "purse seine"), subtitle = sub,
                               theme = gg_theme(11))
  ggplot2::ggsave(path, p, width = width, height = height, dpi = 150, bg = "white")
  path
}

# 4. Overlap over time, in the comparison area:
#    a. share of US fishing hours in cell-months where non-US longliners also fished (at least 1 h)
#    b. fishing hours of each fleet in the US core grounds (the cells with `core_share` of US fishing hours in
#       `core_years`), as an index (core years = 100)
#    c. overlap of the two fleets' spatial distributions each year (Schoener's D: 0 = no overlap, 1 = identical)
fig_pc_ll_overlap <- function(g, path, core_years = 2016:2018, core_share = 0.75) {
  cm <- g |>
    dplyr::mutate(f = ifelse(fleet == pc_fleets[["USA"]], "us", "fo")) |>
    dplyr::group_by(f, year, month, lon1, lat1) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop") |>
    tidyr::pivot_wider(names_from = f, values_from = h, values_fill = 0)
  a <- cm |> dplyr::group_by(year) |> dplyr::summarise(v = 100 * sum(us[fo >= 1]) / sum(us), .groups = "drop")
  cy <- cm |> dplyr::group_by(year, lon1, lat1) |> dplyr::summarise(us = sum(us), fo = sum(fo), .groups = "drop")
  core <- cy |>
    dplyr::filter(year %in% core_years) |>
    dplyr::group_by(lon1, lat1) |> dplyr::summarise(us = sum(us), .groups = "drop") |>
    dplyr::arrange(dplyr::desc(us)) |>
    dplyr::filter(dplyr::lag(cumsum(us) / sum(us), default = 0) < core_share)
  b <- cy |>
    dplyr::semi_join(core, by = c("lon1", "lat1")) |>
    dplyr::group_by(year) |> dplyr::summarise(us = sum(us), fo = sum(fo), .groups = "drop") |>
    tidyr::pivot_longer(c(us, fo), names_to = "f", values_to = "h") |>
    dplyr::group_by(f) |> dplyr::mutate(v = 100 * h / mean(h[year %in% core_years])) |> dplyr::ungroup() |>
    dplyr::mutate(fleet = factor(ifelse(f == "us", pc_fleets[["USA"]], pc_fleets[["foreign"]]), levels = pc_fleets))
  dd <- cy |> dplyr::group_by(year) |>
    dplyr::summarise(v = 1 - 0.5 * sum(abs(us / sum(us) - fo / sum(fo))), .groups = "drop")
  yrs <- ggplot2::scale_x_continuous(breaks = 2016:2026, labels = pc_year_lab)
  pa <- ggplot2::ggplot(a, ggplot2::aes(year, v)) + ggplot2::geom_line(colour = pc_fleet_col[[1]]) +
    ggplot2::geom_point(colour = pc_fleet_col[[1]]) + yrs + ggplot2::expand_limits(y = c(0, 100)) +
    ggplot2::labs(x = NULL, y = "%", subtitle = "a. Share of US fishing hours in cells and months where non-US longliners also fished") + gg_theme(10)
  pb <- ggplot2::ggplot(b, ggplot2::aes(year, v, colour = fleet)) +
    ggplot2::geom_hline(yintercept = 100, colour = "grey60", linewidth = 0.3) +
    ggplot2::geom_line() + ggplot2::geom_point() + yrs +
    ggplot2::scale_colour_manual(values = pc_fleet_col, name = NULL) + ggplot2::expand_limits(y = 0) +
    ggplot2::labs(x = NULL, y = sprintf("Index (%d-%d = 100)", min(core_years), max(core_years)),
                  subtitle = sprintf("b. Fishing hours in the US core grounds (%d cells with %d%% of US fishing hours in %d-%d)",
                                     nrow(core), round(100 * core_share), min(core_years), max(core_years))) +
    gg_theme(10) + ggplot2::theme(legend.position = "top")
  pc <- ggplot2::ggplot(dd, ggplot2::aes(year, v)) + ggplot2::geom_line(colour = "grey25") + ggplot2::geom_point(colour = "grey25") +
    yrs + ggplot2::expand_limits(y = c(0, 1)) +
    ggplot2::labs(x = NULL, y = "Schoener's D", subtitle = "c. Overlap of where the two fleets fished each year (0 = none, 1 = same distribution)") +
    gg_theme(10)
  p <- (pa / pb / pc) + patchwork::plot_annotation(title = "Overlap between US and non-US longline fishing, 2016 - Sep 2026",
                                                   subtitle = pc_note, theme = gg_theme(11))
  ggplot2::ggsave(path, p, width = 10, height = 10, dpi = 150, bg = "white")
  path
}

# 5. Centre of each fleet's fishing each year (weighted by fishing hours), north and south of the equator
#    separately (the Hawaii and American Samoa grounds), as paths from 2016 to 2026
fig_pc_ll_centroids <- function(g, L, path) {
  cen <- g |>
    dplyr::mutate(hemi = ifelse(lat1 >= 0, "North", "South")) |>
    dplyr::group_by(fleet, hemi, year) |>
    dplyr::summarise(lon360 = stats::weighted.mean(lon360 + 0.5, fishing_hours),
                     lat = stats::weighted.mean(lat1 + 0.5, fishing_hours), .groups = "drop") |>
    dplyr::arrange(fleet, hemi, year)
  p0 <- gg_proj(ifelse(cen$lon360 > 180, cen$lon360 - 360, cen$lon360), cen$lat, pc_crs)
  cen$x <- p0[, 1]; cen$y <- p0[, 2]
  ends <- dplyr::filter(cen, year %in% c(min(year), max(year)))
  p <- ggplot2::ggplot() +
    pc_map_geoms(L) +
    ggplot2::geom_path(data = cen, ggplot2::aes(x, y, colour = fleet, group = interaction(fleet, hemi)), linewidth = 0.6,
                       arrow = grid::arrow(length = ggplot2::unit(0.18, "cm"), type = "closed")) +
    ggplot2::geom_point(data = cen, ggplot2::aes(x, y, colour = fleet), size = 1.4) +
    ggplot2::geom_text(data = ends, ggplot2::aes(x, y, label = year, colour = fleet), size = 2.6, vjust = -0.8,
                       show.legend = FALSE) +
    ggplot2::scale_colour_manual(values = pc_fleet_col, name = NULL) +
    ggplot2::labs(x = NULL, y = NULL, title = "Centre of US and non-US longline fishing each year, 2016 - 2026",
                  subtitle = paste("Fishing-hours weighted centre, north and south of the equator separately (Hawaii and American Samoa grounds).",
                                   pc_note, sep = "\n")) +
    gg_theme(10)
  ggplot2::ggsave(path, p, width = 10, height = 9, dpi = 150, bg = "white")
  path
}
