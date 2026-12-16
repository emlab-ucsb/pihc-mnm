# Q3 ports of the US purse seine fleet ---------------------------------------------------------------------------------
# Inputs: raw downloads of pipeline 02
#   q3_us_ps_trips.csv                every trip of the US purse seiners (any port), trips_q3() in r/functions_derived.R
#   q3_us_ps_trip_effort_by_area.csv  their fishing by analysis area (write_trip_files())
# The trips are classified with the rules of the Pago Pago section (r/functions_q2.R, prep_q2_arrivals), applied to
# every port: an arrival is any trip end at a named port. A "hop" is a move from a port to the same port in less than
# hop_max_hours without fishing (not an arrival). A short trip (< hop_max_hours, no fishing) that starts within
# stop_max_hours of a fishing trip's arrival at another port is "chained": its pre-arrival fishing is the fishing of
# that previous trip. Port arrivals = fishing and chained trips (the arrivals likely to bring fish).
# A port arrival does not confirm a landing.

# Arrivals of the fleet at every port inside the period, typed as in prep_q2_arrivals, with the port name
prep_q3_arrivals <- function(trips, period, hop_max_hours = 48, stop_max_hours = 72) {
  trips |>
    dplyr::filter(!is.na(arrival_time)) |>
    dplyr::mutate(is_port_arrival = TRUE,
                  is_port_departure = dplyr::coalesce(departure_anchorage_id == arrival_anchorage_id |
                                                        (!is.na(arrival_port) & departure_port %in% arrival_port), FALSE)) |>
    prep_q2_arrivals(period, hop_max_hours, stop_max_hours) |>
    dplyr::mutate(port = dplyr::if_else(is.na(arrival_port), paste0("Unnamed anchorage (", dplyr::coalesce(arrival_iso3, "?"), ")"),
                                        paste0(arrival_port, " (", arrival_iso3, ")")),
                  is_pp = arrival_port %in% "PAGO PAGO HARBOR",
                  landing = type %in% c("fishing", "chained"))
}

# Top ports by arrivals after fishing (Pago Pago always kept), as a factor with "Other ports" last
q3_port_levels <- function(a, top = 7) {
  l <- a |> dplyr::filter(landing) |> dplyr::count(port, sort = TRUE) |> dplyr::pull(port)
  keep <- unique(c(utils::head(l, top), l[grepl("^PAGO PAGO", l)]))
  c(keep[order(match(keep, l))], "Other ports")
}
q3_port_group <- function(port, levels) factor(dplyr::if_else(port %in% levels, port, "Other ports"), levels = levels)
q3_port_col <- function(levels) {
  n <- setdiff(levels, "Other ports")
  cols <- stats::setNames(c("#0d366b", "#2a6fc4", "#7fb1ee", "#00897b", "#e0a800", "#e07b39", "#8e5aa8", "#a68a63", "#6b4f2e", "#d16ba5", "#5bc0be")[seq_along(n)], n)
  cols[grepl("^PAGO PAGO", n)] <- "#c0392b"
  c(cols, `Other ports` = "#c5cacf")
}

# Figure: arrivals after fishing per year, by port (top ports, Pago Pago in red), and vessels per year as labels
fig_q3_ports_year <- function(a, path, top = 10) {
  lev <- q3_port_levels(a, top)
  d <- a |> dplyr::filter(landing) |> dplyr::mutate(pg = q3_port_group(port, lev), year = factor(year, levels = q2_year_levels(a$year)))
  n <- dplyr::count(d, year, pg)
  v <- d |> dplyr::group_by(year) |> dplyr::summarise(total = dplyr::n(), .groups = "drop")
  k <- max(v$total) * 1.05  # right axis: arrivals drawn on the 0-1 share scale
  p <- ggplot2::ggplot(n, ggplot2::aes(year, n, fill = pg)) + ggplot2::geom_col(width = 0.75, position = "fill") +
    ggplot2::geom_line(data = v, ggplot2::aes(year, total / k, group = 1), inherit.aes = FALSE, colour = gg_col$ink, linewidth = 0.9) +
    ggplot2::geom_point(data = v, ggplot2::aes(year, total / k), inherit.aes = FALSE, colour = gg_col$ink, fill = "white",
                        shape = 21, size = 2.8, stroke = 1.1) +
    ggplot2::scale_fill_manual(values = q3_port_col(lev), name = NULL) +
    ggplot2::scale_y_continuous(labels = scales::percent, expand = ggplot2::expansion(mult = c(0, 0.02)),
                                sec.axis = ggplot2::sec_axis(~ . * k, name = "Arrivals (line)")) + gg_year_axis() +
    ggplot2::labs(title = "Where the US purse seiners arrived after fishing",
                  subtitle = "Share of the arrivals of US-flagged purse seiners at the end of a trip with fishing inside the WCPFC Convention Area (or a short stop after one), per year, by port.\nLine: number of arrivals (right axis)",
                  x = NULL, y = "Share of arrivals") + gg_theme(12) + gg_bars_theme() + ggplot2::guides(fill = ggplot2::guide_legend(nrow = 2))
  gg_save(p, path, 13, 7)
}

