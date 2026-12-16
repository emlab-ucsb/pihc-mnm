# The per-question files that pipelines 02 / 03 cut in R from the downloads of pipeline 01 (data/bq/ -> data/derived/)

# ---- Trips: the per-question trip files, from trips.csv.gz and trip_effort_by_area.csv.gz ----------------------------
# Each function reproduces one former download query (named in its comment; in git history). Text in, text out for the
# columns passed through (so values are not reformatted); numbers parsed only where summed.

read_csv_text <- function(path) readr::read_csv(path, col_types = readr::cols(.default = "c"), na = "", progress = FALSE)
ports_v2_cols <- c("departure_port", "departure_iso3", "departure_lat", "departure_lon",
                 "arrival_port", "arrival_iso3", "arrival_lat", "arrival_lon")
trip_seq_cols <- c("prev_trip_id", "prev_departure_port", "prev_departure_time", "prev_arrival_port", "prev_arrival_time",
                 "prev_duration_hours", "prev_fishing_hours", "next_trip_id", "next_departure_time", "next_arrival_port",
                 "next_arrival_time", "next_duration_hours", "next_fishing_hours")
# columns of the trips table (trips), in order
trip_table_cols <- function(tr) setdiff(names(tr), c(paste0(ports_v2_cols, "_v2"), trip_seq_cols,
                                                  "is_port_arrival", "is_port_departure", "is_prev_of_arrival"))

# Ports of the current anchorage table in place of the named_anchorages view ones (as q2_port_trips / q3_fleet_trips)
with_ports_v2 <- function(tr) {
  for (p in ports_v2_cols) tr[[p]] <- tr[[paste0(p, "_v2")]]
  tr
}

# Q2 Pago Pago trips (sql/q2_port_trips.sql)
trips_q2 <- function(tr) {
  tr <- with_ports_v2(tr)
  tr <- tr[tr$is_port_arrival %in% "TRUE" | tr$is_port_departure %in% "TRUE" | tr$is_prev_of_arrival %in% "TRUE", ]
  tr[c(trip_table_cols(tr), trip_seq_cols, "is_port_arrival", "is_port_departure", "is_prev_of_arrival")]
}

# Q3 US purse seine trips (sql/q3_fleet_trips.sql): previous / next trip recomputed within the fleet
trips_q3 <- function(tr, classes = c("tuna_purse_seines", "purse_seines", "other_purse_seines")) {
  tr <- with_ports_v2(tr)
  tr <- tr[tr$flag %in% "USA" & tr$vessel_class %in% classes, trip_table_cols(tr)]
  tr <- dplyr::arrange(tr, ssvid, vessel_id, arrival_time)
  tr <- dplyr::mutate(dplyr::group_by(tr, ssvid, vessel_id),
    prev_trip_id = dplyr::lag(trip_id), prev_departure_port = dplyr::lag(departure_port),
    prev_departure_time = dplyr::lag(departure_time), prev_arrival_port = dplyr::lag(arrival_port),
    prev_arrival_time = dplyr::lag(arrival_time), prev_duration_hours = dplyr::lag(duration_hours),
    prev_fishing_hours = dplyr::lag(fishing_hours), next_trip_id = dplyr::lead(trip_id),
    next_departure_time = dplyr::lead(departure_time), next_arrival_port = dplyr::lead(arrival_port),
    next_arrival_time = dplyr::lead(arrival_time), next_duration_hours = dplyr::lead(duration_hours),
    next_fishing_hours = dplyr::lead(fishing_hours))
  dplyr::ungroup(tr)
}

# Hawaiʻi box (main Hawaiian Islands anchorages), as in the SQL: BETWEEN on the named_anchorages view coordinates
in_hawaii_box <- function(lat, lon) {
  lat <- as.numeric(lat); lon <- as.numeric(lon)
  lat >= 18 & lat <= 23 & lon >= -161 & lon <= -154
}

# US drifting longline trips by vessel and port pair (sql/report_ll_trip_ports_us.sql)
ll_trip_port_pairs <- function(tr) {
  x <- tr[tr$flag %in% "USA" & tr$vessel_class %in% "drifting_longlines", ]
  x$departure_hawaii <- in_hawaii_box(x$departure_lat, x$departure_lon)
  x$arrival_hawaii <- in_hawaii_box(x$arrival_lat, x$arrival_lon)
  sum_na <- function(v) if (all(is.na(v))) NA_real_ else sum(v, na.rm = TRUE)
  dplyr::summarise(
    dplyr::group_by(x, ssvid, departure_port, departure_iso3, arrival_port, arrival_iso3, departure_hawaii, arrival_hawaii),
    trips = dplyr::n(), trips_fishing = sum(as.numeric(fishing_hours) > 0, na.rm = TRUE),
    duration_hours = sum_na(as.numeric(duration_hours)), fishing_hours = sum_na(as.numeric(fishing_hours)), .groups = "drop")
}

