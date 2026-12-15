# Q2 Pago Pago: port visits and where vessels fished before arriving ------------------------------------
# Inputs: the raw downloads of sql/q2_port_trips.sql and sql/q2_port_trip_effort_by_area.sql (pipeline 02).
# Trips are classified here, not in SQL (decisions: notes/2026-12-14-q2-pago-pago.md):
#   hop          Pago Pago -> Pago Pago trip shorter than hop_max_hours with no fishing: a move in or near the harbour,
#                part of the same stay (not counted as a port visit)
#   fishing      the trip has fishing (inside WCPFC): the pre-arrival effort is the trip itself
#   chained      no fishing, shorter than hop_max_hours, from another port where the vessel stopped for at most
#                stop_max_hours after a trip with fishing (e.g. Apia -> Pago Pago): the pre-arrival effort is that
#                previous trip
#   no_fishing   no fishing seen (repositioning from a distant port, fishing outside WCPFC or not seen in AIS)
# Port visits = arrivals that are not hops. Fishing hours only (AIS positions inside WCPFC).

q2_gear_labels <- c(drifting_longlines = "Drifting longline", tuna_purse_seines = "Tuna purse seine",
                    purse_seines = "Other purse seine")
q2_fleet_col <- c(US = "#2a6fc4", `Non-US` = "#9aa7b0")
q2_type_labels <- c(fishing = "Fishing trip", chained = "Short hop after a fishing trip (chained)",
                    no_fishing = "No fishing seen", hop = "Pago Pago - Pago Pago move (not an arrival)")
q2_type_col <- c(`Fishing trip` = "#2a6fc4", `Short hop after a fishing trip (chained)` = "#7fb1ee",
                 `No fishing seen` = "#c5cacf", `Pago Pago - Pago Pago move (not an arrival)` = "#4f5862")
# Exclusive area classes (in drawing order) and colours: monuments reds, American Samoa EEZ browns, other US EEZs
# light brown, other EEZs orange, high seas purple (as the other report figures)
q2_class_col <- c(`PIHMNM 50-200 nm` = "#c0392b", `PIHMNM other areas` = "#7f1d14", `Rose Atoll` = "#ec8f86",
                  `Papahānaumokuākea` = "#f7c4be", `American Samoa N` = "#6b4f2e", `American Samoa C` = "#a68a63",
                  `American Samoa SE` = "#d8c3a5", `Other US EEZs` = "#efe6d6", `Other EEZs` = "#e07b39",
                  `High seas` = "#8e5aa8")
# Coarser groups for the pre-arrival figures: monument fishing is too small to show on its own (reported in the text),
# so Rose Atoll goes with the American Samoa EEZ and PIHMNM / Papahānaumokuākea with the other US EEZs
q2_group_of <- c(`PIHMNM 50-200 nm` = "Other US EEZs", `PIHMNM other areas` = "Other US EEZs", `Rose Atoll` = "American Samoa EEZ",
                 `Papahānaumokuākea` = "Other US EEZs", `American Samoa N` = "American Samoa EEZ",
                 `American Samoa C` = "American Samoa EEZ", `American Samoa SE` = "American Samoa EEZ",
                 `Other US EEZs` = "Other US EEZs", `Other EEZs` = "Other EEZs", `High seas` = "High seas")
q2_group_col <- c(`American Samoa EEZ` = "#a68a63", `Other US EEZs` = "#e3d5bd", `Other EEZs` = "#e07b39", `High seas` = "#8e5aa8")

read_q2_csv <- function(path) {
  # id columns as text (MMSIs would otherwise be read as numbers); only those present in the file
  ids <- intersect(c("ssvid", "trip_id", "vessel_id", "prev_trip_id", "next_trip_id"), names(readr::read_csv(path, n_max = 0, show_col_types = FALSE)))
  readr::read_csv(path, show_col_types = FALSE, guess_max = 1e5,
                  col_types = do.call(readr::cols, c(stats::setNames(as.list(rep("c", length(ids))), ids),
                                                     list(.default = readr::col_guess()))))
}

# One row per arrival at the port inside the period, with its type and the trip that holds its pre-arrival effort
# chain = FALSE (Pago Pago, report chapter 2): no chained type; a short trip without fishing after a stop at another
# port is a trip without fishing, so every arrival with fishing came directly from its fishing
prep_q2_arrivals <- function(trips, period, hop_max_hours = 48, stop_max_hours = 72, chain = TRUE) {
  t0 <- as.POSIXct(period[1], tz = "UTC"); t1 <- as.POSIXct(period[2], tz = "UTC") + 86400
  prev <- dplyr::select(trips, prev_trip_id = trip_id, prev_coverage = coverage, prev_last_fishing_lat = last_fishing_lat,
                        prev_last_fishing_lon = last_fishing_lon)
  trips |>
    dplyr::filter(is_port_arrival, arrival_time >= t0, arrival_time < t1) |>
    dplyr::left_join(prev, by = "prev_trip_id") |>
    dplyr::mutate(
      year = format(arrival_time, "%Y"),
      gear = factor(dplyr::recode(vessel_class, !!!q2_gear_labels), levels = q2_gear_labels),
      fleet = factor(dplyr::if_else(flag %in% "USA", "US", "Non-US"), levels = names(q2_fleet_col)),
      fish = dplyr::coalesce(fishing_hours, 0),
      stay_before_hours = as.numeric(difftime(departure_time, prev_arrival_time, units = "hours")),
      stay_after_hours = as.numeric(difftime(next_departure_time, arrival_time, units = "hours")),
      type = dplyr::case_when(
        is_port_departure & duration_hours < hop_max_hours & fish == 0 ~ "hop",
        fish > 0 ~ "fishing",
        chain & !is_port_departure & duration_hours < hop_max_hours & !is.na(stay_before_hours) &
          stay_before_hours <= stop_max_hours & dplyr::coalesce(prev_fishing_hours, 0) > 0 ~ "chained",
        TRUE ~ "no_fishing"),
      type_label = factor(q2_type_labels[type], levels = q2_type_labels),
      is_visit = type != "hop",
      effort_trip_id = dplyr::case_when(type %in% c("fishing", "no_fishing") ~ trip_id, type == "chained" ~ prev_trip_id),
      effort_coverage = dplyr::if_else(type == "chained", prev_coverage, coverage),
      last_lat = dplyr::if_else(type == "chained", prev_last_fishing_lat, last_fishing_lat),
      last_lon = dplyr::if_else(type == "chained", prev_last_fishing_lon, last_fishing_lon),
      effort_duration_days = dplyr::if_else(type == "chained", prev_duration_hours, duration_hours) / 24)
}