# Pre-arrival fishing hours by area class for each arrival after fishing (q2 classes), with the port
q3_prearrival <- function(a, classes) {
  a |> dplyr::filter(landing, !is.na(effort_trip_id)) |>
    dplyr::select(trip_id, effort_trip_id, ssvid, year, port, is_pp) |>
    dplyr::inner_join(dplyr::rename(classes, effort_trip_id = trip_id), by = "effort_trip_id", relationship = "many-to-many")
}


# Table: ports of the US purse seiners: arrivals after fishing, vessels, years, pre-arrival fishing hours and their
# share in US EEZs / other EEZs / high seas (ports with at least min_arrivals, Pago Pago always kept)
tab_q3_ports <- function(a, pre, path, min_arrivals = 5) {
  h <- pre |> dplyr::mutate(g = dplyr::case_when(area_class %in% "Other EEZs" ~ "oth", area_class %in% "High seas" ~ "hs", TRUE ~ "us")) |>
    dplyr::group_by(port) |> dplyr::summarise(hours = sum(fishing_hours), us = sum(fishing_hours[g == "us"]),
                                              oth = sum(fishing_hours[g == "oth"]), hs = sum(fishing_hours[g == "hs"]), .groups = "drop")
  t <- a |> dplyr::filter(landing) |> dplyr::group_by(port) |>
    dplyr::summarise(Arrivals = dplyr::n(), Vessels = dplyr::n_distinct(ssvid),
                     Years = paste(range(as.integer(year)), collapse = "-"), .groups = "drop") |>
    dplyr::left_join(h, by = "port") |>
    dplyr::filter(Arrivals >= min_arrivals | grepl("^PAGO PAGO", port)) |>
    dplyr::arrange(dplyr::desc(Arrivals)) |>
    dplyr::transmute(Port = port, Arrivals, Vessels, Years, `Fishing hours before arriving` = round(hours),
                     `In US EEZs (%)` = round(100 * us / hours), `In other EEZs (%)` = round(100 * oth / hours),
                     `On the high seas (%)` = round(100 * hs / hours))
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(t, path)
  path
}

# ---- Encounters of the US purse seiners with carriers -------------------------------------------------------------

# Ports near which many encounters took place (approximate port positions, decimal degrees)
q3_enc_ports <- data.frame(port = c("Pohnpei", "Funafuti"), lat = c(6.97, -8.52), lon = c(158.21, 179.20))

# Published carrier encounters of the US purse seiners (one row per encounter), with the carrier's next port and the
# setting: within `near_km` of one of `ports` ("Off <port>") or out on the fishing grounds
q3_us_ps_enc <- function(enc, ports = q3_enc_ports, near_km = 100) {
  hv <- function(la1, lo1, la2, lo2) {
    r <- pi / 180
    a <- sin((la2 - la1) * r / 2)^2 + cos(la1 * r) * cos(la2 * r) * sin((lo2 - lo1) * r / 2)^2
    12742 * asin(sqrt(a))
  }
  x <- enc |> dplyr::filter(partner_group == "Carrier", is_published, fleet_group == "US purse seine") |>
    dplyr::distinct(encounter_id, .keep_all = TRUE)
  dk <- sapply(seq_len(nrow(ports)), function(i) hv(x$lat, x$lon, ports$lat[i], ports$lon[i]))
  dk <- matrix(dk, nrow = nrow(x))
  near <- apply(dk, 1, which.min)
  x |> dplyr::mutate(
    port_km = dk[cbind(seq_len(nrow(x)), near)],
    setting = ifelse(port_km <= near_km, paste("Off", ports$port[near]), "On the fishing grounds"),
    carrier_next = sprintf("%s (%s)", tools::toTitleCase(tolower(sub(" ANCHORAGE$", "", partner_arrival_port))), partner_arrival_iso3))
}

