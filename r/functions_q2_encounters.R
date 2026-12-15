# Q2 fish carriers and Q3 potential transshipment: encounters at sea of the fleet, and the trips of the vessels ------
# Inputs: raw downloads of pipeline 02
#   encounters.csv               sql/pihcmnm_encounters.sql, one row per encounter x fleet vessel (no fishing gear)
#   encounter_vessel_trips.csv   sql/pihcmnm_encounter_vessel_trips.sql, all trips of the vessels in those encounters
#   q2_pago_pago_trips_all_vessels.csv   sql/q2_port_trips_all_vessels.sql, trips of any vessel at Pago Pago
# Classification here (not in SQL):
#   - only encounters inside the WCPFC Convention Area (the SQL keeps its bounding box)
#   - partner group from GFW's vessel class of the partner that year: carrier, bunker or tanker, fishing vessel
#     (our fleet or any other fishing class), other or unknown
#   - location: one exclusive class per encounter (monument > American Samoa EEZ > other US EEZs > high seas >
#     other EEZs), plus "within 50 km of a monument" (the buffer rings, outside the monuments)
#   - next port of each vessel: the arrival port of its trip that contains the encounter (shortest trip if one MMSI
#     has overlapping trips), and whether the vessel arrived at Pago Pago within `pp_days` days after the encounter
# An encounter does not confirm a transshipment, and a port arrival does not confirm a landing.

enc_fishing_classes <- c("drifting_longlines", "set_longlines", "fishing", "purse_seines", "tuna_purse_seines",
                         "other_purse_seines", "trawlers", "squid_jigger", "fixed_gear", "driftnets", "set_gillnets",
                         "pole_and_line", "trollers", "pots_and_traps", "seiners", "dredge_fishing", "other_seines")
enc_group_col <- c(Carrier = "#c0392b", `Bunker or tanker` = "#4f5862", `Fishing vessel` = "#7fb1ee",
                   `Other or unknown` = "#c5cacf")
enc_fleet_levels <- c("Non-US longline", "US longline", "Non-US purse seine", "US purse seine")
enc_loc_levels <- c("Inside a monument", "American Samoa EEZ", "Other US EEZs", "Other EEZs", "High seas")
# Port regions for where carriers came from (by the port's country)
enc_port_region <- function(iso3) dplyr::case_when(
  iso3 %in% "ASM" ~ "Pago Pago",
  iso3 %in% c("KIR", "FSM", "MHL", "SLB", "PNG", "FJI", "TUV", "PYF", "WSM", "TON", "VUT", "NRU", "PLW", "COK", "NCL",
              "NIU", "WLF", "TKL") ~ "Pacific Island ports",
  iso3 %in% c("THA", "KOR", "CHN", "TWN", "JPN", "SGP", "PHL", "IDN", "VNM", "MYS", "HKG") ~ "Asian ports",
  iso3 %in% c("PAN", "ECU", "MEX", "PER", "COL", "CHL", "SLV", "GTM", "CRI", "NIC", "USA", "CAN") ~ "Ports in the Americas",
  TRUE ~ "Other ports")
enc_region_col <- c(`Pacific Island ports` = "#2a6fc4", `Asian ports` = "#e07b39", `Ports in the Americas` = "#8e5aa8",
                    `Pago Pago` = "#a68a63", `Other ports` = "#c5cacf")

read_encounters_csv <- function(path) {
  readr::read_csv(path, show_col_types = FALSE, guess_max = 1e5, col_types = readr::cols(
    encounter_id = "c", fleet_vessel_id = "c", fleet_ssvid = "c", partner_vessel_id = "c", partner_ssvid = "c",
    fleet_flag = "c", partner_flag = "c", fleet_class = "c", partner_class = "c", monument_area_id = "c",
    buffer_area_id = "c", eez_area_id = "c", as_sector_area_id = "c", region_area_id = "c",
    start_time = "T", end_time = "T", is_published = "l", in_reopening_dates = "l", partner_in_fleet = "l",
    .default = "d"))
}

# Trip of each vessel containing each encounter (departure <= start, arrival >= end): shortest if several
enc_containing_trip <- function(e, trips, ssvid_col) {
  t <- dplyr::select(trips, ssvid, trip_id, departure_time, arrival_time, duration_hours, departure_port,
                     departure_iso3, arrival_port, arrival_iso3)
  dplyr::inner_join(dplyr::select(e, row, ssvid = dplyr::all_of(ssvid_col), start_time, end_time), t,
                    dplyr::join_by(ssvid, start_time >= departure_time, end_time <= arrival_time)) |>
    dplyr::group_by(row) |> dplyr::slice_min(duration_hours, n = 1, with_ties = FALSE) |> dplyr::ungroup() |>
    dplyr::select(row, trip_id, departure_port, departure_iso3, arrival_time, arrival_port, arrival_iso3)
}