# Fishing hours per trip in exclusive area classes, from the overlapping layers (only add up within a layer):
# monuments, American Samoa sectors (South-east without Rose Atoll), other US EEZs = US EEZs - the rest,
# other EEZs and high seas from the region layer. The classes of a trip add up to its fishing hours.
q2_trip_area_classes <- function(effort) {
  a <- effort |>
    dplyr::group_by(trip_id, area_id) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop") |>
    tidyr::pivot_wider(names_from = area_id, values_from = h, values_fill = 0)
  g <- function(ids) { ids <- intersect(ids, names(a)); if (length(ids)) rowSums(a[, ids, drop = FALSE]) else 0 }
  ids <- names(a)
  w <- dplyr::tibble(
    trip_id = a$trip_id,
    `PIHMNM 50-200 nm` = g(grep("^PIHMNM-.*-expansion$", ids, value = TRUE)),
    `PIHMNM other areas` = g(grep("^PIHMNM-.*-core$", ids, value = TRUE)),
    `Rose Atoll` = g("RAMNM-RA-core"),
    `Papahānaumokuākea` = g(c("PMNM-PM-core", "PMNM-PM-expansion")),
    `American Samoa N` = g("AS-N"),
    `American Samoa C` = g("AS-C"),
    `American Samoa SE` = g("AS-SE") - g("RAMNM-RA-core"),
    us_total = g("REGION-US"),
    `Other EEZs` = g("REGION-OTHER"),
    `High seas` = g("REGION-HS"))
  w$`Other US EEZs` <- w$us_total - rowSums(w[, c("PIHMNM 50-200 nm", "PIHMNM other areas", "Rose Atoll",
                                                   "Papahānaumokuākea", "American Samoa N", "American Samoa C",
                                                   "American Samoa SE")])
  # Rounding and border positions: tiny negatives to 0
  out <- w |> dplyr::select(-us_total) |>
    tidyr::pivot_longer(-trip_id, names_to = "area_class", values_to = "fishing_hours") |>
    dplyr::mutate(fishing_hours = pmax(fishing_hours, 0), area_class = factor(area_class, levels = names(q2_class_col)))
  out
}

# Pre-arrival fishing hours per port visit and area class
q2_prearrival <- function(arrivals, classes) {
  arrivals |>
    dplyr::filter(is_visit, !is.na(effort_trip_id)) |>
    dplyr::select(trip_id, effort_trip_id, year, gear, fleet, flag, type) |>
    dplyr::inner_join(dplyr::rename(classes, effort_trip_id = trip_id), by = "effort_trip_id",
                      relationship = "many-to-many")
}

# Visits with fishing inside the monuments or their buffer areas before arriving (all layers of those areas)
q2_monument_visits <- function(arrivals, effort, reopening) {
  v <- dplyr::filter(arrivals, is_visit, !is.na(effort_trip_id)) |>
    dplyr::select(trip_id, effort_trip_id, ssvid, year, gear, fleet, flag, arrival_time)
  effort |>
    dplyr::filter(layer %in% c("monument", "buffer"), fishing_hours > 0) |>
    dplyr::group_by(effort_trip_id = trip_id, layer, area_id, area_status, in_reopening) |>
    dplyr::summarise(fishing_hours = sum(fishing_hours), first_fishing_time = min(first_fishing_time),
                     last_fishing_time = max(last_fishing_time), .groups = "drop") |>
    dplyr::inner_join(v, by = "effort_trip_id", relationship = "many-to-many") |>
    dplyr::arrange(area_id, arrival_time)
}

q2_year_levels <- function(x) as.character(sort(unique(as.integer(x))))

# ---- Figures (figures/report/) -------------------------------------------------------------------------

# Port visits of non-US vessels by flag (top flags per gear + other)
fig_q2_flags <- function(arrivals, path, top = 7) {
  v <- dplyr::filter(arrivals, is_visit, fleet == "Non-US") |> dplyr::mutate(flag = dplyr::coalesce(flag, "Unknown"))
  topf <- v |> dplyr::count(flag, sort = TRUE) |> dplyr::slice_head(n = top) |> dplyr::pull(flag)
  d <- v |> dplyr::mutate(flag = factor(dplyr::if_else(flag %in% topf, flag, "Other"), levels = c(topf, "Other"))) |>
    dplyr::count(year, gear, flag) |> dplyr::mutate(year = factor(year, levels = q2_year_levels(v$year)))
  pal <- stats::setNames(c(scales::hue_pal(l = 60, c = 70)(length(topf)), "#c5cacf"), c(topf, "Other"))
  p <- ggplot2::ggplot(d, ggplot2::aes(year, n, fill = flag)) + ggplot2::geom_col(width = 0.75) +
    ggplot2::facet_wrap(~gear, ncol = 1, scales = "free_y") + ggplot2::scale_fill_manual(values = pal, name = "Flag (ISO3)") +
    gg_year_axis() + ggplot2::labs(title = "Pago Pago Harbor: non-US fishing vessels arriving, by flag",
                                   x = NULL, y = "Arrivals") + gg_theme(13) + gg_bars_theme()
  gg_save(p, path, 12, 8)
}

