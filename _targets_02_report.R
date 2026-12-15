# Pipeline 02: BigQuery report. Replicates the gfwr preliminary analysis (slides) with the BigQuery data,
# as a benchmark: same figures, same order, same results, each number next to its preliminary value.
#
# Run (from repo root, on sequoia), after pipeline 01 has built the BigQuery tables:
#   source ~/opt/R/4.6.1/env.sh && export TMPDIR=$HOME/scratch/tmp
#   Rscript -e 'targets::tar_make(script = "_targets_02_report.R", store = "<proj_dir>/data/_targets/02_report")'
#
# 1. Downloads (small queries on the pipeline 01 tables) -> CSV in data/bq_gfw_analysis/:
#    effort by area for US vessels, US fishing hours per 0.1 deg cell (gzipped), and daily US fishing in
#    the reopened band in 2025. They re-run when pipeline 01 rebuilds a table (last-modified times).
# 2. The CSVs are reshaped into the objects the preliminary figure functions read (r/functions_report.R),
#    and the figures are drawn with the same functions -> figures/preliminary_analysis/bq/.
# 3. The same facts are computed from the preliminary objects (pipeline 00 store, read-only) and from the
#    BigQuery ones, and the Quarto book in report/ (same layout as the ocean-ghg-bwbs report) is rendered
#    with tar_quarto() to docs/bq_gfw_analysis/.
# Nothing here changes pipeline 00 or 01.

# Setup ----
library(targets)
library(tarchetypes)

tar_source(c("r/functions.R", "r/functions_gfwr.R", "r/functions_figures_q1.R", "r/functions_figures_gg.R",
             "r/functions_report.R", "r/functions_q2.R", "r/functions_q2_encounters.R", "r/functions_q3.R"))

# Project folder: PIHC_PROJ_DIR when set (a local folder, e.g. when Nextcloud is not reachable), otherwise Nextcloud
project_directory <- Sys.getenv("PIHC_PROJ_DIR", file.path(get_data_directory_base(), "projects/current-projects/pihc-mnm"))
# Offline mode (PIHC_OFFLINE=1): no BigQuery and no Nextcloud. The BigQuery downloads reuse the CSVs already in
# data_out_dir (the queries are not run), and the benchmark against the preliminary analysis (pipeline 00 store on
# Nextcloud) is skipped. Build with an explicit store, e.g. PIHC_PROJ_DIR=~/pihc-mnm-local
offline <- identical(Sys.getenv("PIHC_OFFLINE"), "1")

if (!nzchar(Sys.getenv("PIHC_PROJ_DIR"))) {
  tar_config_set(
    project = "02_report",
    script = "_targets_02_report.R",
    store = file.path(project_directory, "data/_targets/02_report")
  )
}

tar_option_set(
  packages = c("dplyr", "sf", "readr", "bigrquery", "ggplot2", "patchwork", "knitr"),
  format = "rds"
)

options(scipen = 20) # helps with BigQuery downloads

# Quarto CLI: not on PATH on sequoia, but bundled with RStudio Server
if (!nzchar(Sys.which("quarto")) && file.exists("/usr/lib/rstudio-server/bin/quarto/bin/quarto")) {
  Sys.setenv(QUARTO_PATH = "/usr/lib/rstudio-server/bin/quarto/bin/quarto")
}

bq_project <- "emlab-gcp"
billing_project <- "emlab-gcp"
bq_dataset <- "pihc_mnm"

data_out_dir <- "data/bq_gfw_analysis" # downloaded CSVs, versioned in the repo
images_dir <- "figures/preliminary_analysis/bq" # report figures: BigQuery versions of the preliminary analysis (gitignored)
pc_working_dir <- "figures/public_comment/working" # public comment figures made here, with titles (gitignored)
report_fig_dir <- "figures/report" # final report figures, by question (gitignored until final)
pc_dir <- "figures/public_comment" # public comment figures for the document: no titles, sized for the page (gitignored)
prelim_store <- file.path(project_directory, "data/_targets/00_gfwr_preliminary_analysis")

