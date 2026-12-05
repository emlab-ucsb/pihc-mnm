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

data_out_dir <- "data/bq_gfw_public_comment" # downloaded CSVs (gitignored until final)
figures_dir <- "figures/public_comment/working" # working figure PNGs, with titles (gitignored until final)
pc_dir <- "figures/public_comment" # figures of the public comment document (gitignored until final)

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
  tar_target(name = effort_grid_modified, bq_table_modified(bq_project, bq_dataset, "pihcmnm_effort_grid"),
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
  # Drifting longline fishing hours per 1 degree cell x month x flag group (US / foreign / unknown), WCPFC
  tar_file_read(
    name = ll_grid_csv,
    command = "sql/public_comment_ll_grid.sql",
    read = {
      effort_grid_modified
      download_bq_query_to_csv(
        sql = readr::read_file(!!.x) |>
          glue::glue(bq_project = bq_project, bq_dataset = bq_dataset, effort_grid_table = "pihcmnm_effort_grid"),
        path = file.path(data_out_dir, "ll_grid_1deg_month.csv.gz"),
        billing_project = billing_project
      )
    },
    format = "file"
  ),
  tar_target(name = ll_grid_raw, read_ll_grid_csv(ll_grid_csv)),

  # Johnston: reopening trips vs the rest of the Hawaii longline fleet ----
  # Trips used, comparison groups and well-measured trips: prepare_hi_ll_trips() (r/functions_public_comment.R)
  tar_target(name = hi_ll_trips, prepare_hi_ll_trips(hi_ll_trips_raw, reopening_dates)),
  # Vessel names of the trips with fishing inside the monuments (pipeline 02 download)
  tar_target(name = monument_fishing_us_csv, "data/bq_gfw_analysis/monument_fishing_us.csv", format = "file"),
  tar_target(name = trip_vessel_names, read_trip_vessel_names(monument_fishing_us_csv)),

  # Supplementary vessel and trip lists (reopening; fishing inside the monuments while closed) ----
  # Trips of the monument fishing table, their fishing inside vs outside the area, conservative hours (below the
  # transit speed of the gear, as in the closed-area speed figures) and AIS coverage (trips table)
  tar_target(name = vessel_identity_csv, "data/bq_gfw_analysis/vessel_identity.csv", format = "file"),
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
             write_supplementary_trip_lists(monument_fishing_trip_list, file.path(data_out_dir, "supplementary")),
             format = "file"),
  tar_target(
    name = fig_johnston_trips_boxplots,
    fig_pc_johnston_trips_boxplots(hi_ll_trips, reopening_dates, file.path(figures_dir, "bq_pc_johnston_trips_boxplots.png")),
    format = "file"
  ),
  tar_target(
    name = fig_johnston_trips_boxplots_waves_same_vessels,
    fig_pc_johnston_trips_boxplots_waves(hi_ll_trips, reopening_dates,
                                         file.path(figures_dir, "bq_pc_johnston_trips_boxplots_waves_same_vessels.png"),
                                         reopening_vessels_only = TRUE, add_outside_window = TRUE),
    format = "file"
  ),
  tar_target(
    name = fig_hi_ll_trips_by_year,
    fig_pc_hi_ll_trips_by_year(hi_ll_trips, file.path(figures_dir, "bq_pc_hi_ll_trips_by_year.png")),
    format = "file"
  ),
  tar_target(
    name = fig_johnston_trips_where,
    fig_pc_johnston_trips_where(hi_ll_trips, trip_vessel_names, file.path(figures_dir, "bq_pc_johnston_trips_where.png")),
    format = "file"
  ),

  # Longline grounds: US vs non-US longliners over time (draft figures) ----
  # Comparison area and figures: r/functions_public_comment.R (pc_box: 160E - 150W, 25S - 45N)
  tar_target(name = ll_grid, prepare_ll_grid(ll_grid_raw)),
  tar_target(name = land, load_land()),
  tar_target(name = eez_file, "data/boundaries/eez.gpkg", format = "file"),
  tar_target(name = zones_file, "data/boundaries/zones_bq.gpkg", format = "file"),
  tar_target(name = wcpfc_file, "data/boundaries/wcpfc.gpkg", format = "file"),
  tar_target(name = map_layers, pc_map_layers(land, eez_file, zones_file, wcpfc_file)),
  tar_target(name = fig_ll_hovmoller, fig_pc_ll_hovmoller(ll_grid, file.path(figures_dir, "bq_pc_ll_grounds_lat_lon_year.png")),
             format = "file"),
  tar_target(name = fig_ll_period_maps, fig_pc_ll_period_maps(ll_grid, map_layers, file.path(figures_dir, "bq_pc_ll_grounds_period_maps.png")),
             format = "file"),
  # Change maps (longline, purse seine) from the pipeline 02 yearly 1 degree grid (all flags, whole WCPFC): same cells
  # as the fleet effort figure of the report
  tar_target(name = grid_1deg_year_csv, "data/bq_gfw_analysis/effort_grid_1deg_year_fleets.csv.gz", format = "file"),
  tar_target(name = fig_ps_change_map, fig_pc_gear_change_map(grid_1deg_year_csv, map_layers,
    file.path(figures_dir, "bq_pc_ps_grounds_change_map.png"), gear = "purse_seine",
    ext = list(lon = c(136, -141), lat = c(-17, 13)), width = 13, height = 5.6), format = "file"),
  tar_target(name = fig_change_maps, fig_pc_change_maps(grid_1deg_year_csv, map_layers,
    file.path(figures_dir, "bq_pc_grounds_change_maps.png")), format = "file"),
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
    ps_row = 1.15, h_pc = 0), width = 6.3), format = "file"),
  # from the WCPFC-wide yearly grid (not the box-cropped ll_grid), so it shows the same cells as the fleet effort figure
  tar_target(name = fig_ll_change_map, fig_pc_gear_change_map(grid_1deg_year_csv, map_layers,
    file.path(figures_dir, "bq_pc_ll_grounds_change_map.png"), gear = "longline",
    ext = list(lon = c(160, -150), lat = c(-25, 45)), width = 12, height = 9), format = "file"),
  tar_target(name = fig_ll_overlap, fig_pc_ll_overlap(ll_grid, file.path(figures_dir, "bq_pc_ll_grounds_overlap.png")),
             format = "file"),
  tar_target(name = fig_ll_centroids, fig_pc_ll_centroids(ll_grid, map_layers, file.path(figures_dir, "bq_pc_ll_grounds_centroids.png")),
             format = "file")
)