# Pre-arrival fishing hours by area class, per year: gear (rows) x US / non-US (columns). share = TRUE: 100% bars
# Pre-arrival fishing hours per year, gear, fleet and area group, with fishing inside a monument or in the 0-50 km
# ring around it (effort area ids *-buf10/25/50) taken out of the area it lies in as its own group. Ring hours come
# out of the American Samoa EEZ (Rose Atoll), the other US EEZs (Howland and Baker, Kingman and Palmyra) or, for
# the rings outside the 200 nm boundary (Johnston, Jarvis, Wake, Papahānaumokuākea), the high seas first and then
# other EEZs. shortcut: that last split is per trip, not per position; intersect the rings with the regions in SQL
# if the high seas / other EEZ bars need to be exact.
q2_pre_groups <- function(pre, effort) {
  ring <- effort |> dplyr::filter(grepl("-buf", area_id)) |>
    dplyr::mutate(u = sub("-buf.*", "", area_id),
                  from = dplyr::case_when(u == "RAMNM-RA" ~ "r_as", u %in% c("PIHMNM-HB", "PIHMNM-PK") ~ "r_us", TRUE ~ "r_out")) |>
    dplyr::group_by(trip_id, from) |> dplyr::summarise(h = sum(fishing_hours), .groups = "drop") |>
    tidyr::pivot_wider(names_from = from, values_from = h, values_fill = 0)
  for (v in c("r_as", "r_us", "r_out")) if (!v %in% names(ring)) ring[[v]] <- 0
  ids <- setdiff(names(pre), c("area_class", "fishing_hours"))  # kept as they are (year, gear, fleet, port, ...)
  w <- pre |> tidyr::pivot_wider(names_from = area_class, values_from = fishing_hours, values_fill = 0) |>
    dplyr::left_join(ring, by = c(effort_trip_id = "trip_id")) |>
    dplyr::mutate(dplyr::across(c(r_as, r_us, r_out), ~ dplyr::coalesce(.x, 0)),
                  as = `American Samoa N` + `American Samoa C` + `American Samoa SE`,
                  r_as = pmin(r_as, as), r_us = pmin(r_us, `Other US EEZs`),
                  r_hs = pmin(r_out, `High seas`), r_oe = pmin(r_out - r_hs, `Other EEZs`))
  w |> dplyr::transmute(dplyr::across(dplyr::all_of(ids)),
                        `Monument or within 50 km` = `PIHMNM 50-200 nm` + `PIHMNM other areas` + `Rose Atoll` +
                          `Papahānaumokuākea` + r_as + r_us + r_hs + r_oe,
                        `American Samoa EEZ` = as - r_as, `Other US EEZs` = `Other US EEZs` - r_us,
                        `Other EEZs` = `Other EEZs` - r_oe, `High seas` = `High seas` - r_hs) |>
    tidyr::pivot_longer(-dplyr::all_of(ids), names_to = "area_group", values_to = "fishing_hours")
}
q2_group_mon_col <- c(`Monument or within 50 km` = "#c0392b", q2_group_col)

fig_q2_prearrival <- function(pre, effort, path, share = FALSE) {
  d <- q2_pre_groups(pre, effort) |>
    dplyr::group_by(year, gear, fleet, area_group) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop") |>
    dplyr::filter(h > 0) |>
    dplyr::mutate(area_group = factor(area_group, levels = names(q2_group_mon_col)),
                  year = factor(year, levels = q2_year_levels(pre$year)))
  p <- ggplot2::ggplot(d, ggplot2::aes(year, if (share) h else h / 1000, fill = area_group)) +
    ggplot2::geom_col(width = 0.75, position = if (share) "fill" else "stack") +
    ggplot2::facet_grid(gear ~ fleet, scales = "free_y") +
    ggplot2::scale_fill_manual(values = q2_group_mon_col, name = NULL, drop = TRUE) +
    (if (share) ggplot2::scale_y_continuous(labels = scales::percent) else NULL) +
    gg_year_axis() +
    ggplot2::labs(title = sprintf("Where vessels fished before arriving at Pago Pago: %s, per year of arrival",
                                  if (share) "share of fishing hours" else "fishing hours"),
                  subtitle = "Fishing on the trip that ended at Pago Pago, inside the WCPFC Convention Area.\nFishing inside a monument or within 50 km of it is shown on its own, out of the area it lies in",
                  x = NULL, y = if (share) "Share of fishing hours" else "Thousand fishing hours") +
    gg_theme(13) + gg_bars_theme() + ggplot2::guides(fill = ggplot2::guide_legend(nrow = 1))
  gg_save(p, path, 15, 9)
}


# Stacked US / non-US columns per year, one panel per gear, with the US and non-US shares in the fleet colours, each just
# above its own part of the column (US above the blue part, inside the grey one, non-US above the whole column).
# d: year, gear, fleet, h (the value). Shares only for columns with min_total+, and a share that rounds to 0% is not
# labelled (it would sit on top of the other one).
q2_us_share_bars <- function(d, years, min_total, title, subtitle, ylab, path) {
  d <- dplyr::mutate(d, year = factor(year, levels = years))
  lab <- d |> dplyr::group_by(year, gear) |>
    dplyr::summarise(total = sum(h), non_us = sum(h[fleet == "Non-US"]), .groups = "drop") |>
    dplyr::filter(total >= min_total) |>
    dplyr::mutate(us = total - non_us, non_us_lab = scales::percent(non_us / total, accuracy = 1),
                  us_lab = scales::percent(1 - non_us / total, accuracy = 1)) |>
    # when the grey part is too thin for two labels (< 8% of the panel's tallest column), the US label goes inside the
    # top of the blue part, in white
    dplyr::group_by(gear) |> dplyr::mutate(us_inside = non_us < 0.08 * max(total) & non_us_lab != "0%") |> dplyr::ungroup()
  p <- ggplot2::ggplot(d, ggplot2::aes(year, h)) +
    # US at the bottom of each column, non-US on top
    ggplot2::geom_col(ggplot2::aes(fill = fleet), width = 0.75, position = ggplot2::position_stack(reverse = TRUE)) +
    ggplot2::geom_text(data = dplyr::filter(lab, non_us_lab != "0%"), ggplot2::aes(year, total, label = non_us_lab),
                       vjust = -0.4, size = 3.4, fontface = "bold", colour = q2_fleet_col[["Non-US"]]) +
    ggplot2::geom_text(data = dplyr::filter(lab, us_lab != "0%", !us_inside), ggplot2::aes(year, us, label = us_lab),
                       vjust = -0.4, size = 3.4, fontface = "bold", colour = q2_fleet_col[["US"]]) +
    ggplot2::geom_text(data = dplyr::filter(lab, us_lab != "0%", us_inside), ggplot2::aes(year, us, label = us_lab),
                       vjust = 1.4, size = 3.4, fontface = "bold", colour = "white") +
    ggplot2::facet_wrap(~gear, ncol = 1, scales = "free_y") +
    ggplot2::scale_fill_manual(values = q2_fleet_col, name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::comma, expand = ggplot2::expansion(mult = c(0, 0.12))) + gg_year_axis() +
    ggplot2::labs(title = title, subtitle = subtitle, x = NULL, y = ylab) + gg_theme(13) + gg_bars_theme()
  gg_save(p, path, 12, 8)
}