# Map of the US purse seiners' carrier encounters, coloured by the carrier's next port
fig_q3_us_ps_enc_map <- function(x, areas_all, wcpfc, high_seas, land, path, ports = q3_enc_ports, effort = NULL, cell = 0.5) {
  crs <- gg_crs(lat_ts = 0, lon_0 = 180)
  L <- gg_layers_data(areas_all, wcpfc, high_seas, land, crs)
  set.seed(1)
  j <- 0.25  # jitter (degrees) so that repeated encounters at the same spot stay visible
  x <- x |> dplyr::mutate(jlon = lon + stats::runif(dplyr::n(), -j, j), jlat = lat + stats::runif(dplyr::n(), -j, j))
  p0 <- gg_proj(x$jlon, x$jlat, crs); x$x <- p0[, 1]; x$y <- p0[, 2]
  ord <- names(sort(table(x$carrier_next), decreasing = TRUE))
  x$carrier_next <- factor(x$carrier_next, levels = ord)
  # fixed colours per port (no yellow: the shading uses the purse seine colour of the Pago Pago carrier map)
  port_col <- c(`Bangkok (THA)` = "#c0392b", `Songkhla (THA)` = "#7a3b2e", `Majuro (MHL)` = "#2a6fc4",
                `Funafuti (TUV)` = "#0d366b", `Pohnpei (FSM)` = "#7b4fa0")
  pal <- port_col[ord]
  pal[is.na(pal)] <- "#4a8c3f"; names(pal) <- ord
  n <- table(x$carrier_next)
  labs <- stats::setNames(sprintf("%s (%d)", ord, as.integer(n[ord])), ord)
  nxt <- function(v) { t <- sort(table(droplevels(v)), decreasing = TRUE); paste(sprintf("%s %d", sub(" \\(.*$", "", names(t)), as.integer(t)), collapse = ", ") }
  lab <- x |> dplyr::group_by(setting) |>
    dplyr::summarise(lon = mean(lon), lat = min(lat), n = dplyr::n(), y0 = min(year), y1 = max(year),
                     dur = stats::median(duration_hours), nx = nxt(carrier_next), .groups = "drop") |>
    dplyr::mutate(label = sprintf("%s, %s: %d encounters (median %s h)\nCarrier's next port: %s", setting,
                                  ifelse(y0 == y1, y0, paste0(y0, "-", y1)), n, round(dur), nx))
  # the fishing grounds label goes in a fixed place (the encounters are scattered)
  lab$lon[lab$setting == "On the fishing grounds"] <- 161; lab$lat[lab$setting == "On the fishing grounds"] <- -3.5
  lab$lat[lab$setting != "On the fishing grounds"] <- lab$lat[lab$setting != "On the fishing grounds"] - 0.6
  pl <- gg_proj(lab$lon, lab$lat, crs); lab$x <- pl[, 1]; lab$y <- pl[, 2]
  # next ports of the carriers that fall inside the map, drawn as squares in their colour
  mk <- data.frame(port = c("Pohnpei", "Funafuti", "Majuro"), lat = c(6.97, -8.52, 7.09), lon = c(158.21, 179.20, 171.38),
                   key = c("Pohnpei (FSM)", "Funafuti (TUV)", "Majuro (MHL)"))
  mk <- mk[mk$key %in% ord, ]
  pt <- gg_proj(mk$lon, mk$lat, crs); mk$x <- pt[, 1]; mk$y <- pt[, 2]
  pp <- gg_proj(-170.69, -14.28, crs)
  e <- gg_ext(c(146, -166), c(-17, 11), crs)
  # fishing of the purse seiners on the trips where they met a carrier, before their last encounter (cell centres)
  # Cells holding an encounter off a port are left out: the "fishing" there is time spent waiting or alongside the
  # carrier that GFW's model scores as fishing (up to 549 h in one cell off Funafuti)
  ef <- NULL; drop_h <- 0
  if (!is.null(effort)) {
    bin <- function(v) floor(round(v / cell, 6)) * cell
    lon180 <- function(v) ((v + 180) %% 360) - 180
    enc_cells <- x |> dplyr::filter(setting != "On the fishing grounds") |>
      dplyr::distinct(lon_bin = bin(lon180(lon)), lat_bin = bin(lat))
    ef <- effort |> dplyr::filter(before > 0) |> dplyr::mutate(lon_bin = bin(lon180(lon_bin)))
    drop <- dplyr::semi_join(ef, enc_cells, by = c("lon_bin", "lat_bin"))
    drop_h <- sum(drop$before)
    ef <- dplyr::anti_join(ef, enc_cells, by = c("lon_bin", "lat_bin")) |>
      dplyr::mutate(lon = lon_bin + cell / 2, lat = lat_bin + cell / 2)
    pe <- gg_proj(ef$lon, ef$lat, crs); ef$x <- pe[, 1]; ef$y <- pe[, 2]
  }
  px <- function(v) diff(gg_proj(c(180, 180 + v), c(0, 0), crs)[, 1])
  p <- ggplot2::ggplot() + gg_ocean(L)
  if (!is.null(ef)) p <- p +
    ggplot2::geom_tile(data = ef, ggplot2::aes(x, y, alpha = before), fill = enc_met_col[["Met non-US purse seiners"]], width = px(cell), height = px(cell)) +
    ggplot2::scale_alpha_continuous(trans = "log10", range = c(0.08, 1), name = "Fishing hours before the last encounter",
                                    breaks = c(1, 5, 25), labels = scales::comma_format(accuracy = 1),
                                    guide = ggplot2::guide_legend(override.aes = list(fill = enc_met_col[["Met non-US purse seiners"]]), order = 2))
  p <- p +
    gg_lines(L, e, sectors = FALSE, nrow = 1, mon_names = TRUE) +
    ggnewscale::new_scale_colour() +
    ggplot2::geom_point(data = x, ggplot2::aes(x, y, fill = carrier_next), shape = 21, size = 2.6, colour = "black", stroke = 0.3, alpha = 0.9) +
    ggplot2::scale_fill_manual(values = pal, labels = labs, name = "Carrier's next port (encounters)",
                               guide = ggplot2::guide_legend(override.aes = list(size = 3.5, shape = 21), order = 1, nrow = 1)) +
    ggplot2::geom_label(data = lab, ggplot2::aes(x, y, label = label), vjust = 1, size = 3.1, linewidth = 0.2,
                        fill = scales::alpha("white", 0.85), colour = gg_col$ink, lineheight = 0.95) +
    ggplot2::geom_point(data = mk, ggplot2::aes(x, y), shape = 22, size = 3.6, fill = pal[mk$key], colour = "white", stroke = 0.8) +
    ggplot2::geom_text(data = mk, ggplot2::aes(x, y, label = port), vjust = -1, size = 3.2, fontface = "bold", colour = gg_col$ink) +
    ggplot2::annotate("point", x = pp[1, 1], y = pp[1, 2], shape = 24, size = 3.4, fill = "black", colour = "white") +
    ggplot2::annotate("text", x = pp[1, 1], y = pp[1, 2], label = "Pago Pago", vjust = -1.1, size = 3.3, fontface = "bold", colour = gg_col$ink) +
    ggplot2::coord_sf(crs = crs, xlim = e$x, ylim = e$y, expand = FALSE) +
    ggplot2::labs(title = "Where the US purse seiners met carriers at sea",
                  subtitle = sprintf("Published encounters between a carrier and a US purse seiner, January 2015 - September 2026 (%d encounters, %d purse seiners, %d carriers), all inside\nother countries' EEZs. Colour: the next port the carrier arrived at (squares: those ports, if inside the map).\nPoints are spread slightly so that repeated encounters at one spot stay visible%s",
                                     nrow(x), dplyr::n_distinct(x$fleet_ssvid), dplyr::n_distinct(x$partner_ssvid),
                                     if (is.null(ef)) "" else sprintf("\nShading: fishing by those purse seiners on the same trips, before their last encounter with a carrier (%s hours, %s degree cells). Not shown: %s hours in the\ncells of the encounters off Pohnpei and Funafuti, mostly time spent waiting or alongside the carrier",
                                                                      scales::comma(sum(ef$before)), cell, scales::comma(drop_h))),
                  x = NULL, y = NULL) + gg_theme(12) + ggplot2::theme(legend.box = "vertical")
  asp <- diff(e$y) / diff(e$x)
  gg_save(p, path, 14, min(12, 13 * asp + 3.1))
}

