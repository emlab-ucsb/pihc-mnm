# Pipeline 03: analyses for the public comment, from the downloads of pipeline 01 (data/bq/).
#
# Run (from repo root, on sequoia), after pipeline 01 has written its downloads:
#   source ~/opt/R/4.6.1/env.sh && export TMPDIR=$HOME/scratch/tmp
#   Rscript -e 'targets::tar_make(script = "_targets_03_public_comment.R", store = "<proj_dir>/data/_targets/03_public_comment")'
#
# 1. Inputs: the CSVs of pipeline 01 in data/bq/ (tracked as files; no BigQuery here). The Hawaiʻi longline trips are
#    cut from the trip downloads in R (r/functions_derived.R) -> data/derived/.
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
             "r/functions_public_comment.R", "r/functions_derived.R"))

# Project folder: PIHC_PROJ_DIR when set (a local folder; build with an explicit store), otherwise Nextcloud
project_directory <- Sys.getenv("PIHC_PROJ_DIR", file.path(get_data_directory_base(), "projects/current-projects/pihc-mnm"))
if (!nzchar(Sys.getenv("PIHC_PROJ_DIR"))) {
  tar_config_set(
    project = "03_public_comment",
    script = "_targets_03_public_comment.R",
    store = file.path(project_directory, "data/_targets/03_public_comment")
  )
}

tar_option_set(
  packages = c("dplyr", "tidyr", "readr", "ggplot2", "patchwork", "sf"),
  format = "rds"
)

options(scipen = 20) # no scientific notation (numbers in the figure labels and tables)

data_dir <- "data/bq" # downloads of pipeline 01
derived_dir <- "data/derived" # files cut from them in R
supp_out_dir <- "data/bq_gfw_public_comment" # supplementary lists (copied into the report by its appendices)
pc_dir <- "figures/public_comment" # figures of the public comment document (gitignored until final)

list(
  # Parameters ----
  # 2025 PIHMNM reopening (NMFS letter to court order), Honolulu dates
  tar_target(name = reopening_dates, c("2025-04-25", "2025-08-08")),

  # Downloads of pipeline 01 (data/bq/, tracked as files) ----
  tar_target(name = trips_csv, file.path(data_dir, "trips.csv.gz"), format = "file"),
  tar_target(name = trip_effort_csv, file.path(data_dir, "trip_effort_by_area.csv.gz"), format = "file"),
  tar_target(name = monument_fishing_us_csv, file.path(data_dir, "monument_fishing_us.csv"), format = "file"),
  tar_target(name = transits_by_area_us_csv, file.path(data_dir, "transits_by_area_us.csv"), format = "file"),
  tar_target(name = vessel_identity_csv, file.path(data_dir, "vessel_identity.csv"), format = "file"),
  # Trips of the monument fishing table, their fishing inside vs outside the area, conservative hours (below the
  # transit speed of the gear, as in the closed-area speed figures) and AIS coverage (trips table)
  tar_target(name = monument_fishing_trips_csv, file.path(data_dir, "monument_fishing_trips.csv"), format = "file"),
  # Yearly 1 degree grid (all flags, whole WCPFC), for the change maps: same cells as the fleet effort figure of the report
  tar_target(name = grid_1deg_year_csv, file.path(data_dir, "effort_grid_1deg_year_fleets.csv.gz"), format = "file"),

  # Hawaii longline trips: US drifting longliners, Honolulu to Honolulu, one row per trip with duration, distance,
  # coverage and fishing hours by area (Johnston band open / closed, buffers, Hawaii EEZ, ...)
  tar_target(name = hi_ll_trips_csv,
             write_csv_path(pc_hi_ll_trips(read_csv_text(trips_csv), read_csv_text(trip_effort_csv)),
                          file.path(derived_dir, "hi_ll_trips.csv")),
             format = "file"),
  tar_target(name = hi_ll_trips_raw, read_hi_ll_trips_csv(hi_ll_trips_csv)),

  # Johnston: reopening trips vs the rest of the Hawaii longline fleet ----
  # Trips used, comparison groups and well-measured trips: prepare_hi_ll_trips() (r/functions_public_comment.R)
  tar_target(name = hi_ll_trips, prepare_hi_ll_trips(hi_ll_trips_raw, reopening_dates)),

  # Supplementary vessel and trip lists (reopening; fishing inside the monuments while closed) ----
  tar_target(name = vessel_identity, read_vessel_identity_for(vessel_identity_csv,
                                                              csv_ssvids(c(monument_fishing_us_csv, transits_by_area_us_csv)))),
  tar_target(name = monument_fishing_raw, read_monument_fishing_csv(monument_fishing_us_csv)),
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
  # Public comment document figures made here (figures/public_comment/, numbered as in the document; the others come
  # from pipeline 02): no titles, drawn at the printed size (pc_fig(width), width in inches)
  tar_target(name = pc_fig04_trips, pc_fig(fig_pc_johnston_trips_boxplots(hi_ll_trips, reopening_dates,
    file.path(pc_dir, "fig04_reopening_trips.png"), reopening_vessels_only = TRUE), width = 9), format = "file"),
  # Report version (report Figure 2.6): drifting longline colours of Figure 2.1 instead of the reds
  tar_target(name = fig_reopening_trips_report, pc_fig(fig_pc_johnston_trips_boxplots(hi_ll_trips, reopening_dates,
    file.path("figures/report", "fig_1.6_reopening_trips.png"), reopening_vessels_only = TRUE,
    cols = c(gg_col$ll, gg_ll_ramp[6], gg_ll_ramp[3])), width = 9), format = "file"),
  # Where each fleet fished in the two periods and the change, one gear per figure (before the change maps): longline
  # rows = fleet (tall frame), purse seine rows = period (wide frame); same frames as fig15
  tar_target(name = pc_fig15a_ll_period_maps, pc_fig(fig_pc_fleet_period_maps(grid_1deg_year_csv, map_layers,
    file.path(pc_dir, "fig15a_longline_period_maps.png"), gear = "longline", rows = "fleet",
    ext = list(lon = c(159.5, -141), lat = c(-25, 45)), height = 5.6), width = 7), format = "file"),
  # Report version (report Figure 5.3): laid out as the purse seine figure (columns US / non-US, rows 2016-2020 /
  # 2021-2025 / change), frame cut north of the Hawaii grounds and south of American Samoa so it is less tall
  tar_target(name = fig_ll_period_maps_report, pc_fig(fig_pc_fleet_period_maps(grid_1deg_year_csv, map_layers,
    file.path("figures/report", "fig_5.3_longline_period_maps.png"), gear = "longline", rows = "period",
    ext = list(lon = c(159.5, -141), lat = c(-20, 38)), height = 9), width = 7), format = "file"),
  tar_target(name = pc_fig15b_ps_period_maps, pc_fig(fig_pc_fleet_period_maps(grid_1deg_year_csv, map_layers,
    file.path(pc_dir, "fig15b_purse_seine_period_maps.png"), gear = "purse_seine", rows = "period",
    ext = list(lon = c(136, -141), lat = c(-17, 13)), height = 4.9), width = 7), format = "file"),
  tar_target(name = pc_fig15_change_maps, pc_fig(fig_pc_change_maps(grid_1deg_year_csv, map_layers,
    file.path(pc_dir, "fig15_grounds_change_maps.png"),
    ext_ll = list(lon = c(170, -141), lat = c(-25, 45)), ext_ps = list(lon = c(136, -141), lat = c(-25, 12)),
    ps_row = 1.15, h_pc = 0), width = 6.3), format = "file")
)