# Encounters inside WCPFC with fleet / partner groups, location class and each vessel's next port
prep_encounters <- function(enc, wcpfc, trips, port_label = "PAGO PAGO HARBOR", pp_days = 30) {
  pts <- sf::st_as_sf(dplyr::select(enc, lon, lat), coords = c("lon", "lat"), crs = 4326)
  in_wc <- lengths(sf::st_intersects(pts, sf::st_transform(sf::st_union(wcpfc), 4326))) > 0
  e <- enc[in_wc, ] |>
    dplyr::mutate(
      row = dplyr::row_number(),
      year = as.integer(format(start_time, "%Y")),
      fleet_us = fleet_flag %in% "USA",
      gear = dplyr::if_else(fleet_class == "drifting_longlines", "longline", "purse seine"),
      fleet_group = factor(paste(dplyr::if_else(fleet_us, "US", "Non-US"), gear), levels = enc_fleet_levels),
      partner_group = factor(dplyr::case_when(
        partner_class %in% "carrier" ~ "Carrier",
        partner_class %in% c("bunker", "tanker") ~ "Bunker or tanker",
        partner_in_fleet | partner_class %in% enc_fishing_classes ~ "Fishing vessel",
        TRUE ~ "Other or unknown"), levels = names(enc_group_col)),
      location = factor(dplyr::case_when(
        !is.na(monument_area_id) ~ "Inside a monument",
        eez_area_id %in% "EEZ-AS" ~ "American Samoa EEZ",
        region_area_id %in% "REGION-US" ~ "Other US EEZs",
        region_area_id %in% "REGION-HS" ~ "High seas",
        TRUE ~ "Other EEZs"), levels = enc_loc_levels),
      near_monument = !is.na(buffer_area_id))
  pt <- enc_containing_trip(e, trips, "partner_ssvid")
  ft <- enc_containing_trip(e, trips, "fleet_ssvid")
  # first arrival at the port after the encounter, by the partner and by the fleet vessel
  pp <- dplyr::filter(trips, arrival_port %in% port_label) |> dplyr::select(ssvid, pp_arrival = arrival_time)
  first_pp <- function(col) dplyr::inner_join(dplyr::select(e, row, ssvid = dplyr::all_of(col), end_time), pp,
                                              dplyr::join_by(ssvid, end_time <= pp_arrival)) |>
    dplyr::group_by(row) |> dplyr::summarise(t = min(pp_arrival), .groups = "drop")
  e |>
    dplyr::left_join(dplyr::rename_with(pt, ~ paste0("partner_", .x), -row), by = "row") |>
    dplyr::left_join(dplyr::rename_with(ft, ~ paste0("fleet_", .x), -row), by = "row") |>
    dplyr::left_join(dplyr::rename(first_pp("partner_ssvid"), partner_first_pp = t), by = "row") |>
    dplyr::left_join(dplyr::rename(first_pp("fleet_ssvid"), fleet_first_pp = t), by = "row") |>
    dplyr::mutate(
      partner_next_is_pp = partner_arrival_port %in% port_label,
      partner_pp_days = as.numeric(difftime(partner_first_pp, end_time, units = "days")),
      partner_pp_within = dplyr::coalesce(partner_pp_days <= pp_days, FALSE),
      fleet_next_is_pp = fleet_arrival_port %in% port_label)
}

# Carrier arrivals at the port (GFW class 'carrier' that year), without moves inside or near the harbour (port to
# port trips shorter than hop_max_hours), with where they came from and the encounters with the fleet on the trip
prep_pp_carrier_arrivals <- function(pp_all, enc, hop_max_hours = 48) {
  a <- pp_all |>
    dplyr::filter(is_port_arrival, vessel_class %in% "carrier",
                  !(is_port_departure & duration_hours < hop_max_hours)) |>
    dplyr::mutate(year = as.integer(format(arrival_time, "%Y")), from_region = enc_port_region(departure_iso3),
                  from_region = factor(from_region, levels = names(enc_region_col)))
  m <- dplyr::filter(enc, partner_group == "Carrier", is_published) |>
    dplyr::select(partner_ssvid, encounter_id, start_time, fleet_group, is_published)
  k <- dplyr::inner_join(dplyr::select(a, trip_id, ssvid, departure_time, arrival_time), m,
                         dplyr::join_by(ssvid == partner_ssvid, departure_time <= start_time, arrival_time >= start_time)) |>
    dplyr::group_by(trip_id) |>
    dplyr::summarise(encounters = dplyr::n_distinct(encounter_id), encounters_published = sum(is_published),
                     fleet_groups = paste(sort(unique(as.character(fleet_group))), collapse = ", "), .groups = "drop")
  dplyr::left_join(a, k, by = "trip_id") |>
    dplyr::mutate(encounters = dplyr::coalesce(encounters, 0L), encounters_published = dplyr::coalesce(encounters_published, 0L))
}

# Carrier trips of interest: trips of a carrier (GFW carrier class) with at least one published encounter with the
# fleet inside WCPFC, one row per trip, with the fleets met and the port where the trip ended (the carrier's next
# port). Encounters on carrier trips not complete in the data (no containing trip) are left out.
prep_carrier_trips <- function(enc, port_label = "PAGO PAGO HARBOR") {
  paste_counts <- function(x) { t <- sort(table(x), decreasing = TRUE); paste0(names(t), " ", t, collapse = ", ") }
  enc |>
    dplyr::filter(is_published, partner_group == "Carrier", !is.na(partner_trip_id)) |>
    dplyr::group_by(trip_id = partner_trip_id) |>
    dplyr::summarise(
      ssvid = dplyr::first(partner_ssvid), flag = dplyr::first(partner_flag),
      departure_port = dplyr::first(partner_departure_port), departure_iso3 = dplyr::first(partner_departure_iso3),
      arrival_time = dplyr::first(partner_arrival_time), arrival_port = dplyr::first(partner_arrival_port),
      arrival_iso3 = dplyr::first(partner_arrival_iso3),
      encounters = dplyr::n_distinct(encounter_id), fishing_vessels = dplyr::n_distinct(fleet_ssvid),
      fleets = paste(sort(unique(as.character(fleet_group))), collapse = ", "),
      fishing_vessel_flags = paste_counts(dplyr::coalesce(fleet_flag, "unknown")[!duplicated(fleet_ssvid)]),
      locations = paste(sort(unique(as.character(location))), collapse = ", "),
      first_encounter = min(start_time), last_encounter = max(end_time), .groups = "drop") |>
    dplyr::mutate(year = as.integer(format(arrival_time, "%Y")),
                  is_pp = arrival_port %in% port_label,
                  port = dplyr::if_else(is.na(arrival_port), "Unnamed anchorage", paste0(arrival_port, " (", arrival_iso3, ")")),
                  port_region = factor(enc_port_region(arrival_iso3), levels = names(enc_region_col)),
                  days_to_arrival = as.numeric(difftime(arrival_time, last_encounter, units = "days")))
}
# One row per carrier trip of interest x fleet group met (a trip that met two fleet groups counts in both)
carrier_trips_by_fleet <- function(ct) {
  tidyr::separate_longer_delim(ct, fleets, ", ") |>
    dplyr::mutate(met = factor(unname(enc_met_levels[fleets]), levels = enc_met_levels)) |>
    dplyr::filter(!is.na(met))
}