# Fishing before arriving at Pago Pago, US vs non-US, per year: all areas together, one panel per gear (fishing hours)
fig_q2_foreign_share_total <- function(pre, path, min_hours = 100) {
  d <- pre |> dplyr::filter(gear != "Other purse seine") |>
    dplyr::mutate(gear = droplevels(gear)) |>
    dplyr::group_by(year, gear, fleet) |>
    dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  q2_us_share_bars(d, q2_year_levels(pre$year), min_hours,
                   title = "Fishing before arriving at Pago Pago: US and non-US vessels",
                   subtitle = sprintf("Fishing hours on the trips ending at Pago Pago (all areas, inside WCPFC), per year of arrival. Labels: share of US and non-US fishing hours (years with %s+ hours)", min_hours),
                   ylab = "Fishing hours", path = path)
}

# Vessels fishing before arriving at Pago Pago, US vs non-US, per year: distinct vessels (MMSI) with at least one port
# visit that year after a trip with fishing (types fishing and chained), the same visits as the fishing hours figure.
# One panel per gear.
fig_q2_vessels_share <- function(arrivals, path) {
  v <- dplyr::filter(arrivals, is_visit, type %in% c("fishing", "chained"), gear != "Other purse seine")
  d <- v |> dplyr::mutate(gear = droplevels(gear)) |>
    dplyr::group_by(year, gear, fleet) |>
    dplyr::summarise(h = dplyr::n_distinct(ssvid), .groups = "drop")
  q2_us_share_bars(d, q2_year_levels(v$year), 1,
                   title = "Vessels fishing before arriving at Pago Pago: US and non-US",
                   subtitle = "Distinct vessels (MMSI) arriving at Pago Pago in the year with fishing (inside WCPFC) on the trip. Labels: share of US and non-US vessels",
                   ylab = "Vessels", path = path)
}


# Arrivals by type, and the share of port visits whose fishing trip has AIS positions for at least half its time
fig_q2_types_coverage <- function(arrivals, path, min_coverage = 0.5) {
  yl <- q2_year_levels(arrivals$year)
  d1 <- arrivals |> dplyr::count(year, gear, fleet, type_label) |> dplyr::mutate(year = factor(year, levels = yl))
  p1 <- ggplot2::ggplot(d1, ggplot2::aes(year, n, fill = type_label)) + ggplot2::geom_col(width = 0.75) +
    ggplot2::facet_grid(gear ~ fleet, scales = "free_y") + ggplot2::scale_fill_manual(values = q2_type_col, name = NULL) +
    gg_year_axis() + ggplot2::labs(title = "Arrivals at Pago Pago by trip type", x = NULL, y = "Arrivals") +
    gg_theme(12) + gg_bars_theme() + ggplot2::guides(fill = ggplot2::guide_legend(nrow = 2))
  d2 <- arrivals |> dplyr::filter(is_visit, type != "no_fishing") |>
    dplyr::group_by(year, gear, fleet) |>
    dplyr::summarise(n = dplyr::n(), good = mean(dplyr::coalesce(effort_coverage, 0) >= min_coverage),
                     med = stats::median(dplyr::coalesce(effort_coverage, 0)), .groups = "drop") |>
    dplyr::mutate(year = factor(year, levels = yl))
  p2 <- ggplot2::ggplot(d2, ggplot2::aes(year, med, colour = fleet, group = fleet)) +
    ggplot2::geom_line(linewidth = 0.8) + ggplot2::geom_point(ggplot2::aes(size = n)) +
    ggplot2::facet_wrap(~gear, ncol = 1) + ggplot2::scale_colour_manual(values = q2_fleet_col, name = NULL) +
    ggplot2::scale_size_area(max_size = 4, name = "Arrivals") +
    ggplot2::scale_y_continuous(labels = scales::percent, limits = c(0, 1)) + gg_year_axis() +
    ggplot2::labs(title = "AIS coverage of the fishing trips", subtitle = "Median share of trip time with AIS positions (inside WCPFC)",
                  x = NULL, y = "Median coverage") + gg_theme(12)
  p <- patchwork::wrap_plots(p1, p2, nrow = 1, widths = c(1.6, 1))
  gg_save(p, path, 18, 9)
}

