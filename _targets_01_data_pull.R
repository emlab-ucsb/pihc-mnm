# Pipeline 01: load project geodata into BigQuery and run the GFW analysis queries.
#
# Run (from repo root, on sequoia):
#   source ~/opt/R/4.6.1/env.sh && export TMPDIR=$HOME/scratch/tmp
#   Rscript -e 'targets::tar_make(script = "_targets_01_data_pull.R")'
#
# Inputs are the processed geofiles in data/ (built OUTSIDE this pipeline by standalone scripts,
# e.g. r/01_boundaries.R). This pipeline only tracks those files and uploads them, so re-running
# r/01_boundaries.R automatically invalidates the matching upload targets.
#
# Every query goes through run_gfw_query_and_save_table(), which dry-runs first and stops above 10 GB.

# Setup ----
library(targets)
library(tarchetypes)

tar_source("r/functions.R")

project_directory <- file.path(
  get_data_directory_base(),
  "projects/current-projects/pihc-mnm"
)

tar_config_set(
  project = "01_data_pull",
  script = "_targets_01_data_pull.R",
  store = file.path(project_directory, "data/_targets/01_data_pull")
)
tar_config_set(project = "main", inherits = "01_data_pull")

tar_option_set(
  packages = c("dplyr", "sf", "bigrquery", "glue", "janitor", "readr"),
  format = "rds"
)

options(scipen = 20) # helps with BigQuery downloads

# BigQuery locations (dataset name to be confirmed before the first run)
bq_project <- "emlab-gcp"
billing_project <- "emlab-gcp"
bq_dataset <- "pihc_mnm"