# Trips of the fishing vessels that met a carrier whose trip ended at the port (published encounters inside WCPFC), with
# the end of the vessel's last such encounter on each trip (for sql/q2_carrier_pp_fleet_effort.sql)
prep_carrier_pp_fleet_trips <- function(enc, trips) {
  enc |>
    dplyr::filter(is_published, partner_group == "Carrier", partner_next_is_pp, !is.na(fleet_trip_id)) |>
    dplyr::group_by(trip_id = fleet_trip_id) |>
    dplyr::summarise(ssvid = dplyr::first(fleet_ssvid), flag = dplyr::first(fleet_flag),
                     fleet_group = dplyr::first(as.character(fleet_group)),
                     carriers = paste(sort(unique(partner_ssvid)), collapse = ", "),
                     encounters = dplyr::n_distinct(encounter_id), last_encounter_time = max(end_time), .groups = "drop") |>
    dplyr::inner_join(dplyr::select(trips, trip_id, departure_time, arrival_time), by = "trip_id")
}
# Trips as a BigQuery array literal of STRUCTs (trip_id, ssvid, departure_time, arrival_time, last_encounter_time)
trips_array_sql <- function(t) {
  ts <- function(x) paste0("TIMESTAMP '", format(x, "%Y-%m-%d %H:%M:%S", tz = "UTC"), "'")
  paste0("[", paste0(sprintf("STRUCT('%s' AS trip_id, '%s' AS ssvid, %s AS departure_time, %s AS arrival_time, %s AS last_encounter_time)",
                            t$trip_id, t$ssvid, ts(t$departure_time), ts(t$arrival_time), ts(t$last_encounter_time)), collapse = ",\n"), "]")
}
# Time filter on m.timestamp for those trips: one window per group of overlapping trips (literal, for partition pruning)
trips_time_filter_sql <- function(t) {
  t <- dplyr::arrange(t, departure_time)
  grp <- cumsum(c(TRUE, utils::tail(t$departure_time, -1) > cummax(as.numeric(t$arrival_time))[-nrow(t)]))
  w <- t |> dplyr::mutate(g = grp) |> dplyr::group_by(g) |>
    dplyr::summarise(a = min(departure_time), b = max(arrival_time), .groups = "drop")
  ts <- function(x) paste0("TIMESTAMP '", format(x, "%Y-%m-%d %H:%M:%S", tz = "UTC"), "'")
  paste(sprintf("(m.timestamp > %s AND m.timestamp <= %s)", ts(w$a), ts(w$b)), collapse = " OR ")
}
# Fishing grid of those trips (download) joined to the fleet group, aggregated to `cell` degrees for maps
prep_carrier_pp_fleet_effort <- function(path, fleet_trips, cell = 0.5) {
  readr::read_csv(path, show_col_types = FALSE, col_types = readr::cols(trip_id = "c", .default = "d")) |>
    dplyr::inner_join(dplyr::select(fleet_trips, trip_id, fleet_group), by = "trip_id") |>
    dplyr::mutate(lon_bin = floor(round(lon_bin / cell, 6)) * cell, lat_bin = floor(round(lat_bin / cell, 6)) * cell) |>
    dplyr::group_by(fleet_group, lon_bin, lat_bin) |>
    dplyr::summarise(before = sum(fishing_hours_before), after = sum(fishing_hours_after), trips = dplyr::n_distinct(trip_id), .groups = "drop")
}

# Vessel classes arriving at the port per year (all vessels, without harbour moves), for context
pp_arrivals_by_class <- function(pp_all, hop_max_hours = 48) {
  pp_all |>
    dplyr::filter(is_port_arrival, !(is_port_departure & duration_hours < hop_max_hours)) |>
    dplyr::mutate(year = as.integer(format(arrival_time, "%Y")),
                  type = dplyr::case_when(vessel_class %in% "drifting_longlines" ~ "Drifting longliners",
                                          vessel_class %in% c("tuna_purse_seines", "purse_seines") ~ "Purse seiners",
                                          vessel_class %in% "carrier" ~ "Carriers",
                                          vessel_class %in% c("bunker", "tanker", "cargo_or_tanker") ~ "Bunkers and tankers",
                                          vessel_class %in% "cargo" ~ "Cargo vessels",
                                          vessel_class %in% "passenger" ~ "Passenger vessels",
                                          vessel_class %in% enc_fishing_classes ~ "Other fishing vessels",
                                          TRUE ~ "Other or unknown")) |>
    dplyr::count(year, type, name = "arrivals")
}

# MMSIs as a BigQuery array literal (for sql/report_vessel_identity.sql)
ssvid_array_sql <- function(ids) {
  ids <- sort(unique(ids[grepl("^[0-9]+$", ids)]))
  paste0("[", paste0("'", ids, "'", collapse = ", "), "]")
}

# ---- Figures and tables (figures/report/) ------------------------------------------------------------------------