# Mean AIS coverage (hours with positions / trip hours, departure to arrival) of every longline and purse seine
# trip arriving at Pago Pago, with or without fishing, per year, US and non-US. Trips without positions count as 0.
fig_q2_coverage <- function(arrivals, path) {
  d <- arrivals |> dplyr::filter(is_visit, gear %in% c("Drifting longline", "Tuna purse seine")) |>
    dplyr::mutate(cov = dplyr::coalesce(pmin(coverage, 1), 0)) |>
    dplyr::group_by(year, gear, fleet) |> dplyr::summarise(cov = mean(cov), .groups = "drop") |>
    dplyr::mutate(year = factor(year, levels = q2_year_levels(arrivals$year)), gear = droplevels(factor(gear)))
  p <- ggplot2::ggplot(d, ggplot2::aes(year, cov, colour = fleet, group = fleet)) +
    ggplot2::geom_line(linewidth = 0.8) + ggplot2::geom_point(size = 2.3) +
    ggplot2::facet_wrap(~gear) + ggplot2::scale_colour_manual(values = q2_fleet_col, name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::percent, limits = c(0, 1), breaks = seq(0, 1, 0.2)) + gg_year_axis() +
    ggplot2::labs(x = NULL, y = "Mean AIS coverage of trip time") + gg_theme(12) +
    ggplot2::theme(legend.position = "bottom", axis.text.x = ggplot2::element_text(size = 8.5))
  gg_save(p, path, 14, 6.5)
}

# ---- Where the vessels arriving at Pago Pago fished: grid maps and US / non-US overlap -------------------------

q2_periods <- c(`2015-2019` = 2019, `2020-2023` = 2023, `2024-Sep 2026` = 2026)
q2_period_of <- function(y) factor(names(q2_periods)[vapply(as.integer(y), function(z) which(z <= q2_periods)[1], 1L)],
                                   levels = names(q2_periods))

# Grid rows (trip x 0.1 deg cell x month) of the trips holding the pre-arrival fishing of an arrival (types fishing and
# chained), with the arrival's gear and fleet. year / period = when the fishing happened (month of the position).
q2_grid_prep <- function(grid, arrivals) {
  a <- arrivals |> dplyr::filter(is_visit, type %in% c("fishing", "chained"), gear != "Other purse seine") |>
    dplyr::distinct(effort_trip_id, gear, fleet) |> dplyr::mutate(gear = droplevels(gear))
  grid |> dplyr::inner_join(a, by = c(trip_id = "effort_trip_id")) |>
    dplyr::mutate(year = substr(month, 1, 4), period = q2_period_of(year), lon = lon_bin, lat = lat_bin, h = fishing_hours)
}

# Map extent around the fishing of one gear (cells holding 99% of the hours), in the map projection
# min_east: east edge at least at this longitude (0-360), e.g. to leave room for a legend east of the WCPFC edge
q2_map_ext <- function(cells, crs, pad = 2, min_east = NULL) {
  lon <- cells$lon %% 360; w <- cells$h
  q <- function(v, p) { o <- order(v); v[o][which(cumsum(w[o]) / sum(w) >= p)[1]] }
  xl <- c(q(lon, 0.005), q(lon, 0.995)) + c(-pad, pad); yl <- c(q(cells$lat, 0.005), q(cells$lat, 0.995)) + c(-pad, pad)
  if (!is.null(min_east)) xl[2] <- max(xl[2], min_east)
  xl[xl > 180] <- xl[xl > 180] - 360
  gg_ext(xl, yl, crs)
}