# Table: the US purse seiners' carrier encounters by year
# Encounters per year (and total) with the fishing hours that could have left on the carriers (q3_hours_route,
# year of the carrier's arrival)
tab_q3_us_ps_enc <- function(x, hr, path) {
  cnt <- function(v) { t <- sort(table(v), decreasing = TRUE); paste(sprintf("%s %d", names(t), as.integer(t)), collapse = ", ") }
  f <- function(d) d |> dplyr::summarise(
    Encounters = dplyr::n(),
    `Purse seiners` = dplyr::n_distinct(fleet_ssvid),
    Carriers = dplyr::n_distinct(partner_ssvid),
    `Carrier flags (encounters)` = cnt(partner_flag),
    `Where (encounters)` = cnt(setting),
    `Carrier trips` = dplyr::n_distinct(partner_trip_id),
    `Carriers' next port (trips)` = cnt(dplyr::distinct(dplyr::pick(partner_trip_id, carrier_next))$carrier_next))
  t <- dplyr::bind_rows(x |> dplyr::group_by(Year = as.character(year)) |> f(),
                        x |> f() |> dplyr::mutate(Year = "Total"))
  h <- hr |> dplyr::filter(route == dplyr::last(levels(route))) |>
    dplyr::group_by(Year = as.character(year)) |> dplyr::summarise(h = sum(hours), .groups = "drop")
  h <- dplyr::bind_rows(h, dplyr::tibble(Year = "Total", h = sum(h$h)))
  t <- t |> dplyr::left_join(h, by = "Year") |>
    dplyr::mutate(`Fishing hours before the encounters` = scales::comma(dplyr::coalesce(h, 0), 1)) |> dplyr::select(-h)
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(t, path)
  path
}

