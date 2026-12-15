# Helpers of the v2 data pull (_targets_01_data_pull_v2.R; plan in notes/2026-12-15-sql-pipeline-plan.md)

# Create the BigQuery dataset if it does not exist (same location as the source dataset, so queries can read
# both). Returns the dataset id.
bq_ensure_dataset <- function(bq_project, bq_dataset, location = "US") {
  ds <- bigrquery::bq_dataset(bq_project, bq_dataset)
  if (!bigrquery::bq_dataset_exists(ds)) bigrquery::bq_dataset_create(ds, location = location)
  paste(bq_project, bq_dataset, sep = ".")
}

# run_gfw_query_and_save_table() with a cost cap: dry-run first and stop above `max_gb` (v2 rule: 50 GB per query)
run_v2_query_and_save_table <- function(sql, bq_table_name, bq_dataset, billing_project, bq_project, max_gb = 50) {
  bq_dry_run_check(sql, billing_project, max_gb = max_gb)
  dest <- bigrquery::bq_table(bq_project, bq_dataset, bq_table_name)
  job <- bigrquery::bq_perform_query(sql, billing = billing_project, destination_table = dest,
                                     write_disposition = "WRITE_TRUNCATE")
  bigrquery::bq_job_wait(job, quiet = TRUE)
  # billed bytes (the dry run is an upper bound; clustering on flag prunes the US-only queries)
  message(sprintf("Billed: %.2f GB (%s)",
                  as.numeric(bigrquery::bq_job_meta(job)$statistics$query$totalBytesBilled) / 1e9, bq_table_name))
  bigrquery::bq_table_meta(dest)
}

# Compare a v2 table with the current one: row counts and the rows of each that the other does not have
# (EXCEPT DISTINCT both ways, all columns in the same order). Zero and zero = the same rows. Dry-run first (max_gb).
bq_compare_tables <- function(new, old, billing_project, max_gb = 50) {
  sql <- sprintf(
    "SELECT
       (SELECT COUNT(*) FROM `%1$s`) AS rows_new,
       (SELECT COUNT(*) FROM `%2$s`) AS rows_old,
       (SELECT COUNT(*) FROM (SELECT * FROM `%1$s` EXCEPT DISTINCT SELECT * FROM `%2$s`)) AS new_not_in_old,
       (SELECT COUNT(*) FROM (SELECT * FROM `%2$s` EXCEPT DISTINCT SELECT * FROM `%1$s`)) AS old_not_in_new",
    new, old)
  bq_dry_run_check(sql, billing_project, max_gb = max_gb)
  out <- bigrquery::bq_table_download(bigrquery::bq_project_query(billing_project, sql))
  out$new <- new
  out$old <- old
  out
}

# Run a query and write its result to a CSV (.csv.gz compressed): dry-run first and stop above `max_gb`. Unlike
# download_bq_query_to_csv(), no offline shortcut: the v2 downloads always query BigQuery.
v2_download_query_to_csv <- function(sql, path, billing_project, max_gb = 50) {
  bq_dry_run_check(sql, billing_project, max_gb = max_gb)
  job <- bigrquery::bq_perform_query(sql, billing = billing_project)
  bigrquery::bq_job_wait(job, quiet = TRUE)
  meta <- bigrquery::bq_job_meta(job)
  # billed bytes (the dry run is an upper bound; clustering on flag prunes the US-only queries)
  message(sprintf("Billed: %.2f GB (%s)", as.numeric(meta$statistics$query$totalBytesBilled) / 1e9, basename(path)))
  tb <- bigrquery::as_bq_table(meta$configuration$query$destinationTable)
  d <- bigrquery::bq_table_download(tb, n_max = Inf, bigint = "numeric", quiet = TRUE)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(d, path)
  path
}