# Fishing hours per 0.1 deg cell before arriving at Pago Pago, one gear, whole period, one map:
# non-US cells in an orange scale, US cells in a blue scale; in cells fished by both, the fleet with fewer hours on top. Continuous pseudo-log scales
# (linear near 0, log above `sigma` hours) as in the public comment maps, both capped at the same percentile of cell
# hours (cap_q; values above it in the top colour, labelled "cap+").
# Legend: the two vertical colour bars side by side, the boundary key right below them, all in the gap east of the
# WCPFC edge (150 W, north of 4 S), outside the study area. The map reaches at least 125 W, and further north if the
# gap is too short for the legend.
q2_oranges <- c("#fde5cc", "#fbc794", "#f6a35a", "#e8812c", "#c4621a", "#93460f", "#5e2c08")
fig_q2_grid_map <- function(g, gear_label, areas_all, wcpfc, high_seas, land, path, sigma = 5, cap_q = 0.99,
                            width = 14, panel_w = 13.1, res = 0.1) {
  crs <- gg_crs(lat_ts = 0, lon_0 = 180)
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  d <- g |> dplyr::filter(gear == gear_label) |>
    dplyr::mutate(lon = floor(round(lon / res, 6)) * res, lat = floor(round(lat / res, 6)) * res) |>
    dplyr::group_by(fleet, lon, lat) |> dplyr::summarise(h = sum(h), .groups = "drop")
  e <- q2_map_ext(d, crs, min_east = 235)
  cs <- gg_cell_size(res, crs, pad = 1)
  cells <- gg_cells(d, res, crs, 1)
  cap <- signif(stats::quantile(cells$v[cells$v > 0], cap_q), 1)
  tr <- scales::pseudo_log_trans(sigma = sigma, base = 10)
  dec <- c(10, 100, 1000, 10000); br <- c(0, dec[dec < cap * 0.6], cap)
  lab <- function(x) ifelse(abs(x - cap) < 1e-9, paste0(scales::comma(x), "+"), scales::comma(x))
  bar <- function(title, order) ggplot2::guide_colourbar(
    title = title, title.position = "top", direction = "vertical", order = order, position = "right",
    barheight = grid::unit(8, "lines"), barwidth = grid::unit(0.8, "lines"),
    theme = ggplot2::theme(legend.frame = ggplot2::element_rect(colour = "black", linewidth = 0.3),
                           legend.ticks = ggplot2::element_line(colour = "black", linewidth = 0.3)))
  fill <- function(cols, title, order) ggplot2::scale_fill_gradientn(
    colours = cols, limits = c(0, cap), oob = scales::squish, transform = tr, breaks = br, labels = lab,
    guide = bar(title, order))
  yrs <- range(as.integer(g$year))
  pp <- gg_proj(-170.69, -14.28, crs)
  gap <- gg_proj(-150, -4, crs)[1, ]                   # south-west corner of the gap east of the WCPFC edge
  theme_leg <- ggplot2::theme(
    legend.position = "bottom", legend.box = "horizontal", legend.box.just = "top",
    legend.background = ggplot2::element_blank(), legend.box.background = ggplot2::element_blank(),
    legend.title = ggplot2::element_text(size = 10.5), legend.text = ggplot2::element_text(size = 9.5),
    legend.margin = ggplot2::margin(0, 0, 0, 0), legend.box.margin = ggplot2::margin(0, 0, 0, 0))
  # colour of each cell computed here (same mapping as the legend scales), so all cells go in one layer drawn in
  # decreasing order of hours: where both fleets fished a cell, the fleet with fewer hours is drawn on top
  col_of <- function(v, cols) scales::gradient_n_pal(cols)(scales::rescale(tr$transform(pmin(v, cap)), from = tr$transform(c(0, cap))))
  cells <- cells |> dplyr::mutate(col = ifelse(fleet == "US", col_of(v, gg_blues), col_of(v, q2_oranges))) |>
    dplyr::arrange(dplyr::desc(v))
  # off-map points that only carry the two colour bars of the legend
  key <- data.frame(x = e$x[1] - 10 * diff(e$x), y = e$y[1] - 10 * diff(e$y), v = c(0, cap))
  build <- function(e) ggplot2::ggplot() + gg_ocean(L) +
    ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = col), width = cs[1], height = cs[2]) +
    ggplot2::scale_fill_identity(guide = "none") +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = key, ggplot2::aes(x, y, fill = v)) + fill(q2_oranges, "Non-US\nvessels", 2) +
    ggnewscale::new_scale_fill() +
    ggplot2::geom_tile(data = key, ggplot2::aes(x, y, fill = v)) + fill(gg_blues, "US\nvessels", 1) +
    gg_lines(L, e, sectors = TRUE, nrow = 6, mon_names = FALSE) +
    ggplot2::annotate("point", x = pp[1, 1], y = pp[1, 2], shape = 24, size = 2.8, fill = "black", colour = "white") +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::labs(title = sprintf("%s: where the vessels arriving at Pago Pago (triangle) fished before arriving, %d-Sep %d", gear_label, yrs[1], yrs[2]),
                  subtitle = sprintf("Apparent fishing hours per %s° cell, all years together, on the trips ending at Pago Pago (or the trip before a short stop at another port), inside WCPFC. Where both fleets fished a cell, the fleet with fewer hours is drawn on top", format(res)),
                  x = NULL, y = NULL) + gg_theme(12) + theme_leg
  # legend grobs: colour bars (right box) and boundary key (bottom box), stacked and anchored top-left
  gt <- ggplot2::ggplotGrob(build(e))
  box <- function(nm) gt$grobs[[which(gt$layout$name == nm)]]
  size <- function(gb) c(w = grid::convertWidth(sum(gb$widths), "in", valueOnly = TRUE),
                         h = grid::convertHeight(sum(gb$heights), "in", valueOnly = TRUE))
  b1 <- box("guide-box-right"); b2 <- box("guide-box-bottom"); s1 <- size(b1); s2 <- size(b2)
  left <- function(gb, s, y) grid::grobTree(gb, vp = grid::viewport(x = 0, y = y, just = c(0, 1),
                                                                     width = grid::unit(s[["w"]], "in"), height = grid::unit(s[["h"]], "in")))
  sp <- 0.15                                            # inches between the bars and the key
  leg <- grid::grobTree(left(b1, s1, grid::unit(1, "npc")),
                        left(b2, s2, grid::unit(1, "npc") - grid::unit(s1[["h"]] + sp, "in")))
  # make the gap tall enough for the legend (data units per inch from the panel width)
  per_in <- diff(e$x) / panel_w; pad <- 0.15 * per_in
  e$y[2] <- max(e$y[2], gap[2] + (s1[["h"]] + sp + s2[["h"]] + 0.3) * per_in)
  p <- build(e) + ggplot2::theme(legend.position = "none") +
    ggplot2::annotation_custom(leg, xmin = gap[1] + pad, xmax = e$x[2], ymin = gap[2], ymax = e$y[2] - pad)
  # figure height follows the map aspect (panel ~panel_w in wide, plus ~1.1 in of titles and axis)
  gg_save(p, path, width, min(16, panel_w * diff(e$y) / diff(e$x) + 1.1))
}

# Cells fished by US only, non-US only or both, whole period together (1 deg cells), one panel per gear
fig_q2_overlap_map <- function(g, areas_all, wcpfc, high_seas, land, path, res = 1, min_hours = 1) {
  crs <- gg_crs(lat_ts = 0, lon_0 = 180)
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  d <- g |> dplyr::mutate(lon = floor(round(lon / res, 6)) * res, lat = floor(round(lat / res, 6)) * res) |>
    dplyr::group_by(gear, lon, lat) |>
    dplyr::summarise(us = sum(h[fleet == "US"]), non_us = sum(h[fleet == "Non-US"]), .groups = "drop") |>
    dplyr::mutate(who = factor(dplyr::case_when(us >= min_hours & non_us >= min_hours ~ "Both",
                                                us >= min_hours ~ "US only", non_us >= min_hours ~ "Non-US only"),
                               levels = c("US only", "Non-US only", "Both"))) |>
    dplyr::filter(!is.na(who))
  e <- q2_map_ext(dplyr::mutate(d, h = us + non_us), crs)
  cs <- gg_cell_size(res, crs, pad = 1)
  cells <- gg_cells(dplyr::mutate(d, h = 1), res, crs, 1)
  pp <- gg_proj(-170.69, -14.28, crs)
  yrs <- range(as.integer(g$year))
  p <- ggplot2::ggplot() + gg_ocean(L) +
    ggplot2::geom_tile(data = cells, ggplot2::aes(x, y, fill = who), width = cs[1], height = cs[2], alpha = 0.85) +
    ggplot2::scale_fill_manual(values = c(`US only` = q2_fleet_col[["US"]], `Non-US only` = q2_fleet_col[["Non-US"]],
                                          Both = "#c0392b"), name = NULL, guide = ggplot2::guide_legend(order = 1)) +
    gg_lines(L, e, sectors = TRUE, nrow = 2) +
    ggplot2::annotate("point", x = pp[1, 1], y = pp[1, 2], shape = 24, size = 2.4, fill = "black", colour = "white") +
    ggplot2::facet_wrap(~gear, nrow = 1) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::labs(title = "Where US and non-US vessels arriving at Pago Pago fished: separate or shared grounds",
                  subtitle = sprintf("%s° cells with %s+ fishing hours in %d-Sep %d (all years together) by US vessels only, non-US vessels only, or both", res, min_hours, yrs[1], yrs[2]),
                  x = NULL, y = NULL) + gg_theme(12) + ggplot2::theme(legend.box = "vertical")
  # figure height follows the map aspect (2 columns of ~7.6 in, plus ~2.8 in of titles and legends)
  asp <- diff(e$y) / diff(e$x)
  gg_save(p, path, 16, min(12, 7.6 * asp + 2.8))
}

