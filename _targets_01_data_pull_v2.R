# Pipeline 01 v2: the leaner SQL pipeline, built next to the current one until its results match exactly.
# Plan, risks and checks: notes/2026-12-15-sql-pipeline-plan.md.
#
# Reads the current inputs in BigQuery dataset `pihc_mnm` (pihcmnm_ais_messages, zones, pihcmnm_encounters) and
# writes only to dataset `pihc_mnm_v2` (tables v2_*), so nothing of the current pipelines is touched.
# Run with an explicit store (this script does not call tar_config_set(), so _targets.yaml is not rewritten):
#   Rscript -e 'targets::tar_make(script = "_targets_01_data_pull_v2.R",
#                                 store = file.path(Sys.getenv("PIHC_PROJ_DIR"), "data/_targets/01_data_pull_v2"))'
# Needs BigQuery (gcloud auth); every query is dry-run first and stops above 50 GB (run_v2_query_and_save_table()).

# Setup ----
library(targets)
library(tarchetypes)

tar_source(c("r/functions.R", "r/functions_v2.R"))

tar_option_set(
  packages = c("dplyr", "bigrquery", "glue", "readr"),
  format = "rds"
)

options(scipen = 20) # helps with BigQuery downloads

bq_project <- "emlab-gcp"
billing_project <- "emlab-gcp"
src_dataset <- "pihc_mnm" # current tables, read only
bq_dataset <- "pihc_mnm_v2" # v2 tables
max_gb <- 50
# Effort downloads: dry run 51-53 GB (upper bound; the two US-only ones are billed ~5 GB thanks to the flag
# clustering, the all-flag 1 degree grid ~53 GB). Approved manually 2026-12-15.
max_gb_effort <- 55
# v2_trips (52.2 GB) and v2_trip_effort_by_area (~52.8 GB): all flags, no pruning. Approved manually.
max_gb_trips <- 55
out_dir <- "data/v2" # v2 downloads (gitignored until definitive)
old_dir <- "data/bq_gfw_analysis" # current downloads, for the checks
old_pc_dir <- "data/bq_gfw_public_comment" # current public comment downloads, for the checks