# Trips of the US purse seiners on which they met a carrier, with the end of the last such encounter on each trip (for
# carrier_fleet_cells(), same columns as prep_carrier_pp_fleet_trips())
prep_q3_enc_fleet_trips <- function(x, trips) {
  x |> dplyr::filter(!is.na(fleet_trip_id)) |>
    dplyr::group_by(trip_id = fleet_trip_id) |>
    dplyr::summarise(ssvid = dplyr::first(fleet_ssvid), flag = dplyr::first(fleet_flag),
                     fleet_group = dplyr::first(as.character(fleet_group)),
                     carriers = paste(sort(unique(partner_ssvid)), collapse = ", "),
                     encounters = dplyr::n_distinct(encounter_id), last_encounter_time = max(end_time), .groups = "drop") |>
    dplyr::inner_join(dplyr::select(trips, trip_id, departure_time, arrival_time), by = "trip_id")
}

# ---- Fishing hours by the port where they could have arrived (purse seiner or carrier) ----------------------------

# Split of each encounter trip's fishing (hourly file, carrier_fleet_hourly()) between the
# carriers met and the purse seiner itself: fishing up to an encounter goes to that carrier's next port (fishing
# between two encounters goes to the carrier of the later one), fishing after the last encounter stays with the
# purse seiner. Returns the share of each trip's fishing hours per destination.
q3_carrier_split <- function(hourly_path, x) {
  h <- readr::read_csv(hourly_path, show_col_types = FALSE, col_types = readr::cols(trip_id = "c")) |>
    dplyr::mutate(hour = as.POSIXct(hour, tz = "UTC"))
  e <- x |> dplyr::filter(!is.na(fleet_trip_id)) |>
    dplyr::transmute(trip_id = fleet_trip_id, end_time,
                     carrier_port = paste0(partner_arrival_port, " (", partner_arrival_iso3, ")"),
                     carrier_year = as.integer(format(partner_arrival_time, "%Y")))
  to_carrier <- h |> dplyr::inner_join(e, by = "trip_id", relationship = "many-to-many") |>
    dplyr::filter(hour <= end_time) |>
    dplyr::group_by(trip_id, hour) |> dplyr::slice_min(end_time, n = 1, with_ties = FALSE) |> dplyr::ungroup()
  own <- dplyr::anti_join(h, to_carrier, by = c("trip_id", "hour"))
  dplyr::bind_rows(dplyr::transmute(to_carrier, trip_id, route = "carrier", port = carrier_port, carrier_year, fishing_hours),
                   dplyr::transmute(own, trip_id, route = "own", port = NA_character_, carrier_year = NA_integer_, fishing_hours)) |>
    dplyr::group_by(trip_id, route, port, carrier_year) |> dplyr::summarise(h = sum(fishing_hours), .groups = "drop") |>
    dplyr::group_by(trip_id) |> dplyr::mutate(share = h / sum(h)) |> dplyr::ungroup()
}

