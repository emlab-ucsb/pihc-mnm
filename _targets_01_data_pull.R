# Pipeline 01: the BigQuery tables (dataset emlab-gcp.pihc_mnm) and the downloads (CSVs in data/bq/) that pipelines 02
# and 03 read. Design, validation and history: notes/2026-12-15-sql-pipeline-plan.md.
#
# Run (from repo root):
#   Rscript -e 'targets::tar_make(script = "_targets_01_data_pull.R", store = file.path(Sys.getenv("PIHC_PROJ_DIR"), "data/_targets/01_data_pull"))'
# (on sequoia, without PIHC_PROJ_DIR: targets::tar_make(script = "_targets_01_data_pull.R"), store from _targets.yaml).
# Needs BigQuery (gcloud auth). Every query is dry-run first and stops above its cost cap (max_gb), except the source
# tables of layer 0 (built once, see below).
#
# Layers:
#   0. Source tables: the analysis areas (zones), the cleaned AIS pings (pihcmnm_ais_messages), the GFW voyages of the
#      fleet (pihcmnm_trips) and the encounters (pihcmnm_encounters).
#   1. Core tables: fleet-years, trips_base, every position with its areas and trips (positions).
#   2. Trips and their effort by area, fishing inside the monuments.
#   3. Downloads -> data/bq/ (19 files, analysis-ready; cut in R into the per-question files by pipelines 02 / 03).
# FROZEN (built only when missing, bq_build_once(); never overwritten): layers 0 and 1 and trips / trip_effort_by_area.
# Frozen inputs, as GFW reprocesses voyages and identities over time: trips_base (sql/trips_base_frozen.sql),
# encounter_vessel_trips_frozen and vessel_identity_frozen (loaded once with bq load). For a data refresh:
# sql/trips_base.sql, sql/pihcmnm_encounter_vessel_trips.sql and identity_core (see the identity_table target).
# Rebuilding a table on purpose: delete it in BigQuery, then tar_invalidate() its target.
#
# Inputs from outside the pipeline: the processed boundary files in data/boundaries/ (built by r/01_boundaries.R).

# Setup ----
library(targets)
library(tarchetypes)

tar_source("r/functions.R")

# Project folder: PIHC_PROJ_DIR when set (a local folder), otherwise Nextcloud
project_directory <- Sys.getenv("PIHC_PROJ_DIR", file.path(get_data_directory_base(), "projects/current-projects/pihc-mnm"))
if (!nzchar(Sys.getenv("PIHC_PROJ_DIR"))) {
  tar_config_set(
    project = "01_data_pull",
    script = "_targets_01_data_pull.R",
    store = file.path(project_directory, "data/_targets/01_data_pull")
  )
}

tar_option_set(
  packages = c("dplyr", "sf", "bigrquery", "glue", "readr"),
  format = "rds"
)

options(scipen = 20) # helps with BigQuery downloads

bq_project <- "emlab-gcp"
billing_project <- "emlab-gcp"
bq_dataset <- "pihc_mnm"
max_gb <- 50
# Effort downloads: dry run 51-53 GB (upper bound; the two US-only ones are billed ~5 GB thanks to the flag
# clustering, the all-flag 1 degree grid ~53 GB). Approved manually 2026-12-15.
max_gb_effort <- 55
# trips (52.2 GB) and trip_effort_by_area (~52.8 GB): all flags, no pruning. Approved manually.
max_gb_trips <- 55
# Position scans of the transits and closed-area pings: dry run 61-67 GB on the positions table copied on 2026-12-16
# (billed 6-10 GB each on 2026-12-15, clustering prunes them). Approved manually 2026-12-16.
max_gb_scans <- 70
out_dir <- "data/bq" # downloads