# Hawaiʻi longline trips x area with fishing (sql/report_hi_ll_trip_effort_us.sql)
hi_ll_trip_effort <- function(tr, ef) {
  t <- tr[tr$flag %in% "USA" & tr$vessel_class %in% "drifting_longlines" &
            in_hawaii_box(tr$departure_lat, tr$departure_lon) %in% TRUE & in_hawaii_box(tr$arrival_lat, tr$arrival_lon) %in% TRUE,
          c("trip_id", "ssvid", "departure_time", "departure_port", "arrival_port", "duration_hours", "distance_km")]
  e <- ef[(startsWith(ef$area_id, "PMNM-PM-") | ef$area_id %in% "EEZ-HI" | ef$layer %in% "region") &
            as.numeric(ef$fishing_hours) > 0, c("trip_id", "layer", "area_id", "fishing_hours")]
  x <- dplyr::inner_join(t, e, by = "trip_id")
  dplyr::summarise(dplyr::group_by(x, trip_id, ssvid, departure_time, departure_port, arrival_port, duration_hours,
                                   distance_km, layer, area_id),
                   fishing_hours = sum(as.numeric(fishing_hours)), .groups = "drop")
}

# Public comment: Honolulu-to-Honolulu US longline trips with their fishing by area (sql/public_comment_hi_ll_trips.sql)
pc_hi_ll_trips <- function(tr, ef) {
  t <- tr[tr$flag %in% "USA" & tr$vessel_class %in% "drifting_longlines" & tr$departure_port %in% "HONOLULU" &
            tr$departure_iso3 %in% "USA" & tr$arrival_port %in% "HONOLULU" & tr$arrival_iso3 %in% "USA", trip_table_cols(tr)]
  e <- ef[ef$trip_id %in% t$trip_id, ]
  h <- as.numeric(e$fishing_hours)
  is <- function(cond) ifelse(cond %in% TRUE, h, 0)
  tmin <- function(v) { v <- v[!is.na(v)]; if (length(v)) min(v) else NA_character_ }
  tmax <- function(v) { v <- v[!is.na(v)]; if (length(v)) max(v) else NA_character_ }
  jo <- e$area_id %in% "PIHMNM-JO-expansion"
  a <- dplyr::summarise(dplyr::group_by(dplyr::mutate(e,
      h_jo = is(jo), h_jo_open = is(jo & e$area_status %in% "open"), h_jo_closed = is(jo & e$area_status %in% "closed"),
      f_jo = ifelse(jo, first_fishing_time, NA), l_jo = ifelse(jo, last_fishing_time, NA),
      h_core = is(e$area_id %in% "PIHMNM-JO-core"),
      h_buf = is(e$area_id %in% c("PIHMNM-JO-buf10", "PIHMNM-JO-buf25", "PIHMNM-JO-buf50")),
      h_mon = is(e$layer %in% "monument"), h_mon_closed = is(e$layer %in% "monument" & e$area_status %in% "closed"),
      h_pm = is(e$area_id %in% "PMNM-PM-expansion"), h_hi = is(e$area_id %in% "EEZ-HI"),
      h_us = is(e$area_id %in% "REGION-US"), h_hs = is(e$area_id %in% "REGION-HS"),
      h_oth = is(e$area_id %in% "REGION-OTHER"), h_reo = is(e$layer %in% "region" & e$in_reopening %in% "TRUE")), trip_id),
    fishing_hours_jo_band = sum(h_jo), fishing_hours_jo_band_open = sum(h_jo_open),
    fishing_hours_jo_band_closed = sum(h_jo_closed), jo_band_first_fishing_time = tmin(f_jo),
    jo_band_last_fishing_time = tmax(l_jo), fishing_hours_jo_core = sum(h_core), fishing_hours_jo_buffers = sum(h_buf),
    fishing_hours_monuments = sum(h_mon), fishing_hours_monuments_closed = sum(h_mon_closed),
    fishing_hours_pmnm_expansion = sum(h_pm), fishing_hours_eez_hi = sum(h_hi), fishing_hours_us_eez = sum(h_us),
    fishing_hours_high_seas = sum(h_hs), fishing_hours_other_eez = sum(h_oth), fishing_hours_in_reopening = sum(h_reo),
    .groups = "drop")
  dplyr::left_join(t, a, by = "trip_id")
}