# Pre-arrival fishing hours (inside WCPFC) of every arrival after fishing, allocated to the port where they could have
# arrived: the purse seiner's port, or, on trips with a carrier encounter, the carriers' next ports by the split above
# (the year is then the carrier's year of arrival). Fishing before an encounter is all given to the carrier: an upper
# bound, since an encounter does not confirm a transshipment. Route "all" repeats every trip's fishing at the purse
# seiner's port, as if there were no encounters.
q3_hours_by_route <- function(pre, split) {
  arr <- pre |> dplyr::group_by(trip_id, effort_trip_id, port, year) |>
    dplyr::summarise(hours = sum(fishing_hours), .groups = "drop")
  s <- dplyr::rename(split, effort_trip_id = trip_id, dest = port)
  with_enc <- arr |> dplyr::inner_join(s, by = "effort_trip_id", relationship = "many-to-many") |>
    dplyr::transmute(route, port = dplyr::if_else(route == "own", port, dest),
                     year = dplyr::if_else(route == "own", as.integer(year), carrier_year), hours = hours * share)
  no_enc <- arr |> dplyr::anti_join(s, by = "effort_trip_id") |>
    dplyr::transmute(route = "own", port, year = as.integer(year), hours)
  all <- dplyr::transmute(arr, route = "all", port, year = as.integer(year), hours)
  dplyr::bind_rows(all, with_enc, no_enc) |>
    dplyr::mutate(route = factor(route, levels = c("all", "own", "carrier"),
                                 labels = c("All fishing at the purse seiners' arrival port (encounters not considered)",
                                            "Arrived with the purse seiners", "Arrived with a carrier met at sea (upper bound)"))) |>
    dplyr::group_by(route, port, year) |> dplyr::summarise(hours = sum(hours), .groups = "drop")
}