# Compare a v2 download with the current one, as values (row order and number formatting do not matter). Both files are
# read as text. `keys` (default: every column that is not numeric with decimals) must match exactly and pair the rows;
# the other numeric columns are compared within `tol`: |x - y| <= tol * max(1, |x|, |y|) (absolute below 1, relative
# above, so floating-point residues around zero, e.g. REGION-OTHER = total - US - high seas, do not count). Returns one
# row: rows in each file, rows only in one of them, paired rows whose numbers differ, and the largest such difference.
v2_compare_csv <- function(new_path, old_path, keys = NULL, tol = 1e-9, ignore = NULL) {
  rd <- function(p) readr::read_csv(p, col_types = readr::cols(.default = "c"), na = "", progress = FALSE)
  a <- rd(new_path)
  b <- rd(old_path)
  a <- a[setdiff(names(a), ignore)]  # columns left out of the comparison (e.g. dropped on purpose in v2)
  b <- b[setdiff(names(b), ignore)]
  out <- function(...) data.frame(file = basename(new_path), ...)
  if (!identical(sort(names(a)), sort(names(b)))) {
    return(out(same_columns = FALSE, rows_new = nrow(a), rows_old = nrow(b), only_new = NA, only_old = NA,
               differing = NA, max_diff = NA))
  }
  b <- b[names(a)]
  is_num <- function(v) { v <- v[!is.na(v) & v != "NA"]; length(v) > 0 && !anyNA(suppressWarnings(as.numeric(v))) }
  num <- names(a)[vapply(names(a), function(n) is_num(c(a[[n]], b[[n]])), logical(1))]
  if (is.null(keys)) keys <- setdiff(names(a), num[vapply(num, function(n) any(grepl("[.eE]", c(a[[n]], b[[n]]))), logical(1))])
  vals <- setdiff(names(a), keys)
  for (k in keys) { a[[k]][is.na(a[[k]])] <- "<NA>"; b[[k]][is.na(b[[k]])] <- "<NA>" }
  j <- dplyr::full_join(dplyr::mutate(a, .in_new = TRUE), dplyr::mutate(b, .in_old = TRUE), by = keys,
                        suffix = c(".new", ".old"), relationship = "many-to-many")
  both <- j[!is.na(j$.in_new) & !is.na(j$.in_old), ]
  diff <- vapply(vals, function(n) {
    x <- both[[paste0(n, ".new")]]; y <- both[[paste0(n, ".old")]]
    if (n %in% num) {
      x <- suppressWarnings(as.numeric(x)); y <- suppressWarnings(as.numeric(y))
      d <- abs(x - y) / pmax(1, abs(x), abs(y))
      d[is.na(x) & is.na(y)] <- 0
      d[xor(is.na(x), is.na(y))] <- Inf
    } else d <- ifelse(is.na(x) & is.na(y), 0, ifelse(!is.na(x) & !is.na(y) & x == y, 0, Inf))
    d
  }, numeric(nrow(both)))
  diff <- matrix(diff, nrow = nrow(both))
  out(same_columns = TRUE, rows_new = nrow(a), rows_old = nrow(b),
      only_new = sum(is.na(j$.in_old)), only_old = sum(is.na(j$.in_new)),
      differing = if (nrow(both) && ncol(diff)) sum(apply(diff, 1, max) > tol) else 0,
      max_diff = if (length(diff)) max(diff) else 0)
}