list(
  # Analysis parameters (same values as _targets_01_data_pull.R) ----
  tar_target(name = analysis_start, "2015-01-01"),
  tar_target(name = analysis_end, "2026-09-30"),
  tar_target(name = min_trip_duration_minutes, 1),
  tar_target(name = max_trip_duration_days, 1095),
  tar_target(name = pixel_size, 0.1),
  tar_target(name = anchorages_v2_table, "global-fishing-watch.anchorages.named_anchorages_v20260302"),
  tar_target(name = fishing_score_threshold, 0.5),
  tar_target(name = gap_hours, 12),
  tar_target(name = bridge_min_hours, 0.5),
  tar_target(name = reopening_dates, c("2025-04-25", "2025-08-08")),
  tar_target(name = pmnm_expansion_closed, "2016-08-26"),
  tar_target(name = port_label, "PAGO PAGO HARBOR"),
  tar_target(name = transit_speed_knots, 4),
  tar_target(name = band_daily_dates, c("2025-04-15", "2025-08-15")),
  # Map extents of the monument units (BigQuery STRUCT array), from the figure constants of the report code. Evaluated
  # in its own environment so the v2 targets only depend on the resulting string.
  tar_target(name = extents_files, c("r/functions_figures_gg.R", "r/functions_report.R"), format = "file"),
  tar_target(name = extents_sql, {
    extents_files
    e <- new.env()
    for (f in extents_files) sys.source(f, envir = e)
    e$report_extents_sql()
  }),

  tar_target(name = v2_dataset, bq_ensure_dataset(bq_project, bq_dataset)),

  # Layer 1: core tables ----
  # Vessel-years of the positions table (flag, class, engine power): the fleet list, read once
  tar_file_read(
    name = v2_fleet_years_bq,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_fleet_years.sql",
    read = {
      v2_dataset
      run_v2_query_and_save_table(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, src_dataset = src_dataset, ais_messages_table = "pihcmnm_ais_messages"),
        bq_table_name = "v2_fleet_years", bq_dataset = bq_dataset,
        billing_project = billing_project, bq_project = bq_project, max_gb = max_gb
      )
    }
  ),
  # Trips of the fleet, with both port lookups. FROZEN for the validation: the voyage records of the current trips table
  # (sql/v2/v2_trips_base_frozen.sql; GFW reprocessed its voyages since). sql/v2/v2_trips_base.sql (today's voyages,
  # fleet + encounter partners) is the version for a data refresh.
  tar_file_read(
    name = v2_trips_base_bq,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_trips_base_frozen.sql",
    read = run_v2_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, src_dataset = src_dataset, trips_table = "pihcmnm_trips",
                   encounters_table = "pihcmnm_encounters", anchorages_v2_table = anchorages_v2_table),
      bq_table_name = "v2_trips_base", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb
    )
  ),

  # Every position with its areas, trips and grid cell: the one full read of pihcmnm_ais_messages (one job per year).
  # Rebuilt only on purpose (cue "never"): delete the table and invalidate the target to rebuild.
  tar_file_read(
    name = v2_positions_bq,
    command = "sql/v2/v2_positions.sql",
    cue = tar_cue(mode = "never"),
    read = create_bq_partitioned_table_in_chunks(
      sql_template = readr::read_file(!!.x),
      date_start = analysis_start,
      date_end = analysis_end,
      bq_project = bq_project,
      bq_dataset = bq_dataset,
      bq_table_name = "v2_positions",
      # yearly partitions (~7 GB each) sorted by flag, so US-only queries read only the US blocks (daily partitions are
      # one block each: the flag clustering could not skip anything)
      partition_by = "TIMESTAMP_TRUNC(timestamp, YEAR)",
      cluster_by = "flag, ssvid",
      billing_project = billing_project,
      chunk_by = "year",
      sql_params = list(
        bq_project = bq_project, src_dataset = src_dataset, bq_dataset = bq_dataset,
        ais_messages_table = "pihcmnm_ais_messages", zones_table = "zones",
        trips_base_table = v2_trips_base_bq$tableReference$tableId
      ),
      resume = TRUE
    )
  ),
  # Layer 2: trips and trip effort (all flags: the Pago Pago downloads include non-US vessels) ----
  tar_file_read(
    name = v2_trips_bq,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_trips.sql",
    read = run_v2_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   trips_base_table = v2_trips_base_bq$tableReference$tableId,
                   fleet_years_table = v2_fleet_years_bq$tableReference$tableId,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   date_start = paste0("'", analysis_start, "'"), date_end = paste0("'", analysis_end, "'"),
                   fishing_score_threshold = fishing_score_threshold, gap_hours = gap_hours,
                   bridge_min_hours = bridge_min_hours),
      bq_table_name = "v2_trips", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb_trips
    )
  ),
  tar_file_read(
    name = v2_trip_effort_by_area_bq,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_trip_effort_by_area.sql",
    read = run_v2_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   trips_table = v2_trips_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold, gap_hours = gap_hours,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed),
      bq_table_name = "v2_trip_effort_by_area", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb_trips
    )
  ),
  # Check against the current tables, by key (numbers within 1e-9)
  tar_target(
    name = v2_check_trips,
    dplyr::bind_rows(
      bq_compare_tables_by_key(paste(bq_project, bq_dataset, v2_trips_bq$tableReference$tableId, sep = "."),
                               paste(bq_project, src_dataset, "pihcmnm_trips", sep = "."),
                               keys = "trip_id", billing_project = billing_project),
      bq_compare_tables_by_key(paste(bq_project, bq_dataset, v2_trip_effort_by_area_bq$tableReference$tableId, sep = "."),
                               paste(bq_project, src_dataset, "pihcmnm_trip_effort_by_area", sep = "."),
                               keys = c("trip_id", "layer", "area_id", "area_status", "in_reopening"),
                               billing_project = billing_project)
    )
  ),

  # Layer 3: downloads (analysis-ready CSVs in data/v2/) ----
  tar_file_read(
    name = v2_effort_by_area_us_csv,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_effort_by_area_us.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   fleet_years_table = v2_fleet_years_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold, gap_hours = gap_hours,
                   reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
                   reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")),
      path = file.path(out_dir, "effort_by_area_us.csv"), billing_project = billing_project, max_gb = max_gb_effort
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_effort_grid_us_csv,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_effort_grid_us.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   fleet_years_table = v2_fleet_years_bq$tableReference$tableId, pixel_size = pixel_size,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
                   reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")),
      path = file.path(out_dir, "effort_grid_us.csv.gz"), billing_project = billing_project, max_gb = max_gb_effort
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_effort_grid_1deg_year_csv,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_effort_grid_1deg_year_fleets.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   fleet_years_table = v2_fleet_years_bq$tableReference$tableId, pixel_size = pixel_size,
                   fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "effort_grid_1deg_year_fleets.csv.gz"), billing_project = billing_project,
      max_gb = max_gb_effort
    ),
    format = "file"
  ),

  # Checks: each v2 download against the current one (values; zero only_new / only_old / differing = identical) ----
  tar_target(
    name = v2_check_downloads,
    dplyr::bind_rows(
      v2_compare_csv(v2_effort_by_area_us_csv, file.path(old_dir, "effort_by_area_us.csv"),
                     keys = c("ssvid", "flag", "vessel_class", "month", "in_reopening_dates", "layer", "area_id")),
      v2_compare_csv(v2_effort_grid_us_csv, file.path(old_dir, "effort_grid_us.csv.gz"),
                     keys = c("month", "in_reopening_dates", "lon_bin", "lat_bin", "vessel_class", "monument_area_id")),
      v2_compare_csv(v2_effort_grid_1deg_year_csv, file.path(old_dir, "effort_grid_1deg_year_fleets.csv.gz"),
                     keys = c("year", "lon1", "lat1", "vessel_class", "flag_group"))
    )
  ),
  # Trips (one download for every trip-based question) and their effort by area ----
  tar_file_read(
    name = v2_trips_csv,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_trips_download.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   trips_table = v2_trips_bq$tableReference$tableId,
                   trips_base_table = v2_trips_base_bq$tableReference$tableId, port_label = port_label),
      path = file.path(out_dir, "trips.csv.gz"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_trip_effort_csv,
    cue = tar_cue(mode = "never"), # validated: rebuild only on purpose (tar_invalidate)
    command = "sql/v2/v2_trip_effort_download.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   trip_effort_table = v2_trip_effort_by_area_bq$tableReference$tableId,
                   trips_table = v2_trips_bq$tableReference$tableId,
                   trips_base_table = v2_trips_base_bq$tableReference$tableId, port_label = port_label),
      path = file.path(out_dir, "trip_effort_by_area.csv.gz"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  # The 7 current trip files rebuilt from these two (data/v2/check/), and compared with the current ones
  tar_target(name = v2_trip_files, v2_write_trip_files(v2_trips_csv, v2_trip_effort_csv, file.path(out_dir, "check")),
             format = "file"),
  tar_target(
    name = v2_check_trip_files,
    {
      f <- stats::setNames(v2_trip_files, basename(v2_trip_files))
      ek <- c("trip_id", "layer", "area_id", "area_status", "in_reopening")
      dplyr::bind_rows(
        v2_compare_csv(f[["q2_pago_pago_trips.csv"]], file.path(old_dir, "q2_pago_pago_trips.csv"), keys = "trip_id"),
        v2_compare_csv(f[["q2_pago_pago_trip_effort_by_area.csv"]],
                       file.path(old_dir, "q2_pago_pago_trip_effort_by_area.csv"), keys = ek),
        v2_compare_csv(f[["q3_us_ps_trips.csv"]], file.path(old_dir, "q3_us_ps_trips.csv"), keys = "trip_id"),
        v2_compare_csv(f[["q3_us_ps_trip_effort_by_area.csv"]],
                       file.path(old_dir, "q3_us_ps_trip_effort_by_area.csv"), keys = ek),
        v2_compare_csv(f[["ll_trip_ports_us.csv"]], file.path(old_dir, "ll_trip_ports_us.csv"),
                       keys = c("ssvid", "departure_port", "departure_iso3", "arrival_port", "arrival_iso3",
                                "departure_hawaii", "arrival_hawaii")),
        v2_compare_csv(f[["hi_ll_trip_effort_us.csv"]], file.path(old_dir, "hi_ll_trip_effort_us.csv"),
                       keys = c("trip_id", "layer", "area_id")),
        v2_compare_csv(f[["hi_ll_trips.csv"]], file.path(old_pc_dir, "hi_ll_trips.csv"), keys = "trip_id")
      )
    }
  ),
  # Monuments: fishing inside them (table + download), the positions around closed-area fishing, the public comment trips --
  tar_file_read(
    name = v2_monument_fishing_bq,
    command = "sql/v2/v2_monument_fishing.sql",
    read = run_v2_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   trips_base_table = v2_trips_base_bq$tableReference$tableId,
                   fleet_years_table = v2_fleet_years_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed),
      bq_table_name = "v2_monument_fishing", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb
    )
  ),
  tar_target(
    name = v2_monument_fishing_csv,
    v2_download_query_to_csv(
      sql = sprintf("SELECT * FROM `%s.%s.%s` ORDER BY area_id, first_fishing_ping, ssvid", bq_project, bq_dataset,
                    v2_monument_fishing_bq$tableReference$tableId),
      path = file.path(out_dir, "monument_fishing_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_closed_area_pings_csv,
    command = "sql/v2/v2_closed_area_pings.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, src_dataset = src_dataset, zones_table = "zones",
                   positions_table = v2_positions_bq$tableReference$tableId,
                   fleet_years_table = v2_fleet_years_bq$tableReference$tableId,
                   monument_fishing_table = v2_monument_fishing_bq$tableReference$tableId, window_hours = 24,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed),
      path = file.path(out_dir, "closed_fishing_pings_us.csv.gz"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_monument_fishing_trips_csv,
    command = "sql/v2/v2_monument_fishing_trips.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   fleet_years_table = v2_fleet_years_bq$tableReference$tableId,
                   monument_fishing_table = v2_monument_fishing_bq$tableReference$tableId,
                   trips_table = v2_trips_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed, max_gap_hours = 12,
                   cut_longline_knots = 5.5, cut_purse_seine_knots = 5),
      path = file.path(out_dir, "monument_fishing_trips.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_target(
    name = v2_check_monuments,
    dplyr::bind_rows(
      # shipname / callsign / imo: GFW's product_vessel_info_summary has ties (2-4 vessel_ids with the same positions)
      # for 12 vessel-years, which the current query resolves at random; v2 breaks ties by vessel_id
      v2_compare_csv(v2_monument_fishing_csv, file.path(old_dir, "monument_fishing_us.csv"),
                     keys = c("area_id", "area_status", "ssvid", "first_fishing_ping"),
                     ignore = c("shipname", "callsign", "imo")),
      v2_compare_csv(v2_closed_area_pings_csv, file.path(old_dir, "closed_fishing_pings_us.csv.gz"),
                     keys = c("window_id", "timestamp"), ignore = "seg_id"),
      v2_compare_csv(v2_monument_fishing_trips_csv, file.path(old_pc_dir, "monument_fishing_trips.csv"),
                     keys = c("trip_id", "area_id", "area_status"))
    )
  ),
  # Transits, unit grids, NZ longliners, band daily (US-only reads of v2_positions) ----
  tar_file_read(
    name = v2_transits_by_area_csv,
    command = "sql/v2/v2_transits_by_area_us.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId, trips_base_table = v2_trips_base_bq$tableReference$tableId, fleet_years_table = v2_fleet_years_bq$tableReference$tableId,
                   gap_hours = gap_hours, transit_speed_knots = transit_speed_knots),
      path = file.path(out_dir, "transits_by_area_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_transits_by_zone_csv,
    command = "sql/v2/v2_transits_by_zone_us.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId, fleet_years_table = v2_fleet_years_bq$tableReference$tableId, gap_hours = gap_hours,
                   transit_speed_knots = transit_speed_knots),
      path = file.path(out_dir, "transits_by_zone_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_transit_grid_csv,
    command = "sql/v2/v2_transit_grid_us.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId, gap_hours = gap_hours, transit_speed_knots = transit_speed_knots,
                   pixel_size = pixel_size, extents_sql = extents_sql),
      path = file.path(out_dir, "transit_grid_us.csv.gz"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_vessel_grid_csv,
    command = "sql/v2/v2_vessel_grid_us.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId, fishing_score_threshold = fishing_score_threshold,
                   pixel_size = pixel_size, extents_sql = extents_sql),
      path = file.path(out_dir, "vessel_grid_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_nz_ll_vessels_csv,
    command = "sql/v2/v2_nz_longline_vessels_us.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId, fleet_years_table = v2_fleet_years_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold, lat_max = -30),
      path = file.path(out_dir, "nz_longline_vessels_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = v2_band_daily_csv,
    command = "sql/v2/v2_band_daily.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId, date_from = band_daily_dates[1], date_to = band_daily_dates[2],
                   fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "band_daily_2025.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_target(
    name = v2_check_transits,
    dplyr::bind_rows(
      v2_compare_csv(v2_transits_by_area_csv, file.path(old_dir, "transits_by_area_us.csv"),
                     keys = c("area_id", "ssvid", "trip_id"), ignore = c("shipname", "callsign", "imo")),
      v2_compare_csv(v2_transits_by_zone_csv, file.path(old_dir, "transits_by_zone_us.csv"),
                     keys = c("ssvid", "vessel_class", "area_id")),
      v2_compare_csv(v2_transit_grid_csv, file.path(old_dir, "transit_grid_us.csv.gz"), keys = c("year", "lon_bin", "lat_bin")),
      v2_compare_csv(v2_vessel_grid_csv, file.path(old_dir, "vessel_grid_us.csv"), keys = c("lon_bin", "lat_bin")),
      v2_compare_csv(v2_nz_ll_vessels_csv, file.path(old_dir, "nz_longline_vessels_us.csv"), keys = c("ssvid", "month")),
      v2_compare_csv(v2_band_daily_csv, file.path(old_dir, "band_daily_2025.csv"), keys = c("ssvid", "area_id", "date"))
    )
  ),
  # Pago Pago trip grid (all flags) ----
  tar_file_read(
    name = v2_trip_grid_pp_csv,
    command = "sql/v2/v2_trip_grid_pago_pago.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   trips_table = v2_trips_bq$tableReference$tableId,
                   trips_base_table = v2_trips_base_bq$tableReference$tableId, port_label = port_label,
                   pixel_size = pixel_size, fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "q2_pago_pago_trip_effort_grid.csv.gz"), billing_project = billing_project,
      max_gb = max_gb
    ),
    format = "file"
  ),
  tar_target(
    name = v2_check_trip_grid_pp,
    v2_compare_csv(v2_trip_grid_pp_csv, file.path(old_dir, "q2_pago_pago_trip_effort_grid.csv.gz"),
                   keys = c("trip_id", "month", "lon_bin", "lat_bin"))
  ),
  # Encounters (the table of pipeline 01, unchanged) and only the encounter-vessel trips the analysis reads ----
  tar_target(
    name = v2_encounters_csv,
    v2_download_query_to_csv(
      sql = glue::glue("SELECT * FROM `{bq_project}.{src_dataset}.pihcmnm_encounters`
                        WHERE IFNULL(partner_class, '') != 'gear' ORDER BY start_time, encounter_id"),
      path = file.path(out_dir, "encounters.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  # Frozen encounter-vessel trips (the current download, loaded once with bq load into v2_encounter_vessel_trips_frozen)
  tar_target(name = v2_encounter_trips_frozen_table, "v2_encounter_vessel_trips_frozen"),
  tar_file_read(
    name = v2_encounter_trips_csv,
    command = "sql/v2/v2_encounter_vessel_trips.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, src_dataset = src_dataset,
                   encounter_trips_table = v2_encounter_trips_frozen_table, encounters_table = "pihcmnm_encounters",
                   port_label = port_label),
      path = file.path(out_dir, "encounter_vessel_trips.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_target(name = wcpfc_file, "data/boundaries/wcpfc.gpkg", format = "file"),
  tar_target(
    name = v2_check_encounters,
    list(
      encounters_csv = v2_compare_csv(v2_encounters_csv, file.path(old_dir, "encounters.csv"),
                                      keys = c("encounter_id", "fleet_ssvid")),
      r_objects = v2_check_encounter_trips(v2_encounters_csv, file.path(old_dir, "encounter_vessel_trips.csv"),
                                           v2_encounter_trips_csv, wcpfc_file, port_label)
    )
  ),
  # Carrier fleet fishing: one position download, the 3 current tables rebuilt in R ----
  tar_file_read(
    name = v2_carrier_fishing_csv,
    command = "sql/v2/v2_carrier_fleet_fishing.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, src_dataset = src_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   encounter_trips_table = v2_encounter_trips_frozen_table, encounters_table = "pihcmnm_encounters",
                   port_label = port_label, pixel_size = pixel_size, fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "carrier_fleet_fishing_positions.csv.gz"), billing_project = billing_project,
      max_gb = max_gb
    ),
    format = "file"
  ),
  tar_target(name = v2_carrier_files,
             v2_build_carrier_files(v2_carrier_fishing_csv, v2_encounters_csv, v2_encounter_trips_csv, wcpfc_file,
                              file.path(out_dir, "check"), port_label),
             format = "file"),
  tar_target(
    name = v2_check_carriers,
    {
      f <- stats::setNames(v2_carrier_files, basename(v2_carrier_files))
      dplyr::bind_rows(
        v2_compare_csv(f[["q2_carrier_pp_fleet_effort.csv"]], file.path(old_dir, "q2_carrier_pp_fleet_effort.csv"),
                       keys = c("trip_id", "lon_bin", "lat_bin")),
        v2_compare_csv(f[["q3_us_ps_carrier_fleet_effort.csv"]], file.path(old_dir, "q3_us_ps_carrier_fleet_effort.csv"),
                       keys = c("trip_id", "lon_bin", "lat_bin")),
        v2_compare_csv(f[["q3_us_ps_carrier_fleet_fishing_hourly.csv"]],
                       file.path(old_dir, "q3_us_ps_carrier_fleet_fishing_hourly.csv"), keys = c("trip_id", "hour"))
      )
    }
  ),
  # Vessel identities (one download for the monument / transit vessels and the carriers) ----
  # FROZEN for the validation: the two current identity downloads, loaded once with bq load (GFW updated identities
  # since). For a refresh: "global-fishing-watch.pipe_ais_identity_v5_partners_published.identity_core".
  tar_target(name = identity_table, "emlab-gcp.pihc_mnm_v2.v2_identity_frozen"),
  tar_file_read(
    name = v2_vessel_identity_csv,
    command = "sql/v2/v2_vessel_identity.sql",
    read = v2_download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, src_dataset = src_dataset,
                   positions_table = v2_positions_bq$tableReference$tableId,
                   monument_fishing_table = v2_monument_fishing_bq$tableReference$tableId,
                   encounters_table = "pihcmnm_encounters", gap_hours = gap_hours,
                   identity_table = identity_table),
      path = file.path(out_dir, "vessel_identity.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_target(
    name = v2_check_identity,
    {
      # identity periods have no unique key: compared as sets of whole rows
      dplyr::bind_rows(lapply(c("vessel_identity.csv", "carrier_identity.csv"), function(f) {
        old <- file.path(old_dir, f)
        v2_compare_rowsets(v2_identity_subset(v2_vessel_identity_csv, old, file.path(out_dir, "check")), old,
                           num = c("length_m", "tonnage_gt"))
      }))
    }
  ),
  # Compatibility folders for the check of pipelines 02 / 03: every file they read, under its current name, from the v2
  # downloads (data/v2/compat/ for pipeline 02, data/v2/compat_pc/ for pipeline 03; PIHC_DATA_VERSION=v2) ----
  tar_target(
    name = v2_compat_files,
    {
      direct <- c(v2_effort_by_area_us_csv, v2_effort_grid_us_csv, v2_effort_grid_1deg_year_csv, v2_monument_fishing_csv,
                  v2_closed_area_pings_csv, v2_transits_by_area_csv, v2_transits_by_zone_csv, v2_transit_grid_csv,
                  v2_vessel_grid_csv, v2_nz_ll_vessels_csv, v2_band_daily_csv, v2_trip_grid_pp_csv, v2_encounters_csv,
                  v2_encounter_trips_csv)
      check <- file.path(out_dir, "check")
      ident <- vapply(c("vessel_identity.csv", "carrier_identity.csv"),
                      function(f) v2_identity_subset(v2_vessel_identity_csv, file.path(old_dir, f), check), "")
      rebuilt <- c(v2_trip_files[!basename(v2_trip_files) %in% "hi_ll_trips.csv"], v2_carrier_files, ident)
      to02 <- file.path(out_dir, "compat")
      to03 <- file.path(out_dir, "compat_pc")
      dir.create(to02, showWarnings = FALSE); dir.create(to03, showWarnings = FALSE)
      file.copy(c(direct, rebuilt), to02, overwrite = TRUE)
      file.copy(c(v2_trip_files[basename(v2_trip_files) %in% "hi_ll_trips.csv"], v2_monument_fishing_trips_csv), to03,
                overwrite = TRUE)
      c(file.path(to02, basename(c(direct, rebuilt))), file.path(to03, c("hi_ll_trips.csv", "monument_fishing_trips.csv")))
    },
    format = "file"
  )
)