# Overlap over time, per gear and year of fishing (1 deg cells x month): share of US fishing hours in cell-months where
# non-US vessels also fished (and the reverse), and Schoener's D between the US and non-US distributions over the
# 1 deg cells of the year (0 = no shared cells, 1 = the same distribution)



# Shared 1 deg cells (both fleets 1+ h, all years together, as in the overlap map), with each 0.1 deg cell assigned to
# US EEZs / other EEZs / high seas by its centre (region layer of the analysis areas). One row per gear x fleet x area
# x shared (TRUE: in a shared cell).
q2_shared_by_region <- function(g, areas_all, res = 1, min_hours = 1) {
  reg <- areas_all[areas_all$layer == "region", ] |> dplyr::select(area_id) |> sf::st_transform(4326)
  g1 <- g |> dplyr::mutate(lon1 = floor(round(lon / res, 6)) * res, lat1 = floor(round(lat / res, 6)) * res)
  shared <- g1 |> dplyr::group_by(gear, lon1, lat1) |>
    dplyr::summarise(us = sum(h[fleet == "US"]), non_us = sum(h[fleet == "Non-US"]), .groups = "drop") |>
    dplyr::filter(us >= min_hours, non_us >= min_hours) |> dplyr::select(gear, lon1, lat1) |> dplyr::mutate(shared = TRUE)
  x <- g1 |> dplyr::left_join(shared, by = c("gear", "lon1", "lat1")) |> dplyr::mutate(shared = dplyr::coalesce(shared, FALSE)) |>
    dplyr::group_by(gear, fleet, shared, lon, lat) |> dplyr::summarise(h = sum(h), .groups = "drop")
  pts <- dplyr::distinct(x, lon, lat) |> dplyr::mutate(lo = ((lon + 0.05 + 180) %% 360) - 180, la = lat + 0.05) |>
    sf::st_as_sf(coords = c("lo", "la"), crs = 4326)
  j <- sf::st_drop_geometry(sf::st_join(pts, reg, join = sf::st_intersects))
  lab <- c(`REGION-US` = "US EEZs", `REGION-OTHER` = "Other EEZs", `REGION-HS` = "High seas")
  x |> dplyr::left_join(j, by = c("lon", "lat")) |>
    dplyr::mutate(area = factor(unname(lab[area_id]), levels = c("US EEZs", "Other EEZs", "High seas"))) |>
    dplyr::group_by(gear, fleet, area, shared) |> dplyr::summarise(h = sum(h), .groups = "drop") |>
    dplyr::mutate(fleet = factor(fleet, levels = c("US", "Non-US")))
}

# Table: for each gear x fleet x area, % of the fleet's total fishing hours in the area, and % in shared cells there.
# Written as CSV, returns the path.
# Share of each fleet's fishing before arriving at Pago Pago in the 0-50 km ring around each monument (the 10, 25
# and 50 km bands together, outside the monument), formatted as text: "-" no fishing, "<0.01%" below 0.005%.
tab_q2_rings <- function(effort, pre, path) {
  nm <- c(`PIHMNM-JO` = "Johnston", `PIHMNM-JV` = "Jarvis", `PIHMNM-WK` = "Wake", `PIHMNM-HB` = "Howland and Baker",
          `PIHMNM-PK` = "Kingman and Palmyra", `RAMNM-RA` = "Rose Atoll", `PMNM-PM` = "Papahānaumokuākea")
  cols <- c("Drifting longline US", "Drifting longline Non-US", "Tuna purse seine US", "Tuna purse seine Non-US")
  k <- dplyr::distinct(pre, effort_trip_id, gear, fleet)
  tot <- pre |> dplyr::group_by(gear, fleet) |> dplyr::summarise(tot = sum(fishing_hours), .groups = "drop")
  r <- effort |> dplyr::filter(grepl("-buf", area_id)) |>
    dplyr::inner_join(k, by = c(trip_id = "effort_trip_id")) |>
    dplyr::mutate(Monument = unname(nm[sub("-buf.*", "", area_id)])) |>
    dplyr::group_by(Monument, gear, fleet) |> dplyr::summarise(h = sum(fishing_hours), .groups = "drop")
  r <- dplyr::bind_rows(r, r |> dplyr::group_by(gear, fleet) |> dplyr::summarise(h = sum(h), .groups = "drop") |>
                          dplyr::mutate(Monument = "All monuments")) |>
    dplyr::left_join(tot, by = c("gear", "fleet")) |>
    dplyr::mutate(pct = 100 * h / tot, col = paste(gear, fleet),
                  v = dplyr::case_when(h <= 0 ~ "-", pct < 0.005 ~ "<0.01%", TRUE ~ sprintf("%.2f%%", pct)))
  t <- tidyr::expand_grid(Monument = c(unname(nm), "All monuments"), col = cols) |>
    dplyr::left_join(dplyr::select(r, Monument, col, v), by = c("Monument", "col")) |>
    dplyr::mutate(v = dplyr::coalesce(v, "-")) |>
    tidyr::pivot_wider(names_from = col, values_from = v)
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  readr::write_csv(t, path)
  path
}