list(
  # Parameters ----
  tar_target(name = fishing_score_threshold, 0.5),
  # Days of the daily chart of the reopened band (as the preliminary slide)
  tar_target(name = band_daily_dates, c("2025-04-15", "2025-08-15")),
  # 2025 PIHMNM reopening (NMFS letter to court order) and Papahanaumokuakea 2016 expansion proclamation:
  # when each monument area was open / closed to commercial fishing (Honolulu dates)
  tar_target(name = reopening_dates, c("2025-04-25", "2025-08-08")),
  tar_target(name = pmnm_expansion_closed, "2016-08-26"),
  # Transits: positions after an AIS gap longer than this (h) are left out (they carry the whole gap);
  # positions faster than this (knots) count as moving (transiting vs drifting / stopped)
  tar_target(name = gap_hours, 12),
  tar_target(name = transit_speed_knots, 4),
  # Map grid cell size (degrees) and trip filters (as in ocean-ghg: 1 min to 3 years)
  tar_target(name = pixel_size, 0.1),
  tar_target(name = min_trip_duration_minutes, 1),
  tar_target(name = max_trip_duration_days, 3 * 365),
  # Analysis period (as pipeline 01), for the queries that read GFW tables directly
  tar_target(name = analysis_start, "2015-01-01"),
  tar_target(name = analysis_end, "2026-09-30"),

  # BigQuery tables built by pipeline 01: last-modified times (free metadata, checked on every run) ----
  tar_target(name = ais_messages_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_ais_messages"),
             cue = tar_cue(mode = "always")),
  tar_target(name = zones_modified, bq_table_modified(bq_project, bq_dataset, "zones"),
             cue = tar_cue(mode = "always")),
  tar_target(name = effort_by_area_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_effort_by_area"),
             cue = tar_cue(mode = "always")),
  tar_target(name = effort_grid_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_effort_grid"),
             cue = tar_cue(mode = "always")),
  tar_target(name = trips_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_trips"),
             cue = tar_cue(mode = "always")),
  tar_target(name = trip_effort_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_trip_effort_by_area"),
             cue = tar_cue(mode = "always")),

  # Q2 Pago Pago: trips arriving at or departing from the port, and their effort by area ----
  # Raw downloads (no merging or classification of trips: done in R). Port names from the current GFW
  # anchorage table (the named_anchorages view used by the trips table is an older version).
  tar_target(name = q2_port_label, "PAGO PAGO HARBOR"),
  tar_target(name = anchorages_table, "global-fishing-watch.anchorages.named_anchorages_v20260302"),
  tar_file_read(
    name = q2_port_trips_csv,
    command = "sql/q2_port_trips.sql",
    read = {
      trips_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                     anchorages_table = anchorages_table, port_label = q2_port_label),
        path = file.path(data_out_dir, "q2_pago_pago_trips.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_file_read(
    name = q2_port_trip_effort_csv,
    command = "sql/q2_port_trip_effort_by_area.sql",
    read = {
      trips_modified
      trip_effort_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                     trip_effort_table = "pihcmnm_trip_effort_by_area", anchorages_table = anchorages_table,
                     port_label = q2_port_label),
        path = file.path(data_out_dir, "q2_pago_pago_trip_effort_by_area.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),

  # Q2 fish carriers and Q3 potential transshipment: encounters and the trips of the vessels involved ----
  # Raw downloads (matching encounters to trips, chaining port-to-port hops and classifying partners: in R).
  tar_target(name = encounters_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_encounters"),
             cue = tar_cue(mode = "always")),
  # Encounters table as is (one row per encounter x fleet vessel), without the encounters with fishing gear (AIS
  # buoys, partner_class 'gear'): 3.18 M of the 3.35 M rows, mostly non-US longliners next to their own buoys
  tar_target(
    name = encounters_csv,
    {
      encounters_modified
      download_bq_query_to_csv(
        sql = glue::glue("SELECT * FROM `{bq_project}.{bq_dataset}.pihcmnm_encounters`
                          WHERE IFNULL(partner_class, '') != 'gear' ORDER BY start_time, encounter_id"),
        path = file.path(data_out_dir, "encounters.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Encounters with fishing gear, counted per year x fleet vessel class x flag x published flag (for the record)
  tar_target(
    name = encounters_gear_summary_csv,
    {
      encounters_modified
      download_bq_query_to_csv(
        sql = glue::glue("SELECT EXTRACT(YEAR FROM start_time) AS year, fleet_class, fleet_flag, is_published,
                            COUNT(*) AS encounters,
                            COUNT(DISTINCT fleet_ssvid) AS fleet_vessels, COUNT(DISTINCT partner_ssvid) AS gear_ids
                          FROM `{bq_project}.{bq_dataset}.pihcmnm_encounters`
                          WHERE partner_class = 'gear' GROUP BY 1, 2, 3, 4 ORDER BY 1, 2, 3, 4"),
        path = file.path(data_out_dir, "encounters_gear_summary.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # All trips of the vessels in the encounters table (both sides). Dry run (2026-12-14): ~43 GB (voyages_c3 41 GB)
  tar_file_read(
    name = encounter_vessel_trips_csv,
    command = "sql/pihcmnm_encounter_vessel_trips.sql",
    read = {
      encounters_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(date_start = paste0("'", analysis_start, "'"), date_end = paste0("'", analysis_end, "'"),
                     bq_project = bq_project, bq_dataset = bq_dataset, encounters_table = "pihcmnm_encounters",
                     anchorages_table = anchorages_table, min_trip_duration_minutes = min_trip_duration_minutes,
                     max_trip_duration_days = max_trip_duration_days),
        path = file.path(data_out_dir, "encounter_vessel_trips.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Trips of ANY vessel (carriers, bunkers, cargo, fishing) arriving at or departing from Pago Pago.
  # Reads GFW tables only. Dry run (2026-12-14): ~47 GB (voyages_c3 41 GB)
  tar_file_read(
    name = q2_port_trips_all_vessels_csv,
    command = "sql/q2_port_trips_all_vessels.sql",
    read = download_bq_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(date_start = paste0("'", analysis_start, "'"), date_end = paste0("'", analysis_end, "'"),
                   anchorages_table = anchorages_table, port_label = q2_port_label,
                   min_trip_duration_minutes = min_trip_duration_minutes,
                   max_trip_duration_days = max_trip_duration_days),
      path = file.path(data_out_dir, "q2_pago_pago_trips_all_vessels.csv"),
      billing_project = billing_project
    ),
    format = "file"
  ),

  # Downloads -> data/bq_gfw_analysis/ ----
  # Effort by area, US vessels (the scope of the preliminary analysis)
  tar_file_read(
    name = effort_by_area_us_csv,
    command = "sql/report_effort_by_area_us.sql",
    read = {
      effort_by_area_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     effort_by_area_table = "pihcmnm_effort_by_area"),
        path = file.path(data_out_dir, "effort_by_area_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # US fishing hours per 0.1 deg cell x month x reopening flag x class x monument area (gzipped CSV:
  # ~750k rows, over the 49 MB repo limit as plain CSV)
  tar_file_read(
    name = effort_grid_us_csv,
    command = "sql/report_effort_grid_us.sql",
    read = {
      effort_grid_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     effort_grid_table = "pihcmnm_effort_grid"),
        path = file.path(data_out_dir, "effort_grid_us.csv.gz"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Daily US fishing hours per vessel inside the reopened band (Apr 15 - Aug 15, 2025)
  tar_file_read(
    name = band_daily_csv,
    command = "sql/report_band_daily.sql",
    read = {
      ais_messages_modified
      zones_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages", zones_table = "zones",
                     date_from = band_daily_dates[1], date_to = band_daily_dates[2],
                     fishing_score_threshold = fishing_score_threshold),
        path = file.path(data_out_dir, "band_daily_2025.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # All US fishing inside the monument areas, by vessel x area x trip x open / closed status, with the
  # first / last fishing ping, the trip's ports and the vessel's name, callsign and IMO (ping table)
  tar_file_read(
    name = monument_fishing_us_csv,
    command = "sql/report_monument_fishing_us.sql",
    read = {
      ais_messages_modified
      zones_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages", zones_table = "zones",
                     fishing_score_threshold = fishing_score_threshold,
                     reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                     pmnm_expansion_closed = pmnm_expansion_closed,
                     min_trip_duration_minutes = min_trip_duration_minutes,
                     max_trip_duration_days = max_trip_duration_days),
        path = file.path(data_out_dir, "monument_fishing_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # US non-fishing presence (transits) inside the monuments and buffer rings, by vessel x area x trip
  # (ping table; positions in port and after long AIS gaps left out)
  tar_file_read(
    name = transits_by_area_us_csv,
    command = "sql/report_transits_by_area_us.sql",
    read = {
      ais_messages_modified
      zones_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages", zones_table = "zones",
                     gap_hours = gap_hours, transit_speed_knots = transit_speed_knots,
                     min_trip_duration_minutes = min_trip_duration_minutes,
                     max_trip_duration_days = max_trip_duration_days),
        path = file.path(data_out_dir, "transits_by_area_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # US non-fishing presence (transits) by vessel x gear x zone over the whole study area (EEZs, American Samoa
  # sectors, regions, WCPFC), same definition as transits_by_area_us_csv (summary table of appendix A)
  tar_file_read(
    name = transits_by_zone_us_csv,
    command = "sql/report_transits_by_zone_us.sql",
    read = {
      ais_messages_modified
      zones_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages", zones_table = "zones",
                     layers = "'eez', 'as_sector', 'region'",
                     gap_hours = gap_hours, transit_speed_knots = transit_speed_knots,
                     min_trip_duration_minutes = min_trip_duration_minutes,
                     max_trip_duration_days = max_trip_duration_days),
        path = file.path(data_out_dir, "transits_by_zone_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # US non-fishing hours per 0.1 deg cell x year around each monument unit (transit maps)
  tar_file_read(
    name = transit_grid_us_csv,
    command = "sql/report_transit_grid_us.sql",
    read = {
      ais_messages_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages",
                     gap_hours = gap_hours, transit_speed_knots = transit_speed_knots,
                     pixel_size = pixel_size, extents_sql = report_extents_sql(),
                     min_trip_duration_minutes = min_trip_duration_minutes,
                     max_trip_duration_days = max_trip_duration_days),
        path = file.path(data_out_dir, "transit_grid_us.csv.gz"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Distinct US vessels with fishing per 0.1 deg cell around each monument unit, 2015 - Sep 2026 (overview unit maps)
  tar_file_read(
    name = vessel_grid_us_csv,
    command = "sql/report_vessel_grid_us.sql",
    read = {
      ais_messages_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages",
                     fishing_score_threshold = fishing_score_threshold,
                     pixel_size = pixel_size, extents_sql = report_extents_sql()),
        path = file.path(data_out_dir, "vessel_grid_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # US drifting longline fishing hours per vessel x month south of 30 S (east of New Zealand, appendix A)
  tar_file_read(
    name = nz_ll_vessels_us_csv,
    command = "sql/report_nz_longline_vessels_us.sql",
    read = {
      ais_messages_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages",
                     fishing_score_threshold = fishing_score_threshold, lat_max = -30),
        path = file.path(data_out_dir, "nz_longline_vessels_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # US longline trips by vessel and port pair, and fishing hours by area of the Hawaiʻi trips (report 1.3)
  tar_file_read(
    name = ll_trip_ports_us_csv,
    command = "sql/report_ll_trip_ports_us.sql",
    read = {
      ais_messages_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips"),
        path = file.path(data_out_dir, "ll_trip_ports_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_file_read(
    name = hi_ll_trip_effort_us_csv,
    command = "sql/report_hi_ll_trip_effort_us.sql",
    read = {
      ais_messages_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                     trip_effort_table = "pihcmnm_trip_effort_by_area"),
        path = file.path(data_out_dir, "hi_ll_trip_effort_us.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Foreign fishing hours per 0.1 deg cell x vessel class, 2015 - Sep 2026 (fleet-context map)
  tar_file_read(
    name = effort_grid_foreign_csv,
    command = "sql/report_effort_grid_foreign.sql",
    read = {
      effort_grid_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     effort_grid_table = "pihcmnm_effort_grid"),
        path = file.path(data_out_dir, "effort_grid_foreign.csv.gz"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Fishing hours per year x vessel class x flag group (US / foreign / unknown), WCPFC (fleet effort trends)
  tar_file_read(
    name = effort_year_fleets_csv,
    command = "sql/report_effort_year_fleets.sql",
    read = {
      effort_grid_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     effort_grid_table = "pihcmnm_effort_grid"),
        path = file.path(data_out_dir, "effort_year_fleets.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Fishing hours per year x 1 degree cell x vessel class x flag group, WCPFC (fleet trends in the US grounds)
  tar_file_read(
    name = effort_grid_1deg_year_csv,
    command = "sql/report_effort_grid_1deg_year_fleets.sql",
    read = {
      effort_grid_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     effort_grid_table = "pihcmnm_effort_grid"),
        path = file.path(data_out_dir, "effort_grid_1deg_year_fleets.csv.gz"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  # Registry-matched identities (GFW pipe v5 identity_core) of the vessels in the monument fishing and
  # transit tables, matched to each row by MMSI and time in R (match_identity_by_time())
  tar_file_read(
    name = vessel_identity_csv,
    command = "sql/report_vessel_identity.sql",
    read = download_bq_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(ssvid_list = report_ssvid_list_sql(c(monument_fishing_us_csv, transits_by_area_us_csv))),
      path = file.path(data_out_dir, "vessel_identity.csv"),
      billing_project = billing_project
    ),
    format = "file"
  ),
  tar_target(name = effort_by_area_us, read_effort_by_area_csv(effort_by_area_us_csv)),
  tar_target(name = effort_grid_us, read_effort_grid_csv(effort_grid_us_csv)),
  tar_target(name = band_daily, read_band_daily_csv(band_daily_csv)),

  # Boundaries for the maps ----
  # The frozen zones of the preliminary analysis (45 areas, with REGION-OTHER), as the figures expect;
  # the 44 BigQuery areas are identical (data/boundaries/zones_bq.gpkg)
  tar_target(name = zones_file, "data/boundaries/zones.gpkg", format = "file"),
  tar_target(name = areas_all, sf::st_read(zones_file, quiet = TRUE)),
  tar_target(name = high_seas_file, "data/boundaries/high_seas.gpkg", format = "file"),
  tar_target(name = wcpfc_file, "data/boundaries/wcpfc.gpkg", format = "file"),
  tar_target(name = high_seas_sf, sf::st_read(high_seas_file, quiet = TRUE)),
  tar_target(name = wcpfc_sf, sf::st_read(wcpfc_file, quiet = TRUE)),
  tar_target(name = land, load_land()),

  # Fishing hours per 0.1 deg cell x month of the trips arriving at Pago Pago and the trip before each arrival (ping
  # table, dry run 48.4 GB on 2026-12-14), for the maps and the US / non-US overlap
  tar_file_read(
    name = q2_port_trip_effort_grid_csv,
    command = "sql/q2_port_trip_effort_grid.sql",
    read = {
      trips_modified
      ais_messages_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                     ais_messages_table = "pihcmnm_ais_messages", anchorages_table = anchorages_table,
                     port_label = q2_port_label, pixel_size = pixel_size, fishing_score_threshold = fishing_score_threshold),
        path = file.path(data_out_dir, "q2_pago_pago_trip_effort_grid.csv.gz"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),

  # Q2 Pago Pago: classify the trips, pre-arrival fishing by area, figures -> figures/report/ ----
  # Trip types and rules: r/functions_q2.R and notes/2026-12-14-q2-pago-pago.md
  tar_target(name = q2_period, c("2015-01-01", "2026-09-30")),
  tar_target(name = q2_hop_max_hours, 48),
  tar_target(name = q2_stop_max_hours, 72),
  tar_target(name = q2_trips, read_q2_csv(q2_port_trips_csv)),
  tar_target(name = q2_effort, read_q2_csv(q2_port_trip_effort_csv)),
  tar_target(name = q2_arrivals, prep_q2_arrivals(q2_trips, q2_period, q2_hop_max_hours, q2_stop_max_hours, chain = FALSE)),
  tar_target(name = q2_classes, q2_trip_area_classes(q2_effort)),
  tar_target(name = q2_pre, q2_prearrival(q2_arrivals, q2_classes)),
  tar_target(name = q2_monuments, q2_monument_visits(q2_arrivals, q2_effort, reopening_dates)),
  tar_target(name = q2_fig_flags, fig_q2_flags(q2_arrivals, file.path(report_fig_dir, "q2_visits_flags.png")), format = "file"),
  tar_target(name = q2_fig_pre_hours, fig_q2_prearrival(q2_pre, q2_effort, file.path(report_fig_dir, "q2_prearrival_hours.png")), format = "file"),
  tar_target(name = q2_fig_pre_share, fig_q2_prearrival(q2_pre, q2_effort, file.path(report_fig_dir, "q2_prearrival_share.png"), share = TRUE),
             format = "file"),
  tar_target(name = q2_fig_foreign_share_total,
             fig_q2_foreign_share_total(q2_pre, file.path(report_fig_dir, "q2.1_fishing_us_nonus.png")), format = "file"),
  tar_target(name = q2_fig_us_nonus, pc_fig(fig_q2_us_nonus(q2_arrivals, q2_pre, file.path(report_fig_dir, "q2.1_us_nonus.png")),
    width = 9), format = "file"),
  tar_target(name = q2_fig_vessels_share, fig_q2_vessels_share(q2_arrivals, file.path(report_fig_dir, "q2.2_vessels_us_nonus.png")),
             format = "file"),
  tar_target(name = q2_fig_trips_share, fig_q2_trips_share(q2_arrivals, file.path(report_fig_dir, "q2.2b_trips_us_nonus.png")),
             format = "file"),
  # Where the vessels arriving at Pago Pago fished (0.1 deg grid) and US / non-US overlap
  tar_target(name = q2_grid, q2_grid_prep(read_q2_csv(q2_port_trip_effort_grid_csv), q2_arrivals)),
  tar_target(name = q2_fig_grid_map_ll,
             fig_q2_grid_map(q2_grid, "Drifting longline", areas_all, wcpfc_sf, high_seas_sf, land,
                             file.path(report_fig_dir, "q2.3_grid_map_longline.png")), format = "file"),
  tar_target(name = q2_fig_grid_map_ps,
             fig_q2_grid_map(q2_grid, "Tuna purse seine", areas_all, wcpfc_sf, high_seas_sf, land,
                             file.path(report_fig_dir, "q2.4_grid_map_purse_seine.png")), format = "file"),
  tar_target(name = q2_fig_overlap_map,
             fig_q2_overlap_map(q2_grid, areas_all, wcpfc_sf, high_seas_sf, land, file.path(report_fig_dir, "q2.5_overlap_map.png")),
             format = "file"),
  tar_target(name = q2_shared_regions, q2_shared_by_region(q2_grid, areas_all)),
  tar_target(name = q2_tab_rings, tab_q2_rings(q2_effort, q2_pre, file.path(report_fig_dir, "q2_rings_by_monument.csv")),
             format = "file"),
  tar_target(name = q2_tab_overlap_regions, tab_q2_overlap_regions(q2_shared_regions, file.path(report_fig_dir, "q2.7_overlap_by_area.csv")),
             format = "file"),
  # Q2 fish carriers and Q3 potential transshipment (r/functions_q2_encounters.R) ----
  # Encounters inside WCPFC (fishing gear left out in the download), each vessel's next port, carrier arrivals at Pago Pago
  tar_target(name = enc_pp_days, 30),
  tar_target(name = enc_trips, read_q2_csv(encounter_vessel_trips_csv)),
  tar_target(name = pp_all_trips, read_q2_csv(q2_port_trips_all_vessels_csv)),
  tar_target(name = enc, prep_encounters(read_encounters_csv(encounters_csv), wcpfc_sf, enc_trips, q2_port_label, enc_pp_days)),
  # Carrier trips of interest: carrier trips with at least one published encounter with the fleet inside WCPFC, and
  # the port where each ended. pp_carriers (all carrier arrivals at Pago Pago) is only used for one number of scale
  tar_target(name = carrier_trips, prep_carrier_trips(enc, q2_port_label)),
  tar_target(name = pp_carriers, prep_pp_carrier_arrivals(pp_all_trips, enc, q2_hop_max_hours)),
  # Fishing of the fishing vessels on the trips in which they met a carrier that then went to Pago Pago
  tar_target(name = carrier_pp_fleet_trips, prep_carrier_pp_fleet_trips(enc, enc_trips)),
  tar_file_read(
    name = carrier_pp_fleet_effort_csv,
    command = "sql/q2_carrier_pp_fleet_effort.sql",
    read = download_bq_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, ais_messages_table = "pihcmnm_ais_messages",
                   trips_array = trips_array_sql(carrier_pp_fleet_trips), ssvid_list = ssvid_array_sql(carrier_pp_fleet_trips$ssvid),
                   time_filter = trips_time_filter_sql(carrier_pp_fleet_trips),
                   pixel_size = pixel_size, fishing_score_threshold = fishing_score_threshold),
      path = file.path(data_out_dir, "q2_carrier_pp_fleet_effort.csv"),
      billing_project = billing_project
    ),
    format = "file"
  ),
  tar_target(name = carrier_pp_fleet_effort, prep_carrier_pp_fleet_effort(carrier_pp_fleet_effort_csv, carrier_pp_fleet_trips)),
  tar_target(name = pp_classes, pp_arrivals_by_class(pp_all_trips, q2_hop_max_hours)),
  # Registry identities of the carriers of interest (sql/report_vessel_identity.sql)
  tar_file_read(
    name = carrier_identity_csv,
    command = "sql/report_vessel_identity.sql",
    read = download_bq_query_to_csv(
      sql = readr::read_file(!!.x) |> glue::glue(ssvid_list = ssvid_array_sql(carrier_trips$ssvid)),
      path = file.path(data_out_dir, "carrier_identity.csv"),
      billing_project = billing_project
    ),
    format = "file"
  ),
  tar_target(name = q2_fig_encounters_year, fig_q2_encounters_year(enc, file.path(report_fig_dir, "q2.8_encounters_year.png")),
             format = "file"),
  tar_target(name = q2_fig_carrier_encounters_year,
             fig_q2_carrier_encounters_year(enc, file.path(report_fig_dir, "q2.8b_carrier_encounters_year.png")), format = "file"),
  tar_target(name = q2_fig_carrier_map, fig_q2_carrier_map(enc, areas_all, wcpfc_sf, high_seas_sf, land,
                                                           file.path(report_fig_dir, "q2.9_carrier_encounters_map.png")),
             format = "file"),
  tar_target(name = q2_fig_carrier_pp_map,
             fig_q2_carrier_pp_map(enc, read_vessel_identity_csv(carrier_identity_csv), areas_all, wcpfc_sf, high_seas_sf, land,
                                   file.path(report_fig_dir, "q2.16_carrier_pago_pago_map.png"), carrier_pp_fleet_effort), format = "file"),
  tar_target(name = q2_fig_carrier_next_port, fig_q2_carrier_next_port(carrier_trips, file.path(report_fig_dir, "q2.10_carrier_next_port.png")),
             format = "file"),
  tar_target(name = q2_fig_carrier_pp_trips,
             fig_q2_carrier_pp_trips(carrier_trips, file.path(report_fig_dir, "q2.18_carrier_trips_pago_pago.png")), format = "file"),
  tar_target(name = q2_fig_carrier_trips_ports,
             fig_q2_carrier_trips_ports(carrier_trips, file.path(report_fig_dir, "q2.11_carrier_trips_ports.png")), format = "file"),
  tar_target(name = q2_fig_ll_carrier_trips, fig_q2_ll_carrier_trips(q2_arrivals, enc, file.path(report_fig_dir, "q2.15_longline_trips_carrier.png")),
             format = "file"),
  tar_target(name = q2_tab_encounters_location, tab_q2_encounters_location(enc, file.path(report_fig_dir, "q2.12_encounters_location.csv")),
             format = "file"),
  tar_target(name = q2_tab_raw_published, tab_q2_raw_published(enc, file.path(report_fig_dir, "q2.13_encounters_raw_published.csv")),
             format = "file"),
  tar_target(name = q2_tab_carrier_pp_trips,
             tab_q2_carrier_pp_trips(carrier_trips, read_vessel_identity_csv(carrier_identity_csv),
                                     file.path(report_fig_dir, "q2.14_carrier_trips_pago_pago.csv")),
             format = "file"),
  tar_target(name = q2_tab_carrier_trip_ports,
             tab_q2_carrier_trip_ports(carrier_trips, file.path(report_fig_dir, "q2.17_carrier_trip_ports.csv")), format = "file"),
  tar_target(name = q2_fig_coverage, pc_fig(fig_q2_coverage(q2_arrivals, file.path(report_fig_dir, "q2_coverage.png")), width = 9),
             format = "file"),
  tar_target(name = q2_fig_types_coverage, fig_q2_types_coverage(q2_arrivals, file.path(report_fig_dir, "q2.a1_types_coverage.png")),
             format = "file"),

  # Q3 ports of the US purse seine fleet (r/functions_q3.R): every trip of the fleet and its fishing by area ----
  tar_target(name = q3_fleet_filter,
             "t.flag = 'USA' AND t.vessel_class IN ('tuna_purse_seines', 'purse_seines', 'other_purse_seines')"),
  tar_file_read(
    name = q3_fleet_trips_csv,
    command = "sql/q3_fleet_trips.sql",
    read = {
      trips_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                     anchorages_table = anchorages_table, fleet_filter = q3_fleet_filter),
        path = file.path(data_out_dir, "q3_us_ps_trips.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_file_read(
    name = q3_fleet_trip_effort_csv,
    command = "sql/q3_fleet_trip_effort_by_area.sql",
    read = {
      trips_modified
      trip_effort_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                     trip_effort_table = "pihcmnm_trip_effort_by_area", fleet_filter = q3_fleet_filter),
        path = file.path(data_out_dir, "q3_us_ps_trip_effort_by_area.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_target(name = q3_trips, read_q2_csv(q3_fleet_trips_csv)),
  tar_target(name = q3_effort, read_q2_csv(q3_fleet_trip_effort_csv)),
  tar_target(name = q3_arrivals, prep_q3_arrivals(q3_trips, q2_period, q2_hop_max_hours, q2_stop_max_hours)),
  tar_target(name = q3_classes, q2_trip_area_classes(q3_effort)),
  tar_target(name = q3_pre, q3_prearrival(q3_arrivals, q3_classes)),
  tar_target(name = q3_monuments, q2_monument_visits(dplyr::filter(q3_arrivals, landing), q3_effort, reopening_dates)),
  tar_target(name = q3_fig_ports_year, fig_q3_ports_year(q3_arrivals, file.path(report_fig_dir, "q3.1_us_ps_ports_year.png")), format = "file"),
  tar_target(name = q3_fig_prearrival_ports,
             fig_q3_prearrival_ports(q3_pre, q3_effort, q3_arrivals, file.path(report_fig_dir, "q3.2_us_ps_prearrival_ports.png")), format = "file"),
  tar_target(name = q3_tab_ports, tab_q3_ports(q3_arrivals, q3_pre, file.path(report_fig_dir, "q3.3_us_ps_ports.csv"), min_arrivals = 1), format = "file"),
  tar_target(name = q3_enc, q3_us_ps_enc(enc)),
  tar_target(name = q3_enc_fleet_trips, prep_q3_enc_fleet_trips(q3_enc, enc_trips)),
  # Fishing of the US purse seiners on the trips where they met a carrier, before / after their last encounter
  tar_file_read(
    name = q3_enc_fleet_effort_csv,
    command = "sql/q2_carrier_pp_fleet_effort.sql",
    read = download_bq_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, ais_messages_table = "pihcmnm_ais_messages",
                   trips_array = trips_array_sql(q3_enc_fleet_trips), ssvid_list = ssvid_array_sql(q3_enc_fleet_trips$ssvid),
                   # only the fishing before the last encounter is used: the scan stops there (fishing_hours_after is partial)
                   time_filter = trips_time_filter_sql(dplyr::mutate(q3_enc_fleet_trips, arrival_time = pmin(arrival_time, last_encounter_time))),
                   pixel_size = pixel_size, fishing_score_threshold = fishing_score_threshold),
      path = file.path(data_out_dir, "q3_us_ps_carrier_fleet_effort.csv"),
      billing_project = billing_project
    ),
    format = "file"
  ),
  tar_target(name = q3_enc_fleet_effort, prep_carrier_pp_fleet_effort(q3_enc_fleet_effort_csv, q3_enc_fleet_trips)),
  # Fishing hours per hour on the same trips, whole trip (to split the fishing between the carriers met and the purse
  # seiner's own arrival port)
  tar_file_read(
    name = q3_carrier_fleet_hourly_csv,
    command = "sql/q3_carrier_fleet_fishing_hourly.sql",
    read = download_bq_query_to_csv(
      sql = readr::read_file(!!.x) |>
        glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, ais_messages_table = "pihcmnm_ais_messages",
                   trips_array = trips_array_sql(q3_enc_fleet_trips), ssvid_list = ssvid_array_sql(q3_enc_fleet_trips$ssvid),
                   time_filter = trips_time_filter_sql(q3_enc_fleet_trips), fishing_score_threshold = fishing_score_threshold),
      path = file.path(data_out_dir, "q3_us_ps_carrier_fleet_fishing_hourly.csv"),
      billing_project = billing_project
    ),
    format = "file"
  ),
  tar_target(name = q3_carrier_fleet_split, q3_carrier_split(q3_carrier_fleet_hourly_csv, q3_enc)),
  tar_target(name = q3_hours_route, q3_hours_by_route(q3_pre, q3_carrier_fleet_split)),
  tar_target(name = q3_fig_hours_route, fig_q3_hours_route(q3_hours_route, q3_arrivals, file.path(report_fig_dir, "q3.6_us_ps_hours_by_route.png")),
             format = "file"),
  tar_target(name = q3_fig_enc_map, fig_q3_us_ps_enc_map(q3_enc, areas_all, wcpfc_sf, high_seas_sf, land,
                                                         file.path(report_fig_dir, "q3.4_us_ps_carrier_encounters_map.png"),
                                                         effort = q3_enc_fleet_effort), format = "file"),
  tar_target(name = q3_tab_enc, tab_q3_us_ps_enc(q3_enc, q3_hours_route, file.path(report_fig_dir, "q3.5_us_ps_carrier_encounters.csv")), format = "file"),

  # BigQuery data -> the objects the preliminary figures read ----
  tar_target(name = q1_area_ids, report_q1_area_ids(areas_all)),
  tar_target(name = pm_area_ids, report_pm_area_ids(areas_all)),
  tar_target(name = hours_wcpfc, build_bq_hours_by_area(effort_by_area_us, areas_all, q1_area_ids)),
  tar_target(name = hours_pm, build_bq_hours_by_area(effort_by_area_us, areas_all, pm_area_ids)),
  tar_target(name = vessels, build_bq_vessels(effort_by_area_us, areas_all, q1_area_ids)),
  tar_target(name = reopening_check, summarise_reopening(hours_wcpfc, summarise_vessels_by_area(vessels))),
  tar_target(name = q1_data, build_q1_data(hours_wcpfc, vessels, areas_all)),
  tar_target(name = grid_bins, build_bq_grid_bins(effort_grid_us)),
  tar_target(name = red_cells, build_bq_red_cells(effort_grid_us)),
  tar_target(name = gear_bins, build_bq_gear_bins(effort_grid_us)),
  # Trips: from the preliminary analysis (GFW API port visits), with the band hours recomputed from
  # BigQuery, until they are rebuilt from BigQuery voyages
  tar_target(name = prelim_band_trips_file, "data/gfwr_preliminary_analysis/band_trips_2025.csv", format = "file"),
  tar_target(name = prelim_band_trips, readr::read_csv(prelim_band_trips_file, show_col_types = FALSE,
                                                       col_types = readr::cols(mmsi = "c", .default = readr::col_guess()))),
  tar_target(name = band_trips, build_bq_band_trips(prelim_band_trips, band_daily)),

  # Preliminary objects for the benchmark (pipeline 00 store, read-only; tracked as files) ----
  tar_target(
    name = prelim_object_files,
    if (offline) character(0) else file.path(prelim_store, "objects", c("q1_data", "hours_wcpfc", "vessels", "reopening_check", "hours_hi_pmnm")),
    format = if (offline) "rds" else "file"
  ),
  tar_target(name = prelim, if (length(prelim_object_files) == 0) NULL else
    stats::setNames(lapply(prelim_object_files, readRDS), basename(prelim_object_files))),

  # Facts quoted in the report, computed the same way for both analyses ----
  tar_target(name = facts_bq, compute_report_facts(q1_data, hours_wcpfc, vessels, reopening_check, hours_pm, band_trips)),
  tar_target(name = facts_prelim, if (is.null(prelim)) NULL else compute_report_facts(prelim$q1_data, prelim$hours_wcpfc, prelim$vessels,
                                                       prelim$reopening_check, prelim$hours_hi_pmnm, prelim_band_trips)),

  # Figures (same functions and file names as the preliminary slides) -> figures/preliminary_analysis/bq/ ----
  tar_target(fig00_title_map, fig_gg_title_map(grid_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide00_title_map.png"), hatch = TRUE), format = "file"),
  tar_target(fig01_band_month, fig_gg_band_month(q1_data, file.path(images_dir, "bq_slide01_band_month.png")), format = "file"),
  tar_target(fig02a_share_where, fig_gg_share_where(q1_data, reopening_check, hours_wcpfc, band_trips,
    file.path(images_dir, "bq_slide02a_share_where.png"), part = "top"), format = "file"),
  tar_target(fig02b_hours_by_area, fig_gg_share_where(q1_data, reopening_check, hours_wcpfc, band_trips,
    file.path(images_dir, "bq_slide02b_hours_by_area.png"), part = "area"), format = "file"),
  tar_target(fig03_where_map, fig_gg_where_map(grid_bins, red_cells, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide03_where_map.png")), format = "file"),
  # Report figure (section 1): all US fishing during the 2025 reopening dates, blue only
  tar_target(fig_reopening_map, fig_bq_reopening_map(grid_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(report_fig_dir, "q1.1_reopening_map.png")), format = "file"),
  tar_target(fig04_johnston, fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JO",
    file.path(images_dir, "bq_slide04_johnston.png"), red = red_cells, by_period = TRUE), format = "file"),
  tar_target(fig04b_johnston_daily, fig_bq_unit_daily(band_daily, band_trips, "PIHMNM-JO-expansion",
    band_daily_dates[1], band_daily_dates[2], file.path(images_dir, "bq_slide04b_johnston_daily.png")), format = "file"),
  tar_target(fig05_jarvis, fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JV",
    file.path(images_dir, "bq_slide05_jarvis.png"), red = red_cells, red_map = TRUE), format = "file"),
  tar_target(fig06a_hb_pk_maps, fig_gg_hb_pk_maps(grid_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide06a_howland_kingman_maps.png")), format = "file"),
  tar_target(fig06b_hb_pk_bars, fig_gg_hb_pk_bars(q1_data, file.path(images_dir, "bq_slide06b_howland_kingman_bars.png")), format = "file"),
  tar_target(fig07a_rose_map, fig_gg_rose_map(grid_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide07a_rose_atoll_map.png")), format = "file"),
  tar_target(fig07b_rose_plots, fig_gg_rose_plots(q1_data, file.path(images_dir, "bq_slide07b_rose_atoll_plots.png")), format = "file"),
  tar_target(fig08a_pmnm_map, fig_bq_pmnm_map(effort_grid_us, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide08a_papahanaumokuakea_map.png")), format = "file"),
  # Question 4: the Hawaiʻi longline fleet (the fishing on trips from and to Hawaiʻi ports) and
  # Papahānaumokuākea; the slide figures again in the document format (no titles), for report 1.3
  tar_target(name = ll_trip_ports, readr::read_csv(ll_trip_ports_us_csv, show_col_types = FALSE,
    col_types = readr::cols(ssvid = "c"))),
  tar_target(name = hawaii_fleet, build_hawaii_fleet(ll_trip_ports)),
  tar_target(name = pmnm_fleet, build_pmnm_fleet(
    readr::read_csv(hi_ll_trip_effort_us_csv, show_col_types = FALSE, col_types = readr::cols(ssvid = "c")), ll_trip_ports)),
  tar_target(fig_pmnm_band_doc, pc_fig(fig_bq_pmnm_band(hours_pm, effort_grid_us, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(report_fig_dir, "q4.1_pmnm_band.png")), width = 8.4), format = "file"),
  tar_target(fig08b_pmnm_bars, fig_gg_pmnm_bars(hours_pm, file.path(images_dir, "bq_slide08b_papahanaumokuakea_bars.png")), format = "file"),
  tar_target(fig09a_fleet_map, fig_gg_fleet(q1_data, gear_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide09a_fleet_map.png"), part = "map"), format = "file"),
  # Fleet effort trends: US vs non-US fishing hours per year in the US fishing grounds of each gear
  tar_target(fig09d_fleet_effort, fig_bq_fleet_effort(effort_grid_1deg_year_csv,
    file.path(pc_working_dir, "bq_fleet_effort.png")), format = "file"),
  tar_target(fig09b_fleet_vessels, fig_gg_fleet(q1_data, gear_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide09b_fleet_vessels.png"), part = "vessels"), format = "file"),

  # Vessels and trips inside the monuments, transits, buffers, foreign fleets (added for PIHC) ----
  tar_target(name = vessel_identity, read_vessel_identity_csv(vessel_identity_csv)),
  tar_target(name = transits_raw, read_transits_csv(transits_by_area_us_csv)),
  tar_target(name = transits, build_transits(transits_raw, vessel_identity)),
  # Ping-level tracks around the fishing inside the monuments while closed: every position of each vessel from 24 h
  # before to 24 h after its closed-area fishing on a trip, with the signed distance to the monument boundary
  tar_target(name = closed_fishing_windows, closed_fishing_windows_sql(monument_fishing, window_hours = 24)),
  tar_target(
    name = closed_fishing_pings_us_csv,
    {
      ais_messages_modified
      zones_modified
      download_bq_query_to_csv(
        sql = readr::read_file("sql/report_closed_fishing_pings_us.sql") |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset,
                     ais_messages_table = "pihcmnm_ais_messages", zones_table = "zones",
                     fishing_score_threshold = fishing_score_threshold,
                     reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                     pmnm_expansion_closed = pmnm_expansion_closed, window_hours = 24,
                     windows_sql = closed_fishing_windows$windows, dates_sql = closed_fishing_windows$dates),
        path = file.path(data_out_dir, "closed_fishing_pings_us.csv.gz"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_target(name = closed_fishing_pings, read_closed_fishing_pings_csv(closed_fishing_pings_us_csv)),
  tar_target(name = closed_fishing_distance, closed_fishing_distance_table(closed_fishing_pings)),
  tar_target(fig_closed_fishing_distance, fig_bq_closed_fishing_distance(closed_fishing_pings,
    file.path(pc_working_dir, "bq_closed_fishing_distance.png")), format = "file"),
  tar_target(fig_closed_fishing_speed, fig_bq_closed_fishing_speed(closed_fishing_pings,
    file.path(pc_working_dir, "bq_closed_fishing_speed.png")), format = "file"),
  tar_target(fig_closed_fishing_speed_map, fig_bq_closed_fishing_speed_map(closed_fishing_pings, areas_all, wcpfc_sf,
    high_seas_sf, land, file.path(pc_working_dir, "bq_closed_fishing_speed_map.png")), format = "file"),
  tar_target(name = monument_fishing, build_monument_fishing(read_monument_fishing_csv(monument_fishing_us_csv),
                                                             transits_raw, vessel_identity)),
  tar_target(name = unit_areas, report_unit_areas(areas_all)),
  tar_target(name = hours_units, dplyr::bind_rows(hours_wcpfc, hours_pm)),
  tar_target(name = transit_grid, readr::read_csv(transit_grid_us_csv, show_col_types = FALSE)),
  tar_target(name = gear_bins_foreign,
             readr::read_csv(effort_grid_foreign_csv, show_col_types = FALSE) |>
               dplyr::mutate(gear = gear_group(vessel_class)) |>
               dplyr::group_by(gear, lon = lon_bin, lat = lat_bin) |>
               dplyr::summarise(h = sum(fishing_hours), .groups = "drop")),
  # US fishing inside the monuments while closed (figures/public_comment/working/)
  tar_target(fig_closed_fishing_map, fig_bq_closed_fishing_overview(effort_grid_us, monument_fishing, areas_all, wcpfc_sf,
    high_seas_sf, land, file.path(pc_working_dir, "bq_closed_fishing_map.png")), format = "file"),
  tar_target(fig_closed_fishing_context_map, fig_bq_closed_fishing_overview(effort_grid_us, monument_fishing, areas_all,
    wcpfc_sf, high_seas_sf, land, file.path(pc_working_dir, "bq_closed_fishing_context_map.png"), context = TRUE),
    format = "file"),
  tar_target(fig_closed_fishing_transit_map, fig_bq_closed_fishing_map(effort_grid_us, monument_fishing, areas_all,
    wcpfc_sf, high_seas_sf, land, file.path(pc_working_dir, "bq_closed_fishing_transit_map.png"), transit = transit_grid,
    transit_continuous = TRUE, transit_log = FALSE),
    format = "file"),
  # Buffer-ring fishing intensity (outside the monuments only): all units pooled, and one panel per unit x gear
  # with enough fishing (figures/public_comment/working/)
  tar_target(fig_buffer_density_all, fig_bq_buffer_density_all(hours_units, unit_areas,
    file.path(pc_working_dir, "bq_buffer_density_all.png")), format = "file"),
  tar_target(fig_buffer_density_units, fig_bq_buffer_density_units(hours_units, unit_areas,
    file.path(pc_working_dir, "bq_buffer_density_units.png")), format = "file"),
  # Public comment document figures (figures/public_comment/, numbered as in the document): no titles, drawn at the
  # printed size (pc_fig(width): `width` in inches, text keeps its point size). Figures 4, 5 and 15: pipeline 03.
  tar_target(pc_fig02_johnston, pc_fig(fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JO",
    file.path(pc_dir, "fig02_johnston_band.png"), red = red_cells, by_period = TRUE, single_colour = TRUE), width = 8.4), format = "file"),
  tar_target(pc_fig03_johnston_daily, pc_fig(fig_bq_unit_daily(band_daily, band_trips, "PIHMNM-JO-expansion",
    band_daily_dates[1], band_daily_dates[2], file.path(pc_dir, "fig03_johnston_daily.png")), width = 8), format = "file"),
  # Report version of the public comment's Figure 4 with all seven monument units (report 1.4)
  tar_target(fig_buffer_all_report, pc_fig(fig_bq_buffer_density_all(hours_units, unit_areas,
    file.path(report_fig_dir, "q1.4_buffer_density_all.png")), width = 7), format = "file"),
  tar_target(pc_fig06_buffer_all, pc_fig(fig_bq_buffer_density_all(hours_units, unit_areas,
    file.path(pc_dir, "fig06_buffer_density_all.png"), sites = c("JO", "JV", "WK")), width = 7), format = "file"),
  tar_target(pc_fig07_buffer_units, pc_fig(fig_bq_buffer_density_units(hours_units, unit_areas,
    file.path(pc_dir, "fig07_buffer_density_units.png")), width = 7), format = "file"),
  tar_target(pc_fig08_closed, pc_fig(fig_bq_closed_fishing_overview(effort_grid_us, monument_fishing, areas_all, wcpfc_sf,
    high_seas_sf, land, file.path(pc_dir, "fig08_closed_fishing.png")), width = 7.5), format = "file"),
  tar_target(pc_fig09_closed_distance, pc_fig(fig_bq_closed_fishing_distance(closed_fishing_pings,
    file.path(pc_dir, "fig09_closed_fishing_distance.png")), width = 7), format = "file"),
  tar_target(pc_fig10_closed_transit, pc_fig(fig_bq_closed_fishing_map(effort_grid_us, monument_fishing, areas_all,
    wcpfc_sf, high_seas_sf, land, file.path(pc_dir, "fig10_closed_fishing_transit.png"), transit = transit_grid,
    transit_continuous = TRUE, transit_log = FALSE), width = 7), format = "file"),
  # Report version (appendix D): density curves instead of steps
  tar_target(fig_closed_speed_report, pc_fig(fig_bq_closed_fishing_speed(closed_fishing_pings,
    file.path(report_fig_dir, "q1.5_closed_fishing_speed.png"), density = TRUE), width = 7), format = "file"),
  tar_target(pc_fig11_closed_speed, pc_fig(fig_bq_closed_fishing_speed(closed_fishing_pings,
    file.path(pc_dir, "fig11_closed_fishing_speed.png")), width = 7), format = "file"),
  tar_target(pc_fig12_closed_speed_map, pc_fig(fig_bq_closed_fishing_speed_map(closed_fishing_pings, areas_all, wcpfc_sf,
    high_seas_sf, land, file.path(pc_dir, "fig12_closed_fishing_speed_map.png")), width = 7.5), format = "file"),
  tar_target(pc_fig13_fleet_vessels, pc_fig(fig_gg_fleet(q1_data, gear_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(pc_dir, "fig13_fleet_vessels.png"), part = "vessels"), width = 7), format = "file"),
  tar_target(pc_fig14_fleet_effort, pc_fig(fig_bq_fleet_effort(effort_grid_1deg_year_csv,
    file.path(pc_dir, "fig14_fleet_effort.png")), width = 7), format = "file"),
  # Appendix B: Jarvis in the format of the Johnston figure (one blue on the maps), bars kept by gear
  tar_target(app_fig_jarvis, pc_fig(fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JV",
    file.path(report_fig_dir, "q1.b3_jarvis_band.png"), single_colour = TRUE, gear_bars = TRUE), width = 8.4), format = "file"),
  tar_target(pc_fig01_jarvis, pc_fig(fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JV",
    file.path(pc_dir, "fig01_jarvis_band.png"), red = red_cells, red_map = TRUE), width = 8.4), format = "file"),
  # Overview section (report 1.1): US fishing by fleet with the monuments, and per unit the hours and vessels per cell
  tar_target(fig_where_fleet_map, fig_bq_where_fleet_map(gear_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(report_fig_dir, "q1.0_where_fleet_map.png")), format = "file"),
  tar_target(name = vessel_grid, readr::read_csv(vessel_grid_us_csv, show_col_types = FALSE)),
  tar_target(name = transits_by_zone, readr::read_csv(transits_by_zone_us_csv, col_types = readr::cols(ssvid = "c"))),
  tar_target(name = zone_summary, build_zone_summary(effort_by_area_us, transits, transits_by_zone)),
  tar_target(name = nz_ll_vessels, readr::read_csv(nz_ll_vessels_us_csv, col_types = readr::cols(ssvid = "c", month = "D"))),
  tar_target(fig_nz_longline, fig_bq_nz_longline(effort_grid_us, nz_ll_vessels, q1_data$fleet_year, areas_all, wcpfc_sf,
    high_seas_sf, land, file.path(report_fig_dir, "q1.0_nz_longline.png")), format = "file"),
  tar_target(fig_units_hv, fig_bq_units_hours_vessels(grid_bins, vessel_grid, transit_grid, areas_all, wcpfc_sf, high_seas_sf, land,
    c("JO", "JV", "WK", "HB", "PK", "RA", "PM"), file.path(report_fig_dir, "q1.0_units_hours_vessels.png")), format = "file"),
  tar_target(fig09c_fleet_foreign_map, fig_bq_fleet_map(gear_bins_foreign, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide09c_fleet_foreign_map.png"),
    title = "Where non-US fleets fish, Jan 2015 - Sep 2026",
    subtitle = "Non-US vessels, apparent fishing hours per 0.1° cell, WCPFC Convention Area"),
    format = "file"),

  # Tables for the report ----
  tar_target(name = unit_tables, build_unit_tables(monument_fishing, transits, unit_areas)),
  tar_target(name = monument_fishing_table, report_fishing_table_all(monument_fishing, unit_areas)),
  tar_target(name = benchmark_table, if (is.null(facts_prelim)) NULL else facts_table(facts_prelim, facts_bq, report_fact_labels())),
  tar_target(name = coverage_table, report_coverage_table(effort_by_area_us)),
  tar_target(name = areas_table, report_areas_table(areas_all)),

  # Report: Quarto book (report/, as the bwbs report) -> docs/bq_gfw_analysis/ ----
  # The chapters load the targets above with tar_load() (store from _targets.yaml), so tar_quarto()
  # re-renders when any of them changes. The shared chapter helpers and report functions are tracked as
  # extra files (tar_quarto() only tracks the .qmd sources and _quarto.yml).
  tar_quarto(
    name = report,
    path = "report",
    extra_files = c("report/_common.R", "r/functions_report.R"),
    quiet = FALSE
  )
)
