# Pipeline 03: analyses for the public comment, from the BigQuery tables built by pipeline 01.
#
# Run (from repo root, on sequoia), after pipeline 01 has built the BigQuery tables:
#   source ~/opt/R/4.6.1/env.sh && export TMPDIR=$HOME/scratch/tmp
#   Rscript -e 'targets::tar_make(script = "_targets_03_public_comment.R", store = "<proj_dir>/data/_targets/03_public_comment")'
#
# 1. Downloads (small queries on the pipeline 01 tables) -> CSV in data/bq_gfw_public_comment/. They re-run
#    when pipeline 01 rebuilds a table (last-modified times, free metadata checked on every run).
# 2. Figures -> figures/public_comment/working/ (with titles, bq_ prefix: BigQuery data), and the figures of the
#    public comment document -> figures/public_comment/ (no titles, sized for the page, see pc_fig()).
#
# Johnston: the 2025 reopening trips of the Hawaii longline fleet that fished in the Johnston 50-200 nm band,
# compared with the fleet's other trips (Honolulu to Honolulu): duration, distance, fishing, where they fished.
# Nothing here changes pipelines 00-02.

# Setup ----
library(targets)
library(tarchetypes)

tar_source(c("r/functions.R", "r/functions_figures_q1.R", "r/functions_figures_gg.R", "r/functions_report.R",
             "r/functions_public_comment.R"))

project_directory <- file.path(
  get_data_directory_base(),
  "projects/current-projects/pihc-mnm"
)

tar_config_set(
  project = "03_public_comment",
  script = "_targets_03_public_comment.R",
  store = file.path(project_directory, "data/_targets/03_public_comment")
)

tar_option_set(
  packages = c("dplyr", "tidyr", "readr", "bigrquery", "ggplot2", "patchwork", "sf"),
  format = "rds"
)

options(scipen = 20) # helps with BigQuery downloads

bq_project <- "emlab-gcp"
billing_project <- "emlab-gcp"
bq_dataset <- "pihc_mnm"

# Data version (PIHC_DATA_VERSION), as in _targets_02_report.R: unset = current files and folders; "base" = current
# downloads, outputs in figures/v2base/ and data/v2base/; "v2" = the v2 pipeline's files, outputs in figures/v2/ and data/v2/
data_version <- Sys.getenv("PIHC_DATA_VERSION")
out_root <- switch(data_version, v2 = "figures/v2", base = "figures/v2base", "figures")
data_out_dir <- if (data_version == "v2") "data/v2/compat_pc" else "data/bq_gfw_public_comment" # downloaded CSVs (gitignored until final)
analysis_dir <- if (data_version == "v2") "data/v2/compat" else "data/bq_gfw_analysis" # pipeline 02 downloads read here
supp_out_dir <- switch(data_version, v2 = "data/v2/out_pc", base = "data/v2base/out_pc", data_out_dir) # supplementary lists
pc_dir <- file.path(out_root, "public_comment") # figures of the public comment document (gitignored until final)