tab_q2_overlap_regions <- function(s, path) {
  t <- s |> dplyr::filter(!is.na(area)) |> dplyr::group_by(gear, fleet) |> dplyr::mutate(tot = sum(h)) |>
    dplyr::group_by(gear, fleet, area, tot) |>
    dplyr::summarise(hours = sum(h), shared_hours = sum(h[shared]), .groups = "drop") |>
    dplyr::mutate(pct_of_fleet = round(100 * hours / tot, 1), shared_pct_of_fleet = round(100 * shared_hours / tot, 1)) |>
    dplyr::select(gear, fleet, area, pct_of_fleet, shared_pct_of_fleet) |>
    dplyr::arrange(gear, fleet, area)
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  readr::write_csv(t, path)
  path
}

# Trips with fishing ending at Pago Pago (arrivals of type fishing or chained), US vs non-US, per year (same layout as Q2.1)
fig_q2_trips_share <- function(arrivals, path) {
  v <- dplyr::filter(arrivals, is_visit, type %in% c("fishing", "chained"), gear != "Other purse seine")
  d <- v |> dplyr::mutate(gear = droplevels(gear)) |>
    dplyr::group_by(year, gear, fleet) |>
    dplyr::summarise(h = dplyr::n_distinct(trip_id), .groups = "drop")
  q2_us_share_bars(d, q2_year_levels(v$year), 1,
                   title = "Fishing trips arriving at Pago Pago: US and non-US",
                   subtitle = "Trips ending at Pago Pago with fishing (inside WCPFC) on the trip, per year of arrival. Labels: share of US and non-US trips",
                   ylab = "Trips", path = path)
}

# Combined figure (report chapter 2): vessels, fishing trips and apparent fishing hours arriving at Pago Pago per year,
# US (bottom) and non-US (top), drifting longline (left) and tuna purse seine (right). Labels: US and non-US shares
# (fishing hours only in years with min_hours or more). Same data as fig_q2_vessels_share(), fig_q2_trips_share() and
# fig_q2_foreign_share_total().
fig_q2_us_nonus <- function(arrivals, pre, path, min_hours = 100) {
  v <- dplyr::filter(arrivals, is_visit, type %in% c("fishing", "chained"), gear != "Other purse seine")
  meas <- c("Vessels", "Trips", "Apparent fishing hours")
  d <- dplyr::bind_rows(
    dplyr::summarise(v, h = dplyr::n_distinct(ssvid), .by = c(year, gear, fleet)) |> dplyr::mutate(measure = meas[1]),
    dplyr::summarise(v, h = dplyr::n_distinct(trip_id), .by = c(year, gear, fleet)) |> dplyr::mutate(measure = meas[2]),
    dplyr::filter(pre, gear != "Other purse seine") |>
      dplyr::summarise(h = sum(fishing_hours), .by = c(year, gear, fleet)) |> dplyr::mutate(measure = meas[3])) |>
    dplyr::mutate(gear = droplevels(factor(gear)), measure = factor(measure, levels = meas),
                  year = factor(year, levels = q2_year_levels(v$year)))
  lab <- d |> dplyr::group_by(measure, year, gear) |>
    dplyr::summarise(total = sum(h), non_us = sum(h[fleet == "Non-US"]), .groups = "drop") |>
    dplyr::filter(total >= ifelse(measure == meas[3], min_hours, 1)) |>
    dplyr::mutate(us = total - non_us, non_us_lab = scales::percent(non_us / total, accuracy = 1),
                  us_lab = scales::percent(1 - non_us / total, accuracy = 1)) |>
    # when the non-US part is too thin for two labels, the US label goes inside the top of the US part, in white
    dplyr::group_by(measure, gear) |> dplyr::mutate(us_inside = non_us < 0.08 * max(total) & non_us_lab != "0%") |> dplyr::ungroup()
  txt <- function(data, y, vjust, colour) ggplot2::geom_text(data = data, ggplot2::aes(year, .data[[y]], label = .data[[if (y == "total") "non_us_lab" else "us_lab"]]),
                                                            vjust = vjust, size = 2.9, fontface = "bold", colour = colour)
  # one panel per measure and gear, each with its own y scale (patchwork), gears as column titles on the top row
  gears <- levels(d$gear)
  panel <- function(m, g) {
    k <- function(x) dplyr::filter(x, measure == m, gear == g)
    ggplot2::ggplot(k(d), ggplot2::aes(year, h)) +
      ggplot2::geom_col(ggplot2::aes(fill = fleet), width = 0.75, position = ggplot2::position_stack(reverse = TRUE)) +
      txt(dplyr::filter(k(lab), non_us_lab != "0%"), "total", -0.4, q2_fleet_col[["Non-US"]]) +
      txt(dplyr::filter(k(lab), us_lab != "0%", !us_inside), "us", -0.4, q2_fleet_col[["US"]]) +
      txt(dplyr::filter(k(lab), us_lab != "0%", us_inside), "us", 1.4, "white") +
      ggplot2::scale_fill_manual(values = q2_fleet_col, name = NULL, drop = FALSE) +
      ggplot2::scale_y_continuous(labels = scales::comma, expand = ggplot2::expansion(mult = c(0, 0.14))) + gg_year_axis() +
      ggplot2::labs(title = if (m == meas[1]) g else NULL, x = NULL, y = if (g == gears[1]) m else NULL) +
      gg_theme(12) + gg_bars_theme() +
      ggplot2::theme(axis.text.x = ggplot2::element_text(size = 8.5),
                     plot.title = ggplot2::element_text(face = "bold", size = 13, hjust = 0.5))
  }
  p <- patchwork::wrap_plots(unlist(lapply(meas, function(m) lapply(gears, function(g) panel(m, g))), recursive = FALSE),
                             ncol = 2, guides = "collect") & ggplot2::theme(legend.position = "bottom")
  gg_save(p, path, 14, 11)
}
