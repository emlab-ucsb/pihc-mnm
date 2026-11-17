# Pipeline 00: test the effort analysis with the free GFW API (gfwr), no BigQuery cost.
#
# Run (from repo root, on sequoia), after installing gfwr and adding GFW_TOKEN to ~/.Renviron:
#   source ~/opt/R/4.6.1/env.sh && export TMPDIR=$HOME/scratch/tmp
#   Rscript -e 'targets::tar_make(script = "_targets_00_gfwr_test.R")'
#
# Periods: calendar years 2015-2026 (to the end of the data) + the reopening window (Apr 25 - Aug 8)
# in every year, so the 2025 window can be compared with the same dates in other years (and 2026
# shows what happened afterwards).
#
# Two pulls (see r/functions_gfwr.R; since 2026-11-03 GFW no longer serves vessel-level grids):
#   A. Gridded hours: gfwr::gfw_ais_fishing_hours(group_by = "FLAGANDGEARTYPE") per tile x period
#      (HIGH 0.01 deg tiles over the detailed areas, LOW 0.1 deg tiles over WCPFC), each cell joined by
#      its centre to every area of data/boundaries/zones.gpkg it falls in -> hours by area/flag/gear.
#   B. Vessel reports: direct 4Wings report call per area x period with spatial-aggregation=true and
#      group-by=VESSEL_ID -> one row per vessel per area (counts, vessel lists, entry/exit dates).
# Areas overlap across layers (never within one): only add up areas of the same layer.
#
# Light Q1 run (kickoff slides, "Q1. Effort in and around the monuments"): US-flagged longline and
# purse seine only (filtered server-side by GFW), and only the Q1 areas: PIHMNM and RAMNM (core,
# expansion, 10/25/50 km rings), the US EEZs except Hawaii, the American Samoa sectors, and the high
# seas / other EEZs regions. Papahanaumokuakea and the Hawaii EEZ (Q4) are left out.
# Every request is one dynamic branch, cached in Nextcloud (data/gfwr_cache/) so a failed run resumes.
# Outputs: CSVs in Nextcloud data/gfwr_test/, including the reopening check vs the NOAA PIFSC report
# (7 Hawaii longliners at Johnston, no purse seiners, Apr 25 - Aug 8 2025).

# Setup ----
library(targets)
library(tarchetypes)

tar_source(c("r/functions.R", "r/functions_gfwr.R"))

project_directory <- file.path(
  get_data_directory_base(),
  "projects/current-projects/pihc-mnm"
)

tar_config_set(
  project = "00_gfwr_test",
  script = "_targets_00_gfwr_test.R",
  store = file.path(project_directory, "data/_targets/00_gfwr_test")
)

tar_option_set(
  packages = c("dplyr", "sf", "gfwr", "janitor", "readr", "httr2"),
  format = "rds"
)

gfwr_cache_dir <- file.path(project_directory, "data/gfwr_cache/q1_us_ll_ps")
gfwr_output_dir <- file.path(project_directory, "data/gfwr_test")

list(
  # Parameters ----
  tar_target(name = years, 2015:2026),
  tar_target(name = data_end, "2026-09-30"),
  # 2025 reopening window: NMFS letter (Apr 25) to court order (Aug 8), applied to every year
  tar_target(name = window_md, c(start = "04-25", end = "08-08")),
  # Tile sizes (degrees). The fleet filter keeps responses small, so tiles can be large
  tar_target(name = tile_size_high, 20), # 0.01 deg cells
  tar_target(name = tile_size_low, 60), # 0.1 deg cells
  # Vessel-level reports only for these layers (ring hours come from the grid pull)
  tar_target(name = vessel_layers, c("monument", "eez", "as_sector", "region")),
  # Q1 fleet: US-flagged longliners and purse seiners (GFW filter syntax; applied server-side)
  tar_target(
    name = fleet_filter,
    paste(
      "flag IN ('USA') AND geartype IN",
      "('drifting_longlines', 'set_longlines', 'tuna_purse_seines', 'purse_seines', 'other_purse_seines')"
    )
  ),

  # Analysis areas (built by _targets_01_data_pull.R -> data/boundaries/zones.gpkg) ----
  tar_target(name = zones_file, "data/boundaries/zones.gpkg", format = "file"),
  tar_target(name = areas_all, sf::st_read(zones_file, quiet = TRUE)),
  tar_target(name = areas, select_q1_areas(areas_all)),

  # Requests ----
  tar_target(name = periods, make_periods(years, data_end, window_md[["start"]], window_md[["end"]])),
  tar_target(
    name = tiles_high,
    make_tiles(areas[areas$gfwr_resolution == "HIGH", ], tile_size_high)
  ),
  tar_target(
    name = tiles_low,
    make_tiles(areas, tile_size_low) # whole WCPFC area
  ),
  tar_target(name = requests_high, make_requests(tiles_high, periods, "HIGH")),
  tar_target(name = requests_low, make_requests(tiles_low, periods, "LOW")),

  tar_target(name = requests_vessels, make_vessel_requests(areas[areas$layer %in% vessel_layers, ], periods)),

  # A. Gridded hours: pull (one branch per request; cached in Nextcloud) ----
  tar_target(
    name = pull_high,
    pull_gfwr_request(requests_high, gfwr_cache_dir, fleet_filter),
    pattern = map(requests_high),
    format = "file"
  ),
  tar_target(
    name = pull_low,
    pull_gfwr_request(requests_low, gfwr_cache_dir, fleet_filter),
    pattern = map(requests_low),
    format = "file"
  ),

  # A. Join cells to areas ----
  tar_target(
    name = effort_high,
    assign_cells_to_areas(pull_high, requests_high, areas),
    pattern = map(pull_high, requests_high)
  ),
  tar_target(
    name = effort_low,
    assign_cells_to_areas(pull_low, requests_low, areas),
    pattern = map(pull_low, requests_low)
  ),
  tar_target(name = effort, dplyr::bind_rows(effort_high, effort_low)),

  # B. Vessel reports per area x period (one branch per request; cached in Nextcloud) ----
  tar_target(
    name = pull_vessels,
    pull_vessel_report(requests_vessels, areas, gfwr_cache_dir, fleet_filter),
    pattern = map(requests_vessels),
    format = "file"
  ),
  tar_target(name = vessels, dplyr::bind_rows(lapply(pull_vessels, readRDS))),

  # Summaries ----
  tar_target(name = hours_by_area, summarise_hours_by_area(effort)),
  tar_target(name = vessels_by_area, summarise_vessels_by_area(vessels)),
  tar_target(name = reopening_check, summarise_reopening(hours_by_area, vessels_by_area)),

  tar_target(
    name = hours_by_area_csv,
    write_csv_file(hours_by_area, file.path(gfwr_output_dir, "hours_by_area.csv")),
    format = "file"
  ),
  tar_target(
    name = vessels_by_area_csv,
    write_csv_file(vessels_by_area, file.path(gfwr_output_dir, "vessels_by_area.csv")),
    format = "file"
  ),
  tar_target(
    name = vessel_list_csv,
    write_csv_file(vessels, file.path(gfwr_output_dir, "vessels_by_area_period.csv")),
    format = "file"
  ),
  tar_target(
    name = reopening_check_csv,
    write_csv_file(reopening_check, file.path(gfwr_output_dir, "reopening_check.csv")),
    format = "file"
  )
)