# Encounters per year by partner group, one panel per fleet group: published (solid) and raw only (light)
fig_q2_encounters_year <- function(enc, path) {
  d <- enc |> dplyr::distinct(encounter_id, fleet_group, partner_group, is_published, year) |>
    dplyr::count(year, fleet_group, partner_group, is_published) |>
    dplyr::mutate(year = factor(year, levels = q2_year_levels(enc$year)),
                  kind = factor(dplyr::if_else(is_published, "Published", "Raw only"), levels = c("Raw only", "Published")))
  p <- ggplot2::ggplot(d, ggplot2::aes(year, n, fill = partner_group, alpha = kind)) +
    ggplot2::geom_col(width = 0.75) +
    ggplot2::facet_wrap(~fleet_group, ncol = 2, scales = "free_y", drop = FALSE) +
    ggplot2::scale_fill_manual(values = enc_group_col, name = "Other vessel") +
    ggplot2::scale_alpha_manual(values = c(`Raw only` = 0.35, Published = 1), name = "Each colour",
                                labels = c(`Raw only` = "light: raw only (not in GFW's published events)", Published = "solid: published (more than 2 h, under 2 knots)")) +
    ggplot2::scale_y_continuous(labels = scales::comma, expand = ggplot2::expansion(mult = c(0, 0.05))) + gg_year_axis() +
    ggplot2::labs(title = "Encounters at sea of the longliners and purse seiners, by the type of the other vessel",
                  subtitle = "Encounters inside the WCPFC Convention Area, per year. Encounters with fishing gear (AIS buoys) left out. An encounter does not confirm a transshipment",
                  x = NULL, y = "Encounters") +
    gg_theme(12) + gg_bars_theme() + ggplot2::theme(legend.box = "vertical") +
    ggplot2::guides(fill = ggplot2::guide_legend(order = 1, nrow = 1),
                    alpha = ggplot2::guide_legend(order = 2, nrow = 1, override.aes = list(fill = enc_group_col[["Carrier"]])))
  gg_save(p, path, 15, 9)
}

# Published carrier encounters per year, US / non-US (fleet colours), one panel per gear, with the vessels that met a
# carrier that year as labels
fig_q2_carrier_encounters_year <- function(enc, path) {
  d0 <- enc |> dplyr::filter(is_published, partner_group == "Carrier") |>
    dplyr::mutate(gear = factor(dplyr::if_else(grepl("longline", fleet_group), "Drifting longline", "Purse seine"),
                                levels = c("Drifting longline", "Purse seine")),
                  fleet = factor(dplyr::if_else(fleet_us, "US", "Non-US"), levels = names(q2_fleet_col)),
                  year = factor(year, levels = q2_year_levels(enc$year)))
  d <- d0 |> dplyr::distinct(encounter_id, year, gear, fleet) |> dplyr::count(year, gear, fleet, .drop = FALSE)
  lab <- d0 |> dplyr::group_by(year, gear) |>
    dplyr::summarise(n = dplyr::n_distinct(encounter_id), v = dplyr::n_distinct(fleet_ssvid), .groups = "drop")
  p <- ggplot2::ggplot(d, ggplot2::aes(year, n, fill = fleet)) +
    ggplot2::geom_col(width = 0.75, position = ggplot2::position_stack(reverse = TRUE)) +
    ggplot2::geom_text(data = lab, ggplot2::aes(year, n, label = paste(v, "vessels")), inherit.aes = FALSE, vjust = -0.4,
                       size = 3.1, colour = gg_col$ink2) +
    ggplot2::facet_wrap(~gear, ncol = 1, scales = "free_y") +
    ggplot2::scale_fill_manual(values = q2_fleet_col, name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::comma, expand = ggplot2::expansion(mult = c(0, 0.15))) + gg_year_axis() +
    ggplot2::labs(title = "Encounters at sea between carriers and the longliners and purse seiners",
                  subtitle = "Published encounters with a vessel of GFW's carrier class inside the WCPFC Convention Area, per year, US and non-US fishing vessels.\nLabels: fishing vessels that met a carrier. US longliners never met a carrier",
                  x = NULL, y = "Encounters") + gg_theme(12) + gg_bars_theme()
  gg_save(p, path, 12, 8)
}