# Compare a v2 table with the current one in BigQuery, by key: rows only in one of them, and paired rows where any other
# column differs (FLOAT64 within tol * max(1, |x|, |y|), other types exactly, NULLs equal to NULLs). Columns are those
# of the current table. Small tables only (dry-run, max_gb).
bq_compare_tables_by_key <- function(new, old, keys, billing_project, tol = 1e-9, max_gb = 50) {
  parts <- strsplit(old, ".", fixed = TRUE)[[1]]
  cols <- bigrquery::bq_table_download(bigrquery::bq_project_query(billing_project, sprintf(
    "SELECT column_name, data_type FROM `%s.%s.INFORMATION_SCHEMA.COLUMNS` WHERE table_name = '%s'",
    parts[1], parts[2], parts[3])))
  vals <- cols[!cols$column_name %in% keys, ]
  differs <- ifelse(
    vals$data_type == "FLOAT64",
    sprintf("(NOT (n.%1$s IS NULL AND o.%1$s IS NULL) AND (n.%1$s IS NULL OR o.%1$s IS NULL OR ABS(n.%1$s - o.%1$s) > %2$s * GREATEST(1, ABS(n.%1$s), ABS(o.%1$s))))",
            vals$column_name, format(tol, scientific = TRUE)),
    sprintf("(n.%1$s IS DISTINCT FROM o.%1$s)", vals$column_name))
  both <- "n._in_new AND o._in_old"
  # one text key (NULLs included), since a FULL JOIN needs a plain equality
  key <- sprintf("TO_JSON_STRING(STRUCT(%s))", paste(keys, collapse = ", "))
  sql <- paste0(
    "SELECT\n",
    "  COUNTIF(o._in_old IS NULL) AS only_new,\n",
    "  COUNTIF(n._in_new IS NULL) AS only_old,\n",
    "  COUNTIF(", both, " AND (", paste(differs, collapse = " OR "), ")) AS differing,\n  ",
    paste(sprintf("COUNTIF(%s AND %s) AS diff_%s", both, differs, vals$column_name), collapse = ",\n  "), "\n",
    "FROM (SELECT *, TRUE AS _in_new, ", key, " AS _key FROM `", new, "`) n\n",
    "FULL JOIN (SELECT *, TRUE AS _in_old, ", key, " AS _key FROM `", old, "`) o\n",
    "ON n._key = o._key")
  bq_dry_run_check(sql, billing_project, max_gb = max_gb)
  out <- as.data.frame(bigrquery::bq_table_download(bigrquery::bq_project_query(billing_project, sql)))
  diff_cols <- names(out)[startsWith(names(out), "diff_")]
  nonzero <- diff_cols[vapply(diff_cols, function(n) isTRUE(out[[n]] > 0), logical(1))]
  data.frame(new = new, old = old, only_new = out$only_new, only_old = out$only_old, differing = out$differing,
             columns_differing = paste(sub("^diff_", "", nonzero), collapse = ", "))
}

# ---- Trips: the old per-question trip files, rebuilt from trips.csv.gz and trip_effort_by_area.csv.gz ----------------
# Text in, text out for the columns passed through (so values are not reformatted); numbers parsed only where summed.

v2_read_text <- function(path) readr::read_csv(path, col_types = readr::cols(.default = "c"), na = "", progress = FALSE)
v2_num <- function(x) as.numeric(x)
v2_ports_v2 <- c("departure_port", "departure_iso3", "departure_lat", "departure_lon",
                 "arrival_port", "arrival_iso3", "arrival_lat", "arrival_lon")
v2_seq_cols <- c("prev_trip_id", "prev_departure_port", "prev_departure_time", "prev_arrival_port", "prev_arrival_time",
                 "prev_duration_hours", "prev_fishing_hours", "next_trip_id", "next_departure_time", "next_arrival_port",
                 "next_arrival_time", "next_duration_hours", "next_fishing_hours")
# columns of the trips table (pihcmnm_trips / v2_trips), in order
v2_trip_cols <- function(tr) setdiff(names(tr), c(paste0(v2_ports_v2, "_v2"), v2_seq_cols,
                                                  "is_port_arrival", "is_port_departure", "is_prev_of_arrival"))

# Ports of the current anchorage table in place of the named_anchorages view ones (as q2_port_trips / q3_fleet_trips)
v2_with_ports_v2 <- function(tr) {
  for (p in v2_ports_v2) tr[[p]] <- tr[[paste0(p, "_v2")]]
  tr
}

# Q2 Pago Pago trips (sql/q2_port_trips.sql)
v2_trips_q2 <- function(tr) {
  tr <- v2_with_ports_v2(tr)
  tr <- tr[tr$is_port_arrival %in% "TRUE" | tr$is_port_departure %in% "TRUE" | tr$is_prev_of_arrival %in% "TRUE", ]
  tr[c(v2_trip_cols(tr), v2_seq_cols, "is_port_arrival", "is_port_departure", "is_prev_of_arrival")]
}