list(
  # Analysis parameters ----
  tar_target(name = analysis_start, "2015-01-01"),
  tar_target(name = analysis_end, "2026-09-30"),
  # Trips (GFW voyages): durations kept, as in emLab's ocean-ghg trip tables
  tar_target(name = min_trip_duration_minutes, 1),
  tar_target(name = max_trip_duration_days, 1095),
  # Map grid cell size in degrees (as the preliminary maps and the ocean-ghg gridded queries)
  tar_target(name = pixel_size, 0.1),
  # Port names of the current GFW anchorage table (the named_anchorages view used by pihcmnm_trips is older)
  tar_target(name = anchorages_table, "global-fishing-watch.anchorages.named_anchorages_v20260302"),
  # Fishing = nnet_score above this (GFW publishes the score as 0 / 1, so any value in (0, 1) works)
  tar_target(name = fishing_score_threshold, 0.5),
  # Pings after an AIS gap longer than this (hours) are flagged: their hours cover the whole gap
  tar_target(name = gap_hours, 12),
  # Trip distance: a step between consecutive kept positions longer than the position's own GFW hours by more than
  # this (hours) means positions are missing in between (bridged)
  tar_target(name = bridge_min_hours, 0.5),
  # 2025 PIHMNM reopening window: NMFS letter to permit holders (Apr 25) to court order (Aug 8)
  tar_target(name = reopening_dates, c("2025-04-25", "2025-08-08")),
  # 2016 Papahānaumokuākea expansion: commercial fishing closed from the proclamation
  tar_target(name = pmnm_expansion_closed, "2016-08-26"),
  tar_target(name = port_label, "PAGO PAGO HARBOR"),
  # Transits: positions faster than this (knots) count as moving
  tar_target(name = transit_speed_knots, 4),
  # Days of the daily chart of the reopened band
  tar_target(name = band_daily_dates, c("2025-04-15", "2025-08-15")),
  # Map extents of the monument units (BigQuery STRUCT array), from the figure constants of the report code. Evaluated
  # in its own environment so the targets only depend on the resulting string.
  tar_target(name = extents_files, c("r/functions_figures_gg.R", "r/functions_report.R"), format = "file"),
  tar_target(name = extents_sql, {
    extents_files
    e <- new.env()
    for (f in extents_files) sys.source(f, envir = e)
    e$report_extents_sql()
  }),

  # Layer 0: source tables (dataset pihc_mnm; frozen, built only when missing) ----
  # Analysis areas (build_zones() in r/functions.R): 44 areas: monument (11), buffer (21), eez (7), as_sector (3),
  # region (REGION-US, REGION-HS). No WCPFC polygon: the pings are already limited to WCPFC (GFW region tag), and
  # REGION-OTHER is assigned by elimination. data/boundaries/zones.gpkg (45 areas, with REGION-OTHER) is the frozen
  # input of pipeline 00 and of the report maps.
  tar_target(name = buffer_rings_km, c(10, 25, 50)),
  # Expansion pieces smaller than this are boundary mismatches between sources, merged into the core
  tar_target(name = sliver_km2, 100),
  tar_target(name = mnm_old_file, "data/boundaries/mnm_old.gpkg", format = "file"),
  tar_target(name = mnm_new_file, "data/boundaries/mnm_new.gpkg", format = "file"),
  tar_target(name = eez_file, "data/boundaries/eez.gpkg", format = "file"),
  tar_target(name = high_seas_file, "data/boundaries/high_seas.gpkg", format = "file"),
  tar_target(
    name = zones,
    build_zones(
      mnm_old = sf::st_read(mnm_old_file, quiet = TRUE),
      mnm_new = sf::st_read(mnm_new_file, quiet = TRUE),
      eez = sf::st_read(eez_file, quiet = TRUE),
      high_seas = sf::st_read(high_seas_file, quiet = TRUE),
      rings_km = buffer_rings_km,
      sliver_km2 = sliver_km2
    )
  ),
  # Local copy in the repo (the source of the BigQuery table). FROZEN like the table: written only when missing. A
  # rebuild with today's sf / GEOS gives the same areas (to 1e-8) but different vertices in the 21 buffer rings.
  tar_target(name = zones_file, {
    p <- "data/boundaries/zones_bq.gpkg"
    if (!file.exists(p)) write_gpkg(zones, p, layer = "zones")
    p
  }, format = "file"),
  tar_target(
    name = zones_bq,
    bq_build_once(bq_project, bq_dataset, "zones", upload_sf_to_bq_geography(
      x = sf::st_read(zones_file, quiet = TRUE), bq_table_name = "zones", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project
    ))
  ),

  # Cleaned ping-level AIS messages of drifting longliners and purse seiners (any flag) inside WCPFC, Jan 2015 - Sep
  # 2026 (sql/pihcmnm_ais_messages.sql; decisions in notes/2026-11-24-ais-positions-pull.md). The most expensive
  # build of the project, in yearly chunks: BUILT 2026-11-24 (12.5 min, billed 27,296 GB, ~$155): 950,880,622 pings,
  # 133.7 GB.
  tar_file_read(
    name = pihcmnm_ais_messages_bq,
    command = "sql/pihcmnm_ais_messages.sql",
    cue = tar_cue(mode = "never"),
    read = bq_build_once(bq_project, bq_dataset, "pihcmnm_ais_messages", create_bq_partitioned_table_in_chunks(
      sql_template = readr::read_file(!!.x), date_start = analysis_start, date_end = analysis_end,
      bq_project = bq_project, bq_dataset = bq_dataset, bq_table_name = "pihcmnm_ais_messages",
      partition_by = "DATE(timestamp)", cluster_by = "ssvid", billing_project = billing_project,
      chunk_by = "year", resume = TRUE
    ))
  ),
  # Trips of the fleet vessels (GFW pipe v5 voyages, port to port), incl. trips with no positions. The voyage records
  # of trips_base_frozen.sql; the rest of this table is rebuilt from positions in trips.
  tar_file_read(
    name = pihcmnm_trips_bq,
    command = "sql/pihcmnm_trips.sql",
    cue = tar_cue(mode = "never"),
    read = bq_build_once(bq_project, bq_dataset, "pihcmnm_trips", run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(
          date_start = paste0("'", analysis_start, "'"), date_end = paste0("'", analysis_end, "'"),
          bq_project = bq_project, bq_dataset = bq_dataset,
          ais_messages_table = pihcmnm_ais_messages_bq$tableReference$tableId,
          min_trip_duration_minutes = min_trip_duration_minutes, max_trip_duration_days = max_trip_duration_days,
          fishing_score_threshold = fishing_score_threshold, gap_hours = gap_hours, bridge_min_hours = bridge_min_hours
        ),
      bq_table_name = "pihcmnm_trips", bq_dataset = bq_dataset, billing_project = billing_project,
      bq_project = bq_project
    ))
  ),
  # Encounters: one row per encounter x fleet vessel, partner of any class, inside the WCPFC bounding box, with
  # is_published (GFW's published-event filter) and the analysis area per layer. Reads GFW tables only. Dry run
  # (2026-12-14): 32.7 GB.
  tar_file_read(
    name = pihcmnm_encounters_bq,
    command = "sql/pihcmnm_encounters.sql",
    cue = tar_cue(mode = "never"),
    read = bq_build_once(bq_project, bq_dataset, "pihcmnm_encounters", run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(
          date_start = paste0("'", analysis_start, "'"), date_end = paste0("'", analysis_end, "'"),
          bq_project = bq_project, bq_dataset = bq_dataset, zones_table = zones_bq$tableReference$tableId,
          reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
          reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")
        ),
      bq_table_name = "pihcmnm_encounters", bq_dataset = bq_dataset, billing_project = billing_project,
      bq_project = bq_project
    ))
  ),

  tar_target(name = dataset, bq_ensure_dataset(bq_project, bq_dataset)),

  # Layer 1: core tables ----
  # Vessel-years of the positions table (flag, class, engine power): the fleet list, read once
  tar_file_read(
    name = fleet_years_bq,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/fleet_years.sql",
    read = {
      dataset
      bq_build_once(bq_project, bq_dataset, "fleet_years", run_gfw_query_and_save_table(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, ais_messages_table = "pihcmnm_ais_messages"),
        bq_table_name = "fleet_years", bq_dataset = bq_dataset,
        billing_project = billing_project, bq_project = bq_project, max_gb = max_gb
      ))
    }
  ),
  # Trips of the fleet, with both port lookups. FROZEN: the voyage records of pihcmnm_trips
  # (sql/trips_base_frozen.sql; GFW reprocessed its voyages since). sql/trips_base.sql (today's voyages,
  # fleet + encounter partners) is the version for a data refresh.
  tar_file_read(
    name = trips_base_bq,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/trips_base_frozen.sql",
    read = bq_build_once(bq_project, bq_dataset, "trips_base", run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                   encounters_table = "pihcmnm_encounters", anchorages_table = anchorages_table),
      bq_table_name = "trips_base", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb
    ))
  ),

  # Every position with its areas, trips and grid cell: the one full read of pihcmnm_ais_messages (one job per year).
  # Yearly partitions, clustered by flag and ssvid. Rebuilt only on purpose (delete the table, then tar_invalidate()).
  tar_file_read(
    name = positions_bq,
    command = "sql/positions.sql",
    cue = tar_cue(mode = "never"),
    read = bq_build_once(bq_project, bq_dataset, "positions", create_bq_partitioned_table_in_chunks(
      sql_template = readr::read_file(!!.x),
      date_start = analysis_start,
      date_end = analysis_end,
      bq_project = bq_project,
      bq_dataset = bq_dataset,
      bq_table_name = "positions",
      # yearly partitions (~7 GB each) sorted by flag, so US-only queries read only the US blocks (daily partitions are
      # one block each: the flag clustering could not skip anything)
      partition_by = "TIMESTAMP_TRUNC(timestamp, YEAR)",
      cluster_by = "flag, ssvid",
      billing_project = billing_project,
      chunk_by = "year",
      sql_params = list(
        bq_project = bq_project, bq_dataset = bq_dataset,
        ais_messages_table = "pihcmnm_ais_messages", zones_table = "zones",
        trips_base_table = trips_base_bq$tableReference$tableId
      ),
      resume = TRUE
    ))
  ),
  # Layer 2: trips and trip effort (all flags: the Pago Pago downloads include non-US vessels) ----
  tar_file_read(
    name = trips_bq,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/trips.sql",
    read = bq_build_once(bq_project, bq_dataset, "trips", run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   trips_base_table = trips_base_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId,
                   positions_table = positions_bq$tableReference$tableId,
                   date_start = paste0("'", analysis_start, "'"), date_end = paste0("'", analysis_end, "'"),
                   fishing_score_threshold = fishing_score_threshold, gap_hours = gap_hours,
                   bridge_min_hours = bridge_min_hours),
      bq_table_name = "trips", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb_trips
    ))
  ),
  tar_file_read(
    name = trip_effort_by_area_bq,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/trip_effort_by_area.sql",
    read = bq_build_once(bq_project, bq_dataset, "trip_effort_by_area", run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   trips_table = trips_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold, gap_hours = gap_hours,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed),
      bq_table_name = "trip_effort_by_area", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb_trips
    ))
  ),
  # Layer 3: downloads (analysis-ready CSVs in data/bq/) ----
  tar_file_read(
    name = effort_by_area_us_csv,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/effort_by_area_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold, gap_hours = gap_hours,
                   reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
                   reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")),
      path = file.path(out_dir, "effort_by_area_us.csv"), billing_project = billing_project, max_gb = max_gb_effort
    ),
    format = "file"
  ),
  tar_file_read(
    name = effort_grid_us_csv,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/effort_grid_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId, pixel_size = pixel_size,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
                   reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")),
      path = file.path(out_dir, "effort_grid_us.csv.gz"), billing_project = billing_project, max_gb = max_gb_effort
    ),
    format = "file"
  ),
  tar_file_read(
    name = effort_grid_1deg_year_csv,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/effort_grid_1deg_year_fleets.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId, pixel_size = pixel_size,
                   fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "effort_grid_1deg_year_fleets.csv.gz"), billing_project = billing_project,
      max_gb = max_gb_effort
    ),
    format = "file"
  ),

  # Trips (one download for every trip-based question) and their effort by area ----
  tar_file_read(
    name = trips_csv,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/trips_download.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   trips_table = trips_bq$tableReference$tableId,
                   trips_base_table = trips_base_bq$tableReference$tableId, port_label = port_label),
      path = file.path(out_dir, "trips.csv.gz"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = trip_effort_csv,
    cue = tar_cue(mode = "never"), # rebuild only on purpose (tar_invalidate)
    command = "sql/trip_effort_download.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   trip_effort_table = trip_effort_by_area_bq$tableReference$tableId,
                   trips_table = trips_bq$tableReference$tableId,
                   trips_base_table = trips_base_bq$tableReference$tableId, port_label = port_label),
      path = file.path(out_dir, "trip_effort_by_area.csv.gz"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  # Monuments: fishing inside them (table + download), the positions around closed-area fishing, the public comment trips ----
  tar_file_read(
    name = monument_fishing_bq,
    command = "sql/monument_fishing.sql",
    read = run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   trips_base_table = trips_base_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed),
      bq_table_name = "monument_fishing", bq_dataset = bq_dataset,
      billing_project = billing_project, bq_project = bq_project, max_gb = max_gb
    )
  ),
  tar_target(
    name = monument_fishing_csv,
    download_query_to_csv(
      sql = sprintf("SELECT * FROM `%s.%s.%s` ORDER BY area_id, first_fishing_ping, ssvid", bq_project, bq_dataset,
                    monument_fishing_bq$tableReference$tableId),
      path = file.path(out_dir, "monument_fishing_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = closed_area_pings_csv,
    command = "sql/closed_area_pings.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, zones_table = "zones",
                   positions_table = positions_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId,
                   monument_fishing_table = monument_fishing_bq$tableReference$tableId, window_hours = 24,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed),
      path = file.path(out_dir, "closed_fishing_pings_us.csv.gz"), billing_project = billing_project, max_gb = max_gb_scans
    ),
    format = "file"
  ),
  # Speed distribution of the whole US fleet (hours per class, fishing / not fishing and 0.5-knot bin): the reference
  # speeds for the conservative estimate of the fishing inside closed areas (report Appendix D.1)
  tar_file_read(
    name = fleet_speeds_us_csv,
    command = "sql/fleet_speeds_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "fleet_speeds_us.csv"), billing_project = billing_project, max_gb = max_gb_scans
    ),
    format = "file"
  ),
  tar_file_read(
    name = monument_fishing_trips_csv,
    command = "sql/monument_fishing_trips.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   fleet_years_table = fleet_years_bq$tableReference$tableId,
                   monument_fishing_table = monument_fishing_bq$tableReference$tableId,
                   trips_table = trips_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold,
                   reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                   pmnm_expansion_closed = pmnm_expansion_closed, max_gap_hours = 12,
                   cut_longline_knots = 5.5, cut_purse_seine_knots = 5),
      path = file.path(out_dir, "monument_fishing_trips.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  # Transits, unit grids, NZ longliners, band daily (US-only reads of positions) ----
  tar_file_read(
    name = transits_by_area_csv,
    command = "sql/transits_by_area_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId, trips_base_table = trips_base_bq$tableReference$tableId, fleet_years_table = fleet_years_bq$tableReference$tableId,
                   gap_hours = gap_hours, transit_speed_knots = transit_speed_knots),
      path = file.path(out_dir, "transits_by_area_us.csv"), billing_project = billing_project, max_gb = max_gb_scans
    ),
    format = "file"
  ),
  tar_file_read(
    name = transits_by_zone_csv,
    command = "sql/transits_by_zone_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId, fleet_years_table = fleet_years_bq$tableReference$tableId, gap_hours = gap_hours,
                   transit_speed_knots = transit_speed_knots),
      path = file.path(out_dir, "transits_by_zone_us.csv"), billing_project = billing_project, max_gb = max_gb_scans
    ),
    format = "file"
  ),
  tar_file_read(
    name = transit_grid_csv,
    command = "sql/transit_grid_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId, gap_hours = gap_hours, transit_speed_knots = transit_speed_knots,
                   pixel_size = pixel_size, extents_sql = extents_sql),
      path = file.path(out_dir, "transit_grid_us.csv.gz"), billing_project = billing_project, max_gb = max_gb_scans
    ),
    format = "file"
  ),
  tar_file_read(
    name = vessel_grid_csv,
    command = "sql/vessel_grid_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId, fishing_score_threshold = fishing_score_threshold,
                   pixel_size = pixel_size, extents_sql = extents_sql),
      path = file.path(out_dir, "vessel_grid_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = nz_ll_vessels_csv,
    command = "sql/nz_longline_vessels_us.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId, fleet_years_table = fleet_years_bq$tableReference$tableId,
                   fishing_score_threshold = fishing_score_threshold, lat_max = -30),
      path = file.path(out_dir, "nz_longline_vessels_us.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = positions_by_year_csv,
    command = "sql/positions_by_year.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   fleet_years_table = fleet_years_bq$tableReference$tableId),
      path = file.path(out_dir, "positions_by_year.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  tar_file_read(
    name = band_daily_csv,
    command = "sql/band_daily.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId, date_from = band_daily_dates[1], date_to = band_daily_dates[2],
                   fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "band_daily_2025.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  # Pago Pago trip grid (all flags) ----
  tar_file_read(
    name = trip_grid_pp_csv,
    command = "sql/trip_grid_pago_pago.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                   positions_table = positions_bq$tableReference$tableId,
                   trips_table = trips_bq$tableReference$tableId,
                   trips_base_table = trips_base_bq$tableReference$tableId, port_label = port_label,
                   pixel_size = pixel_size, fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "q2_pago_pago_trip_effort_grid.csv.gz"), billing_project = billing_project,
      max_gb = max_gb
    ),
    format = "file"
  ),
  # Encounters (pihcmnm_encounters without fishing gear) and only the encounter-vessel trips the analysis reads ----
  tar_target(
    name = encounters_csv,
    download_query_to_csv(
      sql = glue::glue("SELECT * FROM `{bq_project}.{bq_dataset}.pihcmnm_encounters`
                        WHERE IFNULL(partner_class, '') != 'gear' ORDER BY start_time, encounter_id"),
      path = file.path(out_dir, "encounters.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  # FROZEN encounter-vessel trips: all trips of the vessels in the encounters (download of 2026-12-14, 1,006,683 rows,
  # loaded once with bq load into encounter_vessel_trips_frozen; sql/pihcmnm_encounter_vessel_trips.sql rebuilds it
  # from today's voyages for a refresh)
  tar_target(name = encounter_trips_frozen_table, "encounter_vessel_trips_frozen"),
  tar_file_read(
    name = encounter_trips_csv,
    command = "sql/encounter_vessel_trips.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, encounter_trips_table = encounter_trips_frozen_table, encounters_table = "pihcmnm_encounters",
                   port_label = port_label),
      path = file.path(out_dir, "encounter_vessel_trips.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  ),
  # Carrier fleet fishing: one position download (the fishing vessels' trips that met carriers), cut per question in R
  # by pipeline 02 ----
  tar_file_read(
    name = carrier_fishing_csv,
    command = "sql/carrier_fleet_fishing.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, positions_table = positions_bq$tableReference$tableId,
                   encounter_trips_table = encounter_trips_frozen_table, encounters_table = "pihcmnm_encounters",
                   port_label = port_label, pixel_size = pixel_size, fishing_score_threshold = fishing_score_threshold),
      path = file.path(out_dir, "carrier_fleet_fishing_positions.csv.gz"), billing_project = billing_project,
      max_gb = max_gb
    ),
    format = "file"
  ),
  # Vessel identities (one download for the monument / transit vessels and the carriers) ----
  # FROZEN: the identity_core rows of 2026-12-14 (vessel_identity.csv + carrier_identity.csv of the former downloads),
  # loaded once with bq load (GFW updated identities since). For a refresh:
  # "global-fishing-watch.pipe_ais_identity_v5_partners_published.identity_core".
  tar_target(name = identity_table, "emlab-gcp.pihc_mnm.vessel_identity_frozen"),
  tar_file_read(
    name = vessel_identity_csv,
    command = "sql/vessel_identity.sql",
    read = download_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, positions_table = positions_bq$tableReference$tableId,
                   monument_fishing_table = monument_fishing_bq$tableReference$tableId,
                   encounters_table = "pihcmnm_encounters", gap_hours = gap_hours,
                   identity_table = identity_table),
      path = file.path(out_dir, "vessel_identity.csv"), billing_project = billing_project, max_gb = max_gb
    ),
    format = "file"
  )
)