# Ports where the carrier trips of interest ended (the carriers' next port after meeting the fleet), top ports per
# fleet group met, Pago Pago always shown (red)
fig_q2_carrier_next_port <- function(ct, path, top = 10, port_label = "PAGO PAGO HARBOR") {
  d <- carrier_trips_by_fleet(ct)
  pp_name <- paste0(port_label, " (ASM)")
  tops <- d |> dplyr::count(met, port) |> dplyr::group_by(met) |>
    dplyr::mutate(keep = rank(-n, ties.method = "first") <= top | port == pp_name) |> dplyr::ungroup()
  s <- d |> dplyr::left_join(dplyr::select(tops, met, port, keep), by = c("met", "port")) |>
    dplyr::mutate(port = dplyr::if_else(keep, port, "Other ports")) |>
    dplyr::count(met, port) |> dplyr::group_by(met) |> dplyr::mutate(share = n / sum(n)) |> dplyr::ungroup()
  miss <- setdiff(unique(as.character(s$met)), as.character(s$met[s$port == pp_name]))
  if (length(miss)) s <- dplyr::bind_rows(s, dplyr::tibble(met = factor(miss, levels = levels(s$met)), port = pp_name, n = 0L, share = 0))
  tot <- dplyr::count(d, met, name = "trips")
  s <- s |> dplyr::left_join(tot, by = "met") |>
    dplyr::mutate(panel = factor(sprintf("%s (%s trips)", met, scales::comma(trips)),
                                 levels = sprintf("%s (%s trips)", tot$met, scales::comma(tot$trips))),
                  hl = dplyr::case_when(port == pp_name ~ "Pago Pago", port == "Other ports" ~ "Other", TRUE ~ "Port"),
                  port = tidytext_reorder(sub(paste0("^", port_label), "PAGO PAGO", port), dplyr::if_else(port == "Other ports", -1, n), panel))
  p <- ggplot2::ggplot(s, ggplot2::aes(n, port, fill = hl)) + ggplot2::geom_col(width = 0.7) +
    ggplot2::geom_text(ggplot2::aes(label = sprintf("%s (%s)", scales::comma(n), scales::percent(share, accuracy = 0.1))),
                       hjust = -0.08, size = 3.2, colour = gg_col$ink2) +
    ggplot2::facet_wrap(~panel, scales = "free", nrow = 1) +
    ggplot2::scale_y_discrete(labels = function(x) sub("___.*$", "", x)) +
    ggplot2::scale_x_continuous(expand = ggplot2::expansion(mult = c(0, 0.35)), labels = scales::comma) +
    ggplot2::scale_fill_manual(values = c(`Pago Pago` = "#c0392b", Port = "#7a8791", Other = "#c5cacf"), guide = "none") +
    ggplot2::labs(title = "Where carriers went after meeting the longliners and purse seiners at sea",
                  subtitle = "Port where each carrier trip ended, for carrier trips with at least one published encounter with the fleet inside the WCPFC Convention Area,\nby the fleet met (a trip that met two fleets counts in both). Trips ending January 2015 - September 2026",
                  x = "Carrier trips", y = NULL) +
    gg_theme(12) + ggplot2::theme(panel.grid.major.y = ggplot2::element_blank(), panel.grid.minor = ggplot2::element_blank())
  gg_save(p, path, 15, 6.5)
}
# reorder within facets (as tidytext::reorder_within): unique labels per facet, stripped on the axis
tidytext_reorder <- function(x, by, within) {
  k <- paste(x, within, sep = "___")
  stats::reorder(k, by)
}

# Map of the published carrier encounters inside WCPFC, coloured by the fleet of the fishing vessel met (US purse
# seiners drawn on top, larger)
enc_fleet_col <- c(`Non-US longline` = "#00897b", `US longline` = "#2a6fc4", `Non-US purse seine` = "#e0a800", `US purse seine` = "#0d366b")
fig_q2_carrier_map <- function(enc, areas_all, wcpfc, high_seas, land, path) {
  crs <- gg_crs(lat_ts = 0, lon_0 = 180)
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  d <- enc |> dplyr::filter(partner_group == "Carrier", is_published) |>
    dplyr::distinct(encounter_id, .keep_all = TRUE) |>
    dplyr::mutate(fleet_group = droplevels(fleet_group))
  xy <- gg_proj(d$lon, d$lat, crs); d$x <- xy[, 1]; d$y <- xy[, 2]
  us <- dplyr::filter(d, grepl("^US", fleet_group))
  n <- dplyr::count(d, fleet_group)
  labs <- stats::setNames(sprintf("%s (%s)", n$fleet_group, scales::comma(n$n)), n$fleet_group)
  e <- gg_ext(c(128, -127), c(-38, 42), crs)
  p <- ggplot2::ggplot() + gg_ocean(L) +
    ggplot2::geom_point(data = dplyr::filter(d, !grepl("^US", fleet_group)), ggplot2::aes(x, y, colour = fleet_group), size = 1, alpha = 0.5, stroke = 0) +
    ggplot2::geom_point(data = us, ggplot2::aes(x, y, colour = fleet_group), size = 2.2, alpha = 0.9, stroke = 0) +
    ggplot2::scale_colour_manual(values = enc_fleet_col, labels = labs, name = "Carrier met",
                                 guide = ggplot2::guide_legend(order = 1, override.aes = list(size = 3, alpha = 1))) +
    ggnewscale::new_scale_colour() +
    gg_lines(L, e, sectors = FALSE, nrow = 1, mon_names = FALSE) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::labs(title = "Where carriers met the longliners and purse seiners at sea",
                  subtitle = sprintf("Published encounters with a carrier inside the WCPFC Convention Area, January 2015 - September 2026 (%s), by the fleet of the fishing vessel.\nNone took place inside a monument or a US EEZ. US longliners never met a carrier",
                                     scales::comma(nrow(d))),
                  x = NULL, y = NULL) + gg_theme(12) + ggplot2::theme(legend.box = "vertical")
  asp <- diff(e$y) / diff(e$x)
  gg_save(p, path, 15, min(12, 13.5 * asp + 2.2))
}

# Fleet groups met by a carrier, as labels and colours
enc_met_levels <- c(`Non-US longline` = "Met non-US longliners", `Non-US purse seine` = "Met non-US purse seiners",
                    `US longline` = "Met US longliners", `US purse seine` = "Met US purse seiners")
enc_met_col <- c(`Met non-US longliners` = "#00897b", `Met non-US purse seiners` = "#e0a800",
                 `Met US longliners` = "#2a6fc4", `Met US purse seiners` = "#0d366b",
                 `Met several fleets` = "#8e5aa8", `No encounter with the fleets` = "#c5cacf")
# Carrier trips of interest per year (of arrival), by the region of the port where the trip ended, one panel per
# fleet group met. Pago Pago in red, with the number of trips labelled
enc_trip_region_col <- c(`Pago Pago` = "#c0392b", `Pacific Island ports` = "#2a6fc4", `Asian ports` = "#e07b39",
                         `Ports in the Americas` = "#8e5aa8", `Other ports` = "#c5cacf")