# Q3 US purse seine trips (sql/q3_fleet_trips.sql): previous / next trip recomputed within the fleet
v2_trips_q3 <- function(tr, classes = c("tuna_purse_seines", "purse_seines", "other_purse_seines")) {
  tr <- v2_with_ports_v2(tr)
  tr <- tr[tr$flag %in% "USA" & tr$vessel_class %in% classes, v2_trip_cols(tr)]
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
v2_in_hawaii <- function(lat, lon) {
  lat <- v2_num(lat); lon <- v2_num(lon)
  lat >= 18 & lat <= 23 & lon >= -161 & lon <= -154
}

# US drifting longline trips by vessel and port pair (sql/report_ll_trip_ports_us.sql)
v2_ll_trip_ports <- function(tr) {
  x <- tr[tr$flag %in% "USA" & tr$vessel_class %in% "drifting_longlines", ]
  x$departure_hawaii <- v2_in_hawaii(x$departure_lat, x$departure_lon)
  x$arrival_hawaii <- v2_in_hawaii(x$arrival_lat, x$arrival_lon)
  sum_na <- function(v) if (all(is.na(v))) NA_real_ else sum(v, na.rm = TRUE)
  dplyr::summarise(
    dplyr::group_by(x, ssvid, departure_port, departure_iso3, arrival_port, arrival_iso3, departure_hawaii, arrival_hawaii),
    trips = dplyr::n(), trips_fishing = sum(v2_num(fishing_hours) > 0, na.rm = TRUE),
    duration_hours = sum_na(v2_num(duration_hours)), fishing_hours = sum_na(v2_num(fishing_hours)), .groups = "drop")
}

# Hawaiʻi longline trips x area with fishing (sql/report_hi_ll_trip_effort_us.sql)
v2_hi_ll_trip_effort <- function(tr, ef) {
  t <- tr[tr$flag %in% "USA" & tr$vessel_class %in% "drifting_longlines" &
            v2_in_hawaii(tr$departure_lat, tr$departure_lon) %in% TRUE & v2_in_hawaii(tr$arrival_lat, tr$arrival_lon) %in% TRUE,
          c("trip_id", "ssvid", "departure_time", "departure_port", "arrival_port", "duration_hours", "distance_km")]
  e <- ef[(startsWith(ef$area_id, "PMNM-PM-") | ef$area_id %in% "EEZ-HI" | ef$layer %in% "region") &
            v2_num(ef$fishing_hours) > 0, c("trip_id", "layer", "area_id", "fishing_hours")]
  x <- dplyr::inner_join(t, e, by = "trip_id")
  dplyr::summarise(dplyr::group_by(x, trip_id, ssvid, departure_time, departure_port, arrival_port, duration_hours,
                                   distance_km, layer, area_id),
                   fishing_hours = sum(v2_num(fishing_hours)), .groups = "drop")
}

# Public comment: Honolulu-to-Honolulu US longline trips with their fishing by area (sql/public_comment_hi_ll_trips.sql)
v2_pc_hi_ll_trips <- function(tr, ef) {
  t <- tr[tr$flag %in% "USA" & tr$vessel_class %in% "drifting_longlines" & tr$departure_port %in% "HONOLULU" &
            tr$departure_iso3 %in% "USA" & tr$arrival_port %in% "HONOLULU" & tr$arrival_iso3 %in% "USA", v2_trip_cols(tr)]
  e <- ef[ef$trip_id %in% t$trip_id, ]
  h <- v2_num(e$fishing_hours)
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
v2_trip_effort_of <- function(ef, trip_ids) ef[ef$trip_id %in% trip_ids, ]

# Rebuild the 7 old trip files in `dir` (same names as the current downloads) and return their paths
v2_write_trip_files <- function(trips_path, effort_path, dir) {
  tr <- v2_read_text(trips_path)
  ef <- v2_read_text(effort_path)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  q2 <- v2_trips_q2(tr)
  q3 <- v2_trips_q3(tr)
  out <- list(
    q2_pago_pago_trips.csv = q2,
    q2_pago_pago_trip_effort_by_area.csv = v2_trip_effort_of(ef, q2$trip_id),
    q3_us_ps_trips.csv = q3,
    q3_us_ps_trip_effort_by_area.csv = v2_trip_effort_of(ef, q3$trip_id),
    ll_trip_ports_us.csv = v2_ll_trip_ports(tr),
    hi_ll_trip_effort_us.csv = v2_hi_ll_trip_effort(tr, ef),
    hi_ll_trips.csv = v2_pc_hi_ll_trips(tr, ef))
  vapply(names(out), function(n) { p <- file.path(dir, n); readr::write_csv(out[[n]], p); p }, character(1))
}

# ---- Encounters: the reduced encounter-vessel trips give the same results as the full download -----------------------
# Runs the report's own functions (r/functions_q2.R, functions_q2_encounters.R, functions_q3.R, sourced in their own
# environment) on the full and the reduced trip files and compares the results with identical(): the encounters with
# their trips (prep_encounters), the carrier trips to Pago Pago and the US purse seine encounter trips.
v2_check_encounter_trips <- function(encounters_csv, full_trips_csv, reduced_trips_csv, wcpfc_gpkg,
                                     port_label = "PAGO PAGO HARBOR", pp_days = 30) {
  e <- new.env()
  for (f in c("r/functions.R", "r/functions_figures_gg.R", "r/functions_q2.R", "r/functions_q2_encounters.R",
              "r/functions_q3.R")) sys.source(f, envir = e)
  wc <- sf::st_read(wcpfc_gpkg, quiet = TRUE)
  raw <- e$read_encounters_csv(encounters_csv)
  run <- function(trips_csv) {
    tr <- e$read_q2_csv(trips_csv)
    enc <- e$prep_encounters(raw, wc, tr, port_label, pp_days)
    list(enc = enc, carrier_pp = e$prep_carrier_pp_fleet_trips(enc, tr),
         q3 = e$prep_q3_enc_fleet_trips(e$q3_us_ps_enc(enc), tr))
  }
  a <- run(full_trips_csv)
  b <- run(reduced_trips_csv)
  data.frame(object = names(a), rows = vapply(a, nrow, 1L), identical = mapply(identical, a, b),
             rows_full_file = nrow(readr::read_csv(full_trips_csv, col_types = readr::cols(.default = "c"))),
             rows_reduced_file = nrow(readr::read_csv(reduced_trips_csv, col_types = readr::cols(.default = "c"))))
}

# ---- Carrier fleet fishing: the 3 current files from one position download ---------------------------------------------
# Positions (ssvid, timestamp, hours, lon_bin, lat_bin) joined to a trip list as the current SQL does: same vessel,
# departure_time < timestamp <= arrival_time, and inside the merged time windows of trips_time_filter_sql() (built
# from `window_trips`).
v2_join_trip_positions <- function(pos, trips, window_trips = trips) {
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

v2_build_carrier_files <- function(positions_csv, encounters_csv, trips_csv, wcpfc_gpkg, dir, port_label = "PAGO PAGO HARBOR",
                             pp_days = 30) {
  e <- new.env()
  for (f in c("r/functions.R", "r/functions_figures_gg.R", "r/functions_q2.R", "r/functions_q2_encounters.R",
              "r/functions_q3.R")) sys.source(f, envir = e)
  tr <- e$read_q2_csv(trips_csv)
  enc <- e$prep_encounters(e$read_encounters_csv(encounters_csv), sf::st_read(wcpfc_gpkg, quiet = TRUE), tr,
                           port_label, pp_days)
  pp_trips <- e$prep_carrier_pp_fleet_trips(enc, tr)
  q3_trips <- e$prep_q3_enc_fleet_trips(e$q3_us_ps_enc(enc), tr)
  pos <- readr::read_csv(positions_csv, col_types = readr::cols(ssvid = "c", timestamp = "T", .default = "d"),
                         progress = FALSE)
  cells <- function(j) dplyr::summarise(dplyr::group_by(j, trip_id, lon_bin, lat_bin),
    fishing_hours_before = sum(ifelse(timestamp <= last_encounter_time, hours, 0)),
    fishing_hours_after = sum(ifelse(timestamp <= last_encounter_time, 0, hours)), .groups = "drop")
  out <- list(
    q2_carrier_pp_fleet_effort.csv = cells(v2_join_trip_positions(pos, pp_trips)),
    q3_us_ps_carrier_fleet_effort.csv = cells(v2_join_trip_positions(
      pos, q3_trips, dplyr::mutate(q3_trips, arrival_time = pmin(arrival_time, last_encounter_time)))),
    q3_us_ps_carrier_fleet_fishing_hourly.csv = dplyr::summarise(
      dplyr::group_by(dplyr::mutate(v2_join_trip_positions(pos, q3_trips),
                                    hour = format(lubridate::floor_date(timestamp, "hour"), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")),
                      trip_id, hour), fishing_hours = sum(hours), .groups = "drop"))
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  vapply(names(out), function(n) { p <- file.path(dir, n); readr::write_csv(out[[n]], p); p }, character(1))
}

# The rows of the combined identity download for the MMSIs of a current identity file, written to `dir` under that
# file's name (to compare it with v2_compare_csv())
v2_identity_subset <- function(identity_csv, old_csv, dir) {
  a <- v2_read_text(identity_csv)
  ids <- unique(v2_read_text(old_csv)$ssvid)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  p <- file.path(dir, basename(old_csv))
  readr::write_csv(a[a$ssvid %in% ids, ], p)
  p
}

# Compare two files as sets of whole rows (for tables without a unique key, e.g. identity periods): sorted text rows,
# numbers normalised to 15 significant digits in `num` columns
v2_compare_rowsets <- function(new_path, old_path, num = character()) {
  rd <- function(p) {
    x <- as.data.frame(readr::read_csv(p, col_types = readr::cols(.default = "c"), na = "", progress = FALSE))
    for (n in num) x[[n]] <- format(suppressWarnings(as.numeric(x[[n]])), digits = 15)
    x <- x[do.call(order, x), , drop = FALSE]
    rownames(x) <- NULL
    x
  }
  a <- rd(new_path)
  b <- rd(old_path)
  data.frame(file = basename(new_path), rows_new = nrow(a), rows_old = nrow(b), identical_rows = identical(a, b))
}

# ---- Pipelines 02 / 03 on the current vs the v2 data: every target compared --------------------------------------------
# For each target built in both stores: R objects with identical() (or all.equal() within `tol` for numbers); file
# targets (figures, tables) by the MD5 checksum of each file. Returns one row per target with its status.
v2_compare_stores <- function(store_a, store_b, tol = 1e-9, skip = c("report")) {
  ma <- targets::tar_meta(store = store_a, fields = c("name", "type", "format", "error"))
  mb <- targets::tar_meta(store = store_b, fields = c("name", "type", "format", "error"))
  ok <- function(m) m$name[m$type %in% c("stem", "branch") & is.na(m$error)]
  names <- setdiff(intersect(ok(ma), ok(mb)), skip)
  fmt <- stats::setNames(ma$format, ma$name)
  res <- lapply(names, function(n) {
    a <- targets::tar_read_raw(n, store = store_a)
    b <- targets::tar_read_raw(n, store = store_b)
    if (identical(fmt[[n]], "file")) {
      if (length(a) != length(b)) return(data.frame(name = n, kind = "file", status = "differ", detail = "number of files"))
      ma5 <- unname(tools::md5sum(a)); mb5 <- unname(tools::md5sum(b))
      same <- ma5 == mb5
      data.frame(name = n, kind = "file", status = if (all(same)) "identical" else "differ",
                 detail = if (all(same)) "" else paste(basename(a[!same]), collapse = ", "))
    } else if (identical(a, b)) {
      data.frame(name = n, kind = "object", status = "identical", detail = "")
    } else {
      eq <- tryCatch(all.equal(a, b, tolerance = tol, check.attributes = FALSE), error = function(e) conditionMessage(e))
      data.frame(name = n, kind = "object", status = if (isTRUE(eq)) "equal_within_tol" else "differ",
                 detail = if (isTRUE(eq)) "" else substr(paste(eq, collapse = "; "), 1, 200))
    }
  })
  out <- do.call(rbind, res)
  attr(out, "only_a") <- setdiff(ok(ma), c(names, skip))
  attr(out, "only_b") <- setdiff(ok(mb), c(names, skip))
  out
}

# Order-insensitive comparison of two target values: data frames (and the data frames inside lists) are sorted by all
# their columns first (row order is not part of the result when the source query has no unique ORDER BY), then
# compared with all.equal() within `tol`. Returns TRUE or the all.equal() message.
v2_same_unordered <- function(a, b, tol = 1e-9) {
  norm <- function(x) {
    if (inherits(x, "sf")) x <- sf::st_drop_geometry(x)
    if (is.data.frame(x)) {
      x <- as.data.frame(x)
      keys <- lapply(x, function(v) if (is.list(v)) rep(NA, length(v)) else if (is.numeric(v)) signif(v, 9) else as.character(v))
      x <- x[do.call(order, c(keys, list(na.last = TRUE))), , drop = FALSE]
      rownames(x) <- NULL
      x
    } else if (is.list(x)) lapply(x, norm) else x
  }
  eq <- all.equal(norm(a), norm(b), tolerance = tol, check.attributes = FALSE)
  if (isTRUE(eq)) TRUE else paste(eq, collapse = "; ")
}
