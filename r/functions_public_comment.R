# Functions for pipeline 03 (_targets_03_public_comment.R): analyses for the public comment.

# Readers ----

read_hi_ll_trips_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(ssvid = "c", trip_id = "c", vessel_id = "c",
                                                                       departure_anchorage_id = "c",
                                                                       arrival_anchorage_id = "c"))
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
  ggplot2::ggsave(path, p, width = 12, height = 5.5, dpi = 150, bg = "white")
  path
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