fig_q2_carrier_trips_ports <- function(ct, path) {
  d <- carrier_trips_by_fleet(ct) |>
    dplyr::mutate(region = factor(as.character(port_region), levels = rev(names(enc_trip_region_col))),
                  year = factor(year, levels = q2_year_levels(ct$year)))
  tot <- dplyr::count(d, met, name = "trips")
  lev <- sprintf("%s (%s trips)", tot$met, scales::comma(tot$trips))
  d <- dplyr::left_join(d, tot, by = "met") |> dplyr::mutate(panel = factor(sprintf("%s (%s trips)", met, scales::comma(trips)), levels = lev))
  n <- dplyr::count(d, panel, year, region)
  lab <- d |> dplyr::group_by(panel, year) |>
    dplyr::summarise(total = dplyr::n(), pp = sum(region == "Pago Pago"), .groups = "drop") |>
    dplyr::filter(pp > 0) |> dplyr::mutate(lab = sprintf("Pago Pago: %d", pp))
  p <- ggplot2::ggplot(n, ggplot2::aes(year, n, fill = region)) + ggplot2::geom_col(width = 0.75) +
    ggplot2::geom_text(data = lab, ggplot2::aes(year, total, label = lab), inherit.aes = FALSE, vjust = -0.5, size = 3.3,
                       fontface = "bold", colour = "#c0392b") +
    ggplot2::facet_wrap(~panel, ncol = 1, scales = "free_y") +
    ggplot2::scale_fill_manual(values = enc_trip_region_col, breaks = names(enc_trip_region_col), name = "Trip ended at", drop = TRUE) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(mult = c(0, 0.18)), breaks = scales::breaks_pretty()) + gg_year_axis() +
    ggplot2::labs(title = "Carrier trips that met the longliners and purse seiners at sea, and where they ended",
                  subtitle = "Carrier trips with at least one published encounter with the fleet inside the WCPFC Convention Area, per year of arrival, by the port\nwhere the trip ended. No carrier met a US longliner",
                  x = NULL, y = "Carrier trips") + gg_theme(12) + gg_bars_theme()
  gg_save(p, path, 12, 9)
}

# Carrier trips of interest that ended at the port, per year (of arrival), by the fleet met: gear and US / non-US. All
# four fleet groups stay in the legend, so a fleet with no trip shows as absent
fig_q2_carrier_pp_trips <- function(ct, path) {
  d <- carrier_trips_by_fleet(ct) |> dplyr::filter(is_pp) |>
    dplyr::mutate(year = factor(year, levels = q2_year_levels(ct$year))) |>
    dplyr::count(year, met)
  d <- tidyr::complete(d, year, met = factor(enc_met_levels, levels = enc_met_levels), fill = list(n = 0L))
  p <- ggplot2::ggplot(d, ggplot2::aes(year, n, fill = met)) + ggplot2::geom_col(width = 0.75) +
    ggplot2::scale_fill_manual(values = enc_met_col[enc_met_levels], breaks = unname(enc_met_levels), name = NULL, drop = FALSE) +
    ggplot2::scale_x_discrete(drop = FALSE, labels = gg_year_labels) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(mult = c(0, 0.1)), breaks = function(l) seq(0, ceiling(l[2]), 1)) +
    ggplot2::labs(title = "Carrier trips that met the fleet at sea and then arrived at Pago Pago",
                  subtitle = sprintf("Carrier trips with at least one published encounter with a longliner or purse seiner inside the WCPFC Convention Area that ended\nat Pago Pago Harbor, per year, by the fleet met (%d of %s carrier trips that met the fleet). None met a US vessel",
                                     sum(ct$is_pp), scales::comma(nrow(ct))),
                  x = NULL, y = "Carrier trips") + gg_theme(12) + gg_bars_theme() +
    ggplot2::guides(fill = ggplot2::guide_legend(nrow = 1))
  gg_save(p, path, 12, 5)
}