list(
  # Parameters ----
  # 2025 PIHMNM reopening (NMFS letter to court order), Honolulu dates
  tar_target(name = reopening_dates, c("2025-04-25", "2025-08-08")),
  # As in pipeline 02: fishing positions (GFW nnet_score) and the closure of the Papahanaumokuakea 2016 expansion
  tar_target(name = fishing_score_threshold, 0.5),
  tar_target(name = pmnm_expansion_closed, "2016-08-26"),

  # BigQuery tables built by pipeline 01: last-modified times (free metadata, checked on every run) ----
  tar_target(name = trips_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_trips"),
             cue = tar_cue(mode = "always")),
  tar_target(name = trip_effort_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_trip_effort_by_area"),
             cue = tar_cue(mode = "always")),
  tar_target(name = ais_messages_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_ais_messages"),
             cue = tar_cue(mode = "always")),
  tar_target(name = zones_modified, bq_table_modified(bq_project, bq_dataset, "zones"),
             cue = tar_cue(mode = "always")),

  # Downloads -> data/bq_gfw_public_comment/ ----
  # Hawaii longline trips: US drifting longliners, Honolulu to Honolulu, one row per trip with duration,
  # distance, coverage and fishing hours by area (Johnston band open / closed, buffers, Hawaii EEZ, ...)
  tar_file_read(
    name = hi_ll_trips_csv,
    command = "sql/public_comment_hi_ll_trips.sql",
    read = {
      trips_modified
      trip_effort_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, trips_table = "pihcmnm_trips",
                     trip_effort_table = "pihcmnm_trip_effort_by_area"),
        path = file.path(data_out_dir, "hi_ll_trips.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_target(name = hi_ll_trips_raw, read_hi_ll_trips_csv(hi_ll_trips_csv)),

  # Johnston: reopening trips vs the rest of the Hawaii longline fleet ----
  # Trips used, comparison groups and well-measured trips: prepare_hi_ll_trips() (r/functions_public_comment.R)
  tar_target(name = hi_ll_trips, prepare_hi_ll_trips(hi_ll_trips_raw, reopening_dates)),
  # Trips with fishing inside the monuments (pipeline 02 download)
  tar_target(name = monument_fishing_us_csv, file.path(analysis_dir, "monument_fishing_us.csv"), format = "file"),

  # Supplementary vessel and trip lists (reopening; fishing inside the monuments while closed) ----
  # Trips of the monument fishing table, their fishing inside vs outside the area, conservative hours (below the
  # transit speed of the gear, as in the closed-area speed figures) and AIS coverage (trips table)
  tar_target(name = vessel_identity_csv, file.path(analysis_dir, "vessel_identity.csv"), format = "file"),
  tar_target(name = vessel_identity, read_vessel_identity_csv(vessel_identity_csv)),
  tar_target(name = monument_fishing_raw, read_monument_fishing_csv(monument_fishing_us_csv)),
  tar_target(name = monument_trips, monument_trips_sql(monument_fishing_raw)),
  tar_file_read(
    name = monument_fishing_trips_csv,
    command = "sql/public_comment_monument_fishing_trips.sql",
    read = {
      ais_messages_modified
      zones_modified
      trips_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, ais_messages_table = "pihcmnm_ais_messages",
                     zones_table = "zones", trips_table = "pihcmnm_trips",
                     fishing_score_threshold = fishing_score_threshold,
                     reopening_start = reopening_dates[1], reopening_end = reopening_dates[2],
                     pmnm_expansion_closed = pmnm_expansion_closed, max_gap_hours = 12,
                     cut_longline_knots = 5.5, cut_purse_seine_knots = 5,
                     trips_sql = monument_trips$trips, dates_sql = monument_trips$dates),
        path = file.path(data_out_dir, "monument_fishing_trips.csv"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_target(name = monument_fishing_trip_list,
             build_monument_fishing_trip_list(monument_fishing_raw,
                                              read_monument_fishing_trips_csv(monument_fishing_trips_csv),
                                              vessel_identity)),
  tar_target(name = supplementary_trip_lists,
             write_supplementary_trip_lists(monument_fishing_trip_list, file.path(supp_out_dir, "supplementary")),
             format = "file"),

  # Map layers and the fleet trend maps ----
  tar_target(name = land, load_land()),
  tar_target(name = eez_file, "data/boundaries/eez.gpkg", format = "file"),
  tar_target(name = zones_file, "data/boundaries/zones_bq.gpkg", format = "file"),
  tar_target(name = wcpfc_file, "data/boundaries/wcpfc.gpkg", format = "file"),
  tar_target(name = map_layers, pc_map_layers(land, eez_file, zones_file, wcpfc_file)),
  # Change maps (longline, purse seine) from the pipeline 02 yearly 1 degree grid (all flags, whole WCPFC): same cells
  # as the fleet effort figure of the report
  tar_target(name = grid_1deg_year_csv, file.path(analysis_dir, "effort_grid_1deg_year_fleets.csv.gz"), format = "file"),
  # Public comment document figures made here (figures/public_comment/, numbered as in the document; the others come
  # from pipeline 02): no titles, drawn at the printed size (pc_fig(width), width in inches)
  tar_target(name = pc_fig04_trips, pc_fig(fig_pc_johnston_trips_boxplots(hi_ll_trips, reopening_dates,
    file.path(pc_dir, "fig04_reopening_trips.png"), reopening_vessels_only = TRUE), width = 9), format = "file"),
  # Where each fleet fished in the two periods and the change, one gear per figure (before the change maps): longline
  # rows = fleet (tall frame), purse seine rows = period (wide frame); same frames as fig15
  tar_target(name = pc_fig15a_ll_period_maps, pc_fig(fig_pc_fleet_period_maps(grid_1deg_year_csv, map_layers,
    file.path(pc_dir, "fig15a_longline_period_maps.png"), gear = "longline", rows = "fleet",
    ext = list(lon = c(159.5, -141), lat = c(-25, 45)), height = 5.6), width = 7), format = "file"),
  tar_target(name = pc_fig15b_ps_period_maps, pc_fig(fig_pc_fleet_period_maps(grid_1deg_year_csv, map_layers,
    file.path(pc_dir, "fig15b_purse_seine_period_maps.png"), gear = "purse_seine", rows = "period",
    ext = list(lon = c(136, -141), lat = c(-17, 13)), height = 4.9), width = 7), format = "file"),
  tar_target(name = pc_fig15_change_maps, pc_fig(fig_pc_change_maps(grid_1deg_year_csv, map_layers,
    file.path(pc_dir, "fig15_grounds_change_maps.png"),
    ext_ll = list(lon = c(170, -141), lat = c(-25, 45)), ext_ps = list(lon = c(136, -141), lat = c(-25, 12)),
    ps_row = 1.15, h_pc = 0), width = 6.3), format = "file")
)