# Trip effort rows of a set of trips (sql/q2_port_trip_effort_by_area.sql, sql/q3_fleet_trip_effort_by_area.sql)
trip_effort_of <- function(ef, trip_ids) ef[ef$trip_id %in% trip_ids, ]

# Write a data frame to a CSV and return its path (for format = "file" targets)
write_csv_path <- function(x, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(x, path)
  path
}

# The per-question trip files of pipeline 02 (q2 / q3 trips and their effort by area, US longline port pairs, Hawaiʻi
# longline trip effort), written to `dir` from the two trip downloads of pipeline 01; returns their paths, named
write_trip_files <- function(trips_path, effort_path, dir) {
  tr <- read_csv_text(trips_path)
  ef <- read_csv_text(effort_path)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  q2 <- trips_q2(tr)
  q3 <- trips_q3(tr)
  out <- list(
    q2_pago_pago_trips.csv = q2,
    q2_pago_pago_trip_effort_by_area.csv = trip_effort_of(ef, q2$trip_id),
    q3_us_ps_trips.csv = q3,
    q3_us_ps_trip_effort_by_area.csv = trip_effort_of(ef, q3$trip_id),
    ll_trip_ports_us.csv = ll_trip_port_pairs(tr),
    hi_ll_trip_effort_us.csv = hi_ll_trip_effort(tr, ef))
  vapply(names(out), function(n) { p <- file.path(dir, n); readr::write_csv(out[[n]], p); p }, character(1))
}

# ---- Carrier fleet fishing: the fishing positions of the trips that met carriers, cut per question --------------------
# carrier_fleet_fishing_positions.csv.gz (pipeline 01): fishing positions (ssvid, timestamp, hours, lon_bin, lat_bin) of
# every trip of the fishing vessels that met a carrier. Joined here to a trip list as the former SQL downloads did
# (sql/q2_carrier_pp_fleet_effort.sql, sql/q3_carrier_fleet_fishing_hourly.sql, in git history): same vessel,
# departure_time < timestamp <= arrival_time, and inside the merged time windows of the trips in `window_trips`.
read_carrier_positions <- function(path) {
  readr::read_csv(path, col_types = readr::cols(ssvid = "c", timestamp = "T", .default = "d"), progress = FALSE)
}

join_trip_positions <- function(pos, trips, window_trips = trips) {
  w <- dplyr::arrange(window_trips, departure_time)
  g <- cumsum(c(TRUE, utils::tail(w$departure_time, -1) > cummax(as.numeric(w$arrival_time))[-nrow(w)]))
  win <- dplyr::summarise(dplyr::group_by(dplyr::mutate(w, g = g), g), a = min(departure_time), b = max(arrival_time),
                          .groups = "drop")
  # timestamps are compared to the windows at whole seconds, as the TIMESTAMP literals of the SQL
  ws <- function(x) as.POSIXct(format(x, "%Y-%m-%d %H:%M:%S", tz = "UTC"), tz = "UTC")
  in_win <- Reduce(`|`, lapply(seq_len(nrow(win)), function(i) pos$timestamp > ws(win$a[i]) & pos$timestamp <= ws(win$b[i])))
  p <- pos[in_win, ]
  t <- dplyr::mutate(trips, departure_time = ws(departure_time), arrival_time = ws(arrival_time),
                     last_encounter_time = ws(last_encounter_time))
  dplyr::inner_join(p, dplyr::select(t, trip_id, ssvid, departure_time, arrival_time, last_encounter_time),
                    dplyr::join_by(ssvid, timestamp > departure_time, timestamp <= arrival_time))
}

# Fishing hours per trip x grid cell, before / after the trip's last encounter, written to `path`
carrier_fleet_cells <- function(pos, trips, path, window_trips = trips) {
  x <- dplyr::summarise(dplyr::group_by(join_trip_positions(pos, trips, window_trips), trip_id, lon_bin, lat_bin),
    fishing_hours_before = sum(ifelse(timestamp <= last_encounter_time, hours, 0)),
    fishing_hours_after = sum(ifelse(timestamp <= last_encounter_time, 0, hours)), .groups = "drop")
  write_csv_path(x, path)
}

# Fishing hours per trip x hour (UTC), written to `path`
carrier_fleet_hourly <- function(pos, trips, path) {
  x <- dplyr::summarise(
    dplyr::group_by(dplyr::mutate(join_trip_positions(pos, trips),
                                  hour = format(lubridate::floor_date(timestamp, "hour"), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
                    trip_id, hour), fishing_hours = sum(hours), .groups = "drop")
  write_csv_path(x, path)
}