# Figure: fishing hours per year by the port where they could have arrived, with the purse seiners or with a carrier
# Fishing hours of the US purse seiners per year: the hours that arrived with the purse seiner and those that could
# have left on a carrier met at sea (fishing before an encounter, counted in the year of the carrier's arrival).
# Legend labels give each part's share of all hours; red labels the carrier share per year.
fig_q3_hours_route <- function(hr, a, path) {
  r <- levels(hr$route)
  d <- hr |> dplyr::filter(year >= 2015, year <= 2026, route %in% r[2:3]) |>
    dplyr::mutate(part = dplyr::if_else(route == r[3], "carrier", "vessel")) |>
    dplyr::group_by(year, part) |> dplyr::summarise(hours = sum(hours), .groups = "drop")
  sh <- d |> dplyr::group_by(part) |> dplyr::summarise(h = sum(hours)) |> dplyr::mutate(p = h / sum(h))
  lab <- c(vessel = sprintf("Arrived with the purse seiner (%s)", scales::percent(sh$p[sh$part == "vessel"], 1)),
           carrier = sprintf("Could have left on a carrier met at sea (%s, upper bound)", scales::percent(sh$p[sh$part == "carrier"], 1)))
  d <- dplyr::mutate(d, part = factor(lab[part], levels = lab[c("vessel", "carrier")]),
                     year = factor(year, levels = q2_year_levels(a$year)))
  tot <- d |> dplyr::group_by(year) |>
    dplyr::summarise(car = sum(hours[part == lab[["carrier"]]]), hours = sum(hours), .groups = "drop") |>
    dplyr::filter(car > 0) |> dplyr::mutate(lab = dplyr::if_else(car / hours < 0.005, "<1%", scales::percent(car / hours, accuracy = 1)))
  p <- ggplot2::ggplot(d, ggplot2::aes(year, hours, fill = part)) + ggplot2::geom_col(width = 0.75) +
    ggplot2::geom_text(data = tot, ggplot2::aes(year, car, label = lab), inherit.aes = FALSE, vjust = -0.4,
                       size = 4.8, fontface = "bold", colour = "#c0392b") +
    ggplot2::scale_fill_manual(values = stats::setNames(c("#c0392b", "#c5cacf"), lab[c("carrier", "vessel")]), name = NULL,
                               breaks = unname(lab[c("vessel", "carrier")])) +
    ggplot2::scale_y_continuous(labels = scales::comma, expand = ggplot2::expansion(mult = c(0, 0.08))) + gg_year_axis() +
    ggplot2::labs(title = "US purse seine fishing that could have left on a carrier",
                  subtitle = "Fishing hours inside the WCPFC Convention Area on the trips before an arrival, per year. On trips with an encounter with a carrier, the fishing before\nthe encounter is counted with the carrier (year of the carrier's arrival) and the fishing after it with the purse seiner",
                  x = NULL, y = "Fishing hours") + gg_theme(12) + gg_bars_theme() + ggplot2::guides(fill = ggplot2::guide_legend(nrow = 1))
  gg_save(p, path, 13, 6.5)
}

# Table F.1 support (report chapter 3): where the US purse seiners fished on the trips before an arrival (any port),
# by zone, and how much of it was in the 0-50 km ring around each monument. Hours and shares of all pre-arrival hours.
tab_q3_zones <- function(effort, pre, path) {
  tot <- sum(pre$fishing_hours)
  z <- function(cls) sum(pre$fishing_hours[pre$area_class %in% cls])
  mon <- c("PIHMNM 50-200 nm", "PIHMNM other areas", "Rose Atoll", "Papahānaumokuākea")
  as <- c("American Samoa N", "American Samoa C", "American Samoa SE")
  zones <- data.frame(
    Zone = c("Other countries' EEZs", "High seas", "US EEZs", "  American Samoa EEZ", "  Other US EEZs",
             "  Inside a monument", "All zones"),
    hours = c(z("Other EEZs"), z("High seas"), z(c(as, "Other US EEZs", mon)), z(as), z("Other US EEZs"), z(mon), tot))
  stopifnot(abs(sum(zones$hours[c(1, 2, 3)]) - tot) < 1e-6)  # the three top-level zones cover all pre-arrival hours
  nm <- c(`PIHMNM-JO` = "Johnston", `PIHMNM-JV` = "Jarvis", `PIHMNM-WK` = "Wake", `PIHMNM-HB` = "Howland and Baker",
          `PIHMNM-PK` = "Kingman and Palmyra", `RAMNM-RA` = "Rose Atoll", `PMNM-PM` = "Papahānaumokuākea")
  r <- effort |> dplyr::filter(grepl("-buf", area_id), trip_id %in% pre$effort_trip_id) |>
    dplyr::mutate(m = unname(nm[sub("-buf.*", "", area_id)])) |>
    dplyr::group_by(m) |> dplyr::summarise(hours = sum(fishing_hours), .groups = "drop")
  rings <- data.frame(Zone = paste0("0-50 km ring: ", unname(nm)), hours = unname(sapply(nm, function(x) sum(r$hours[r$m == x]))))
  rings <- rbind(rings, data.frame(Zone = "0-50 km ring: all monuments", hours = sum(r$hours)))
  t <- rbind(zones, rings)
  t$pct <- 100 * t$hours / tot
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(t, path)
  path
}