# Map of the encounters on the carrier trips that ended at Pago Pago, coloured by the fleet of the fishing vessel met
# (gear, US / non-US, the colours of fig_q2_carrier_pp_trips), one label per carrier (registry name at the arrival,
# flag, month of arrival). Nothing else is drawn
fig_q2_carrier_pp_map <- function(enc, ident, areas_all, wcpfc, high_seas, land, path, effort = NULL, cell = 0.5) {
  crs <- gg_crs(lat_ts = 0, lon_0 = 180)
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  all <- enc |> dplyr::filter(is_published, partner_group == "Carrier") |> dplyr::distinct(encounter_id, .keep_all = TRUE)
  d <- dplyr::filter(all, partner_next_is_pp) |>
    dplyr::mutate(met = factor(unname(enc_met_levels[as.character(fleet_group)]), levels = enc_met_levels))
  xy <- function(x) { p <- gg_proj(x$lon, x$lat, crs); x$x <- p[, 1]; x$y <- p[, 2]; x }
  d <- xy(d)
  # fishing on the fishing vessels' trips before their last encounter with the carrier (cell centres)
  ef <- if (is.null(effort)) NULL else effort |> dplyr::filter(before > 0) |>
    dplyr::mutate(lon = lon_bin + cell / 2, lat = lat_bin + cell / 2,
                  met = factor(unname(enc_met_levels[fleet_group]), levels = enc_met_levels)) |> xy()
  # one line per carrier. Carriers whose encounters are less than 1,500 km apart (centres) share one label, since
  # several carriers can meet the same vessels in the same place (2021 purse seine carriers)
  idn <- match_identity_by_time(dplyr::transmute(d, ssvid = partner_ssvid, t = partner_arrival_time), dplyr::mutate(ident, ssvid = as.character(ssvid)), "t")
  d$carrier <- paste0(dplyr::coalesce(sub(" / .*$", "", idn$reg_shipname), d$partner_ssvid), " (", d$partner_flag, ")")
  per <- d |> dplyr::group_by(carrier) |>
    dplyr::summarise(cx = mean(x), cy = mean(y), x = mean(x), y = min(y), n = dplyr::n(),
                     arr_t = min(partner_arrival_time), .groups = "drop") |>
    dplyr::arrange(arr_t) |>
    dplyr::mutate(line = sprintf("%s: %d encounters, arrived %s", carrier, n, format(arr_t, "%b %Y")))
  per$grp <- if (nrow(per) > 1) stats::cutree(stats::hclust(stats::dist(cbind(per$cx, per$cy)), "single"), h = 1.5e6) else 1L
  lab <- per |> dplyr::group_by(grp) |>
    dplyr::summarise(x = mean(x), y = min(y), label = paste0(ifelse(dplyr::n() > 1, "Carriers\n", "Carrier "), paste(line, collapse = "\n")),
                     w = max(nchar(strsplit(paste(line, collapse = "\n"), "\n")[[1]])), .groups = "drop")
  pp <- gg_proj(-170.69, -14.28, crs)
  rx <- range(c(d$lon %% 360, ef$lon %% 360, 189.31)); ry <- range(c(d$lat, ef$lat, -14.28))
  e <- gg_ext(c(rx[1] - 8, rx[2] + 6) - 0, c(ry[1] - 9, ry[2] + 9), crs)
  e$x <- gg_proj(((c(rx[1] - 8, rx[2] + 6) + 180) %% 360) - 180, c(0, 0), crs)[, 1]
  # keep each label inside the frame: half its width (about 0.068 in per character at size 3.1, panel ~12.8 in)
  half <- (lab$w * 0.068 + 0.2) / 2 * diff(e$x) / 12.8
  lab$x <- pmin(pmax(lab$x, e$x[1] + half), e$x[2] - half)
  px <- function(v) diff(gg_proj(c(180, 180 + v), c(0, 0), crs)[, 1])
  p <- ggplot2::ggplot() + gg_ocean(L)
  if (!is.null(ef)) p <- p +
    ggplot2::geom_tile(data = ef, ggplot2::aes(x, y, fill = met, alpha = before), width = px(cell), height = px(cell)) +
    ggplot2::scale_alpha_continuous(trans = "log10", range = c(0.15, 0.9), name = "Fishing hours before the encounter",
                                    breaks = c(1, 10, 100, 1000), labels = scales::comma_format(accuracy = 1),
                                    guide = ggplot2::guide_legend(override.aes = list(fill = "grey30"), order = 2))
  p <- p +
    gg_lines(L, e, sectors = TRUE, nrow = 2, mon_names = TRUE) +
    ggnewscale::new_scale_colour() +
    ggplot2::geom_point(data = d, ggplot2::aes(x, y, fill = met), shape = 21, size = 3, colour = "black", stroke = 0.5) +
    ggplot2::scale_fill_manual(values = enc_met_col[enc_met_levels], drop = TRUE, name = NULL,
                               guide = ggplot2::guide_legend(override.aes = list(size = 3.5), order = 1, nrow = 1)) +
    ggplot2::geom_label(data = lab, ggplot2::aes(x, y, label = label), vjust = 1.25, size = 3.1, linewidth = 0.2,
                        fill = scales::alpha("white", 0.85), colour = gg_col$ink, lineheight = 0.95) +
    ggplot2::annotate("point", x = pp[1, 1], y = pp[1, 2], shape = 24, size = 3.4, fill = "black", colour = "white") +
    ggplot2::annotate("text", x = pp[1, 1], y = pp[1, 2], label = "Pago Pago", vjust = -1.1, size = 3.3, fontface = "bold", colour = gg_col$ink) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::labs(title = "Encounters at sea on the carrier trips that ended at Pago Pago",
                  subtitle = sprintf("Published encounters between a carrier and a longliner or purse seiner inside WCPFC on the %d carrier trips that ended at Pago Pago,\nJanuary 2015 - September 2026 (%d encounters, circles), by the fleet of the fishing vessel met. None met a US vessel.%s", dplyr::n_distinct(d$partner_trip_id), nrow(d),
                                     if (is.null(ef)) "" else sprintf("\nShading: fishing by those fishing vessels on the same trips, before their last encounter with the carrier (%s hours, %s degree cells)", scales::comma(sum(ef$before)), cell)),
                  x = NULL, y = NULL) + gg_theme(12) + ggplot2::theme(legend.box = "vertical")
  asp <- diff(e$y) / diff(e$x)
  gg_save(p, path, 14, min(12, 13 * asp + 2.6))
}

# Table: published encounters (distinct) by fleet group x location, Jan 2015 - Sep 2026, for the other vessel groups in
# `groups` (default: carriers only)
tab_q2_encounters_location <- function(enc, path, groups = "Carrier") {
  d <- enc |> dplyr::filter(is_published, partner_group %in% groups) |>
    dplyr::distinct(encounter_id, fleet_group, partner_group, location, near_monument)
  t <- d |> dplyr::count(fleet_group, partner_group, location) |>
    tidyr::pivot_wider(names_from = location, values_from = n, values_fill = 0)
  for (l in enc_loc_levels) if (!l %in% names(t)) t[[l]] <- 0L
  near <- d |> dplyr::group_by(fleet_group, partner_group) |> dplyr::summarise(`Within 50 km of a monument (outside)` = sum(near_monument), .groups = "drop")
  t <- t |> dplyr::select(fleet_group, partner_group, dplyr::all_of(enc_loc_levels)) |>
    dplyr::mutate(Total = rowSums(dplyr::across(dplyr::all_of(enc_loc_levels)))) |>
    dplyr::left_join(near, by = c("fleet_group", "partner_group")) |>
    dplyr::arrange(fleet_group, partner_group) |>
    dplyr::rename(Fleet = fleet_group, `Other vessel` = partner_group)
  if (length(groups) == 1) t$`Other vessel` <- NULL
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  readr::write_csv(t, path)
  path
}