list(
  # Analysis parameters ----
  tar_target(name = analysis_start, "2015-01-01"),
  tar_target(name = analysis_end, "2026-09-30"),
  # 2025 PIHMNM reopening window: NMFS letter to permit holders (Apr 25) to court order (Aug 8)
  tar_target(name = reopening_dates, c("2025-04-25", "2025-08-08")),
  # 2016 Papahānaumokuākea expansion: commercial fishing closed from the proclamation
  tar_target(name = pmnm_expansion_closed, "2016-08-26"),
  # Fishing = nnet_score above this (GFW publishes the score as 0 / 1, so any value in (0, 1) works)
  tar_target(name = fishing_score_threshold, 0.5),
  # Pings after an AIS gap longer than this (hours) are flagged: their hours cover the whole gap
  tar_target(name = gap_hours, 12),
  # Map grid cell size in degrees (as the preliminary maps and the ocean-ghg gridded queries)
  tar_target(name = pixel_size, 0.1),
  # Trips (GFW voyages): durations kept, as in emLab's ocean-ghg trip tables
  tar_target(name = min_trip_duration_minutes, 1),
  tar_target(name = max_trip_duration_days, 1095),
  # Trip distance: a step between consecutive kept positions longer than the position's own GFW hours by
  # more than this (hours) means positions are missing in between (bridged)
  tar_target(name = bridge_min_hours, 0.5),

  # Zone parameters ----
  tar_target(name = buffer_rings_km, c(10, 25, 50)),
  # Expansion pieces smaller than this are boundary mismatches between sources, merged into the core
  tar_target(name = sliver_km2, 100),

  # Source boundary layers (built by r/01_boundaries.R; tracked as files) ----
  tar_target(name = mnm_old_file, "data/boundaries/mnm_old.gpkg", format = "file"),
  tar_target(name = mnm_new_file, "data/boundaries/mnm_new.gpkg", format = "file"),
  tar_target(name = eez_file, "data/boundaries/eez.gpkg", format = "file"),
  tar_target(name = high_seas_file, "data/boundaries/high_seas.gpkg", format = "file"),
  # No WCPFC polygon: the AIS pings are already limited to WCPFC (GFW region tag), so the zones
  # need no REGION-OTHER (assigned by elimination). wcpfc.gpkg stays in data/ for maps only.

  # Analysis areas (see build_zones() in r/functions.R) ----
  # 44 areas: monument (11), buffer (21), eez (7), as_sector (3), region (REGION-US, REGION-HS).
  # Note: data/boundaries/zones.gpkg (45 areas, with REGION-OTHER) is the frozen input of the gfwr
  # preliminary pipeline (_targets_00_...); it is no longer built here.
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

  # Local copy in the repo (the source of the BigQuery table)
  tar_target(
    name = zones_file,
    write_gpkg(zones, "data/boundaries/zones_bq.gpkg", layer = "zones"),
    format = "file"
  ),

  # Upload to BigQuery as emlab-gcp.pihc_mnm.zones
  tar_target(
    name = zones_bq,
    upload_sf_to_bq_geography(
      x = sf::st_read(zones_file, quiet = TRUE),
      bq_table_name = "zones",
      bq_dataset = bq_dataset,
      billing_project = billing_project,
      bq_project = bq_project
    )
  ),

  # AIS pings (GFW pipe v5) ----
  # Cleaned ping-level messages of drifting longliners and purse seiners (any flag) inside WCPFC,
  # Jan 2015 - Sep 2026 (sql/pihcmnm_ais_messages.sql; decisions in
  # notes/2026-11-24-ais-positions-pull.md). The most expensive build in the project: built ONCE,
  # in yearly chunks (each query on the messages view pays ~28 GB of fixed overhead).
  # Full build dry run (2026-11-24): 27,296 GB (~24.8 TiB, ~$155), largest year 2025 = 4,962 GB.
  # No cost cap: each year's dry-run estimate is printed before running and the billed GB after.
  # Set up like the bwbs pipeline: the SQL file is tracked, so ANY edit to it (comments included)
  # makes this target outdated. Once the table is built, add `cue = tar_cue(mode = "never")` so it is
  # never rebuilt by accident (as ocean-ghg does for its ping table).
  # resume = TRUE: if the build stops part way, the next tar_make only runs the missing years (each
  # year is one job, so it is either fully in the table or not at all). Wait until no chunk job is
  # still running in BigQuery before re-running. To rebuild from scratch, delete the table first.
  # BUILT 2026-11-24 (12.5 min, billed 27,296 GB): 950,880,622 pings, 133.7 GB, 4,291 days.
  # Never rebuilt from now on (cue "never"). To force a rebuild: delete the table and remove the
  # cue (or tar_invalidate(pihcmnm_ais_messages_bq)), knowing it costs the full scan again.
  tar_file_read(
    name = pihcmnm_ais_messages_bq,
    command = "sql/pihcmnm_ais_messages.sql",
    cue = tar_cue(mode = "never"),
    read = create_bq_partitioned_table_in_chunks(
      sql_template = readr::read_file(!!.x),
      date_start = analysis_start,
      date_end = analysis_end,
      bq_project = bq_project,
      bq_dataset = bq_dataset,
      bq_table_name = "pihcmnm_ais_messages",
      partition_by = "DATE(timestamp)",
      cluster_by = "ssvid",
      billing_project = billing_project,
      chunk_by = "year",
      resume = TRUE
    )
  ),

  # Aggregated effort (benchmark against the gfwr preliminary analysis, then Q1-Q4) ----
  # One query each, saved as a table in BigQuery (as in the bwbs pipeline). They read only our ping
  # table (~110-120 GB each) and join the pings to the zones on the fly, so they are cheap to
  # rebuild: no "never" cue, they simply rebuild when their SQL, the zones, the parameters or the
  # ping table change. Downloads come as separate targets.

  # A. Effort by area: one row per vessel x area x month x reopening-dates flag (hours, fishing
  #    hours, no-score and gap hours, distance), incl. the WCPFC total and REGION-OTHER. For time
  #    series, shares and vessel counts.
  tar_file_read(
    name = pihcmnm_effort_by_area_bq,
    command = "sql/pihcmnm_effort_by_area.sql",
    read = run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(
          date_start = paste0("'", analysis_start, "'"),
          date_end = paste0("'", analysis_end, "'"),
          bq_project = bq_project,
          bq_dataset = bq_dataset,
          ais_messages_table = pihcmnm_ais_messages_bq$tableReference$tableId,
          zones_table = zones_bq$tableReference$tableId,
          fishing_score_threshold = fishing_score_threshold,
          gap_hours = gap_hours,
          reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
          reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")
        ),
      bq_table_name = "pihcmnm_effort_by_area",
      bq_dataset = bq_dataset,
      billing_project = billing_project,
      bq_project = bq_project
    )
  ),

  # B. Effort grid: one row per grid cell x month x reopening-dates flag x vessel class x flag group
  #    x monument area. For maps.
  tar_file_read(
    name = pihcmnm_effort_grid_bq,
    command = "sql/pihcmnm_effort_grid.sql",
    read = run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(
          date_start = paste0("'", analysis_start, "'"),
          date_end = paste0("'", analysis_end, "'"),
          bq_project = bq_project,
          bq_dataset = bq_dataset,
          ais_messages_table = pihcmnm_ais_messages_bq$tableReference$tableId,
          zones_table = zones_bq$tableReference$tableId,
          pixel_size = pixel_size,
          fishing_score_threshold = fishing_score_threshold,
          gap_hours = gap_hours,
          reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
          reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")
        ),
      bq_table_name = "pihcmnm_effort_grid",
      bq_dataset = bq_dataset,
      billing_project = billing_project,
      bq_project = bq_project
    )
  ),

  # Trips (port to port, GFW pipe v5 voyages) ----
  # C. Trips: one row per trip of the fleet vessels (ports, times, coverage, distance with missing
  #    stretches bridged, fishing), incl. trips with no positions so port visits are complete. For port use
  #    (Q2, Q3), trip duration and distance, Q4.
  tar_file_read(
    name = pihcmnm_trips_bq,
    command = "sql/pihcmnm_trips.sql",
    read = run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(
          date_start = paste0("'", analysis_start, "'"),
          date_end = paste0("'", analysis_end, "'"),
          bq_project = bq_project,
          bq_dataset = bq_dataset,
          ais_messages_table = pihcmnm_ais_messages_bq$tableReference$tableId,
          min_trip_duration_minutes = min_trip_duration_minutes,
          max_trip_duration_days = max_trip_duration_days,
          fishing_score_threshold = fishing_score_threshold,
          gap_hours = gap_hours,
          bridge_min_hours = bridge_min_hours
        ),
      bq_table_name = "pihcmnm_trips",
      bq_dataset = bq_dataset,
      billing_project = billing_project,
      bq_project = bq_project
    )
  ),

  # D. Trip effort by area: one row per trip x analysis area x monument status x reopening flag (hours,
  #    fishing hours, distance, first / last fishing time). For pre-arrival effort (Q2, Q3) and which trips
  #    fished where and when (e.g. the Johnston band while open or closed).
  tar_file_read(
    name = pihcmnm_trip_effort_by_area_bq,
    command = "sql/pihcmnm_trip_effort_by_area.sql",
    read = run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(
          date_start = paste0("'", analysis_start, "'"),
          date_end = paste0("'", analysis_end, "'"),
          bq_project = bq_project,
          bq_dataset = bq_dataset,
          ais_messages_table = pihcmnm_ais_messages_bq$tableReference$tableId,
          trips_table = pihcmnm_trips_bq$tableReference$tableId,
          zones_table = zones_bq$tableReference$tableId,
          fishing_score_threshold = fishing_score_threshold,
          gap_hours = gap_hours,
          reopening_start = reopening_dates[1],
          reopening_end = reopening_dates[2],
          pmnm_expansion_closed = pmnm_expansion_closed
        ),
      bq_table_name = "pihcmnm_trip_effort_by_area",
      bq_dataset = bq_dataset,
      billing_project = billing_project,
      bq_project = bq_project
    )
  ),

  # Encounters (GFW pipe v5 raw encounters) ----
  # E. Encounters: one row per encounter x fleet vessel, partner of any class, inside the WCPFC bounding box,
  #    with is_published (GFW's published-event filter) and the analysis area per layer. For fish carriers
  #    (Q2) and potential transshipment (Q3). Reads GFW tables only (not our ping table).
  #    Dry run (2026-12-14): 32.7 GB (raw encounters 25 GB, vessel info 5 GB).
  tar_file_read(
    name = pihcmnm_encounters_bq,
    command = "sql/pihcmnm_encounters.sql",
    read = run_gfw_query_and_save_table(
      sql = readr::read_file(!!.x) |>
        glue::glue(
          date_start = paste0("'", analysis_start, "'"),
          date_end = paste0("'", analysis_end, "'"),
          bq_project = bq_project,
          bq_dataset = bq_dataset,
          zones_table = zones_bq$tableReference$tableId,
          reopening_start_md = format(as.Date(reopening_dates[1]), "%m-%d"),
          reopening_end_md = format(as.Date(reopening_dates[2]), "%m-%d")
        ),
      bq_table_name = "pihcmnm_encounters",
      bq_dataset = bq_dataset,
      billing_project = billing_project,
      bq_project = bq_project
    )
  )

  # To add ----
  # - Downloads of A (and subsets of B) for the benchmark figures.
  # - seg_id -> vessel_id lookup, ping-to-trip assignment.
)