# Table: raw vs published encounters by other vessel group (distinct encounters), with median duration and speed
tab_q2_raw_published <- function(enc, path) {
  t <- enc |> dplyr::distinct(encounter_id, partner_group, .keep_all = TRUE) |>
    dplyr::group_by(`Other vessel` = partner_group) |>
    dplyr::summarise(`Raw encounters` = dplyr::n(), Published = sum(is_published),
                     `Published (%)` = round(100 * mean(is_published), 0),
                     `Median duration, raw only (h)` = round(stats::median(duration_hours[!is_published]), 1),
                     `Median speed, raw only (knots)` = round(stats::median(median_speed_knots[!is_published]), 1),
                     `Median duration, published (h)` = round(stats::median(duration_hours[is_published]), 1),
                     .groups = "drop")
  readr::write_csv(t, path)
  path
}

# Table: carrier trips of interest that ended at the port, one row per trip, with the registry name at the arrival
tab_q2_carrier_pp_trips <- function(ct, ident, path) {
  ident <- dplyr::mutate(ident, ssvid = as.character(ssvid))
  x <- dplyr::filter(ct, is_pp)
  x <- match_identity_by_time(dplyr::mutate(x, ssvid = as.character(ssvid)), ident, "arrival_time")
  t <- x |> dplyr::arrange(arrival_time) |>
    dplyr::transmute(`Arrival at Pago Pago` = format(arrival_time, "%Y-%m-%d"),
                     Carrier = dplyr::coalesce(sub(" / .*$", "", reg_shipname), ssvid), MMSI = ssvid,
                     Flag = dplyr::coalesce(sub(" / .*$", "", reg_flag), flag),
                     `Departed from` = dplyr::if_else(is.na(departure_port), "Unnamed anchorage", paste0(departure_port, " (", departure_iso3, ")")),
                     `Fleet met` = fleets, `Fishing vessels met (flag)` = paste0(fishing_vessels, " (", fishing_vessel_flags, ")"),
                     Encounters = encounters, Where = locations,
                     `Encounters between` = paste(format(first_encounter, "%Y-%m-%d"), "and", format(last_encounter, "%Y-%m-%d")),
                     `Days from last encounter to arrival` = round(days_to_arrival))
  readr::write_csv(t, path)
  path
}

# Table: ports where the carrier trips of interest ended, trips per fleet group met and carriers (ports with at least
# `min_trips` trips, Pago Pago always kept)
tab_q2_carrier_trip_ports <- function(ct, path, min_trips = 5) {
  d <- carrier_trips_by_fleet(ct)
  t <- d |> dplyr::count(port, port_region, met) |>
    tidyr::pivot_wider(names_from = met, values_from = n, values_fill = 0) |>
    dplyr::left_join(ct |> dplyr::group_by(port) |> dplyr::summarise(`Carrier trips` = dplyr::n(), Carriers = dplyr::n_distinct(ssvid)), by = "port") |>
    dplyr::filter(`Carrier trips` >= min_trips | is_pp_port(port)) |>
    dplyr::arrange(dplyr::desc(`Carrier trips`)) |>
    dplyr::rename(Port = port, Region = port_region) |>
    dplyr::relocate(`Carrier trips`, Carriers, .after = Region)
  readr::write_csv(t, path)
  path
}
is_pp_port <- function(port, port_label = "PAGO PAGO HARBOR") startsWith(port, port_label)

# Longline and purse seine fishing trips arriving at the port (types fishing and chained, q2_arrivals), per year, gear and fleet, split by
# whether the vessel met a carrier at sea (published encounter) on the trip that holds its pre-arrival fishing
fig_q2_ll_carrier_trips <- function(arrivals, enc, path) {
  car <- dplyr::filter(enc, is_published, partner_group == "Carrier")
  d <- arrivals |> dplyr::filter(is_visit, type %in% c("fishing", "chained"), gear %in% c("Drifting longline", "Tuna purse seine")) |>
    dplyr::mutate(met = factor(dplyr::if_else(effort_trip_id %in% car$fleet_trip_id | trip_id %in% car$fleet_trip_id,
                                              "Met a carrier on the trip", "No carrier encounter"),
                               levels = c("No carrier encounter", "Met a carrier on the trip")),
                  year = factor(year, levels = q2_year_levels(arrivals$year)))
  lab <- d |> dplyr::group_by(year, gear, fleet) |>
    dplyr::summarise(n = dplyr::n(), k = sum(met == "Met a carrier on the trip"), .groups = "drop") |>
    dplyr::filter(k > 0) |> dplyr::mutate(lab = scales::percent(k / n, accuracy = 1))
  p <- ggplot2::ggplot(dplyr::count(d, year, gear, fleet, met), ggplot2::aes(year, n, fill = met)) +
    ggplot2::geom_col(width = 0.75) +
    ggplot2::geom_text(data = lab, ggplot2::aes(year, n, label = lab), inherit.aes = FALSE, vjust = -0.4, size = 3.4,
                       fontface = "bold", colour = enc_group_col[["Carrier"]]) +
    ggplot2::facet_grid(gear ~ fleet, scales = "free_y") +
    ggplot2::scale_fill_manual(values = c(`No carrier encounter` = "#c5cacf", `Met a carrier on the trip` = enc_group_col[["Carrier"]]), name = NULL) +
    ggplot2::scale_y_continuous(expand = ggplot2::expansion(mult = c(0, 0.1))) + gg_year_axis() +
    ggplot2::labs(title = "Longline and purse seine fishing trips arriving at Pago Pago that met a carrier at sea",
                  subtitle = "Trips ending at Pago Pago with fishing inside WCPFC, per year of arrival, and those with at least one published encounter with a carrier on the trip. Labels: share of trips",
                  x = NULL, y = "Trips") + gg_theme(12) + gg_bars_theme()
  gg_save(p, path, 14, 10)
}
