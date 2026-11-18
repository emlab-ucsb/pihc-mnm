# Pipeline 00: test the effort analysis with the free GFW API (gfwr), no BigQuery cost.
#
# Run (from repo root, on sequoia), after installing gfwr and adding GFW_TOKEN to ~/.Renviron:
#   source ~/opt/R/4.6.1/env.sh && export TMPDIR=$HOME/scratch/tmp
#   Rscript -e 'targets::tar_make(script = "_targets_00_gfwr_test.R")'
#
# Q1 run (kickoff slides, "Q1. Effort in and around the monuments"): US-flagged drifting longline and
# tuna purse seine fishing (filtered server-side by GFW; set longlines are excluded, since in this area
# they are the Alaska groundfish fleet), in the Q1 areas: PIHMNM and RAMNM (core, expansion, 10/25/50 km
# rings), the US EEZs except Hawaii, the American Samoa sectors, and the high seas / other EEZs of the
# WCPFC area. Papahanaumokuakea (Q4) is left out of the area summaries. The Hawaii EEZ is entirely inside the
# WCPFC area: it is part of the denominators (all US effort in the WCPFC area) through its vessel lists (pull B)
# and its hours (read from the cached cells, target hours_hi_pmnm), but not of the area summaries.
#
# Everything at the highest resolution (0.01 deg). Periods: each calendar year 2015-2026 pulled monthly
# (yearly totals = sum of months), plus the exact 2025 reopening window (Apr 25 - Aug 8) as one block.
# Two pulls (see r/functions_gfwr.R; since 2026-11-03 GFW no longer serves vessel-level grids):
#   A. Gridded hours: gfwr::gfw_ais_fishing_hours(group_by = "FLAGANDGEARTYPE") per 20 deg tile x period,
#      each 0.01 deg cell joined by its centre to every area of data/boundaries/zones.gpkg it falls in.
#   B. Vessel reports: 4Wings report per area x period with spatial-aggregation=true and
#      group-by=VESSEL_ID (monthly) -> vessels per area and month.
# Every request is one dynamic branch, cached in Nextcloud so a failed run resumes.
# Areas overlap across layers (never within one): only add up areas of the same layer.

# Setup ----
library(targets)
library(tarchetypes)

tar_source(c("r/functions.R", "r/functions_gfwr.R", "r/functions_figures_q1.R", "r/functions_figures_gg.R"))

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
  packages = c("dplyr", "sf", "gfwr", "janitor", "readr", "httr2", "rnaturalearth"),
  format = "rds"
)

gfwr_cache_dir <- file.path(project_directory, "data/gfwr_cache/q1_us_dll_tps_highres")
gfwr_output_dir <- "data/gfwr_test" # small summary CSVs, versioned in the repo (raw pulls stay in Nextcloud)
images_dir <- "images" # figure PNGs, versioned in the repo

list(
  # Parameters ----
  tar_target(name = years, 2015:2026),
  tar_target(name = data_end, "2026-09-30"),
  # 2025 reopening window: NMFS letter (Apr 25) to court order (Aug 8)
  tar_target(name = window_md, c(start = "04-25", end = "08-08")),
  tar_target(name = window_years, 2025),
  tar_target(name = tile_size, 20), # degrees, 0.01 deg cells
  # Q1 fleet: US-flagged drifting longliners and purse seiners (GFW filter syntax; applied server-side)
  tar_target(
    name = fleet_filter,
    paste(
      "flag IN ('USA') AND geartype IN",
      "('drifting_longlines', 'tuna_purse_seines', 'purse_seines', 'other_purse_seines')"
    )
  ),
  # Vessel-level reports only for these layers (ring vessels can be added later)
  tar_target(name = vessel_layers, c("monument", "eez", "as_sector", "region")),

  # Analysis areas (built by _targets_01_data_pull.R -> data/boundaries/zones.gpkg) ----
  tar_target(name = zones_file, "data/boundaries/zones.gpkg", format = "file"),
  tar_target(name = areas_all, sf::st_read(zones_file, quiet = TRUE)),
  tar_target(name = areas, select_q1_areas(areas_all)),
  # vessel lists also for the Hawaii EEZ, so fleet counts cover the whole WCPFC area (like the shares)
  tar_target(name = areas_vessels, rbind(areas[areas$layer %in% vessel_layers, ], areas_all[areas_all$area_id == "EEZ-HI", ])),

  # Requests ----
  tar_target(name = periods, make_periods(years, data_end, window_md[["start"]], window_md[["end"]], window_years)),
  tar_target(name = tiles, make_tiles(areas, tile_size)),
  tar_target(name = requests, make_requests(tiles, periods)),
  tar_target(name = requests_vessels, make_vessel_requests(areas_vessels, periods)),

  # A. Gridded hours: pull (one branch per request) and join to areas ----
  tar_target(
    name = pull_grid,
    pull_gfwr_request(requests, gfwr_cache_dir, fleet_filter),
    pattern = map(requests),
    format = "file",
    cue = tar_cue(mode = "never") # never re-pull from the GFW API once built (also cached on disk)
  ),
  tar_target(
    name = effort_parts,
    assign_cells_to_areas(pull_grid, requests, areas),
    pattern = map(pull_grid, requests)
  ),
  tar_target(name = effort, dplyr::bind_rows(effort_parts)),

  # B. Vessel reports per area x period ----
  tar_target(
    name = pull_vessels,
    pull_vessel_report(requests_vessels, areas_vessels, gfwr_cache_dir, fleet_filter),
    pattern = map(requests_vessels),
    format = "file",
    cue = tar_cue(mode = "never") # never re-pull from the GFW API once built (also cached on disk)
  ),
  tar_target(name = vessels, dplyr::bind_rows(lapply(pull_vessels, readRDS))),

  # Summaries ----
  tar_target(name = hours_by_area, summarise_hours_by_area(effort)),
  tar_target(name = vessels_by_area, summarise_vessels_by_area(vessels)),
  tar_target(name = vessels_by_area_month, summarise_vessels_by_area_month(vessels)),
  tar_target(name = reopening_check, summarise_reopening(hours_by_area, vessels_by_area)),

  tar_target(
    name = hours_by_area_csv,
    write_csv_file(hours_by_area, file.path(gfwr_output_dir, "hours_by_area_month.csv")),
    format = "file"
  ),
  tar_target(
    name = vessels_by_area_csv,
    write_csv_file(vessels_by_area, file.path(gfwr_output_dir, "vessels_by_area.csv")),
    format = "file"
  ),
  tar_target(
    name = vessels_by_area_month_csv,
    write_csv_file(vessels_by_area_month, file.path(gfwr_output_dir, "vessels_by_area_month.csv")),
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
  ,

  # Slides: data for the figures (from the outputs above and the cached pulls; no API calls) ----
  tar_target(name = high_seas_file, "data/boundaries/high_seas.gpkg", format = "file"),
  tar_target(name = wcpfc_file, "data/boundaries/wcpfc.gpkg", format = "file"),
  tar_target(name = high_seas_sf, sf::st_read(high_seas_file, quiet = TRUE)),
  tar_target(name = wcpfc_sf, sf::st_read(wcpfc_file, quiet = TRUE)),
  tar_target(name = land, load_land()),
  # Hawaii EEZ and Papahanaumokuakea hours (pipeline 00 only summarised the Q1 areas, so their cells are
  # re-assigned here from the cache)
  tar_target(name = hours_hi_pmnm, build_pmnm_hours(pull_grid, requests, areas_all)),
  # Q1 areas + the Hawaii EEZ: the whole WCPFC area for the denominators (shares, where the fleets fish)
  tar_target(name = hours_wcpfc, dplyr::bind_rows(hours_by_area, dplyr::filter(hours_hi_pmnm, area_id == "EEZ-HI"))),
  tar_target(name = q1_data, build_q1_data(hours_wcpfc, vessels, areas_all)),
  tar_target(name = grid_bins, build_grid_bins(pull_grid, gfwr_cache_dir)),
  tar_target(name = red_cells, build_red_cells(pull_grid, gfwr_cache_dir, areas_all)),
  tar_target(name = gear_bins, build_gear_bins(pull_grid)),

  # Slides: figures (ggplot2 PNGs in images/; each target is the file path) ----
  tar_target(slide01_band_month, fig_gg_band_month(q1_data, file.path(images_dir, "slide01_band_month.png")), format = "file"),
  tar_target(slide02_share_where, fig_gg_share_where(q1_data, reopening_check, hours_wcpfc, file.path(images_dir, "slide02_share_where.png")), format = "file"),
  tar_target(slide03_where_map, fig_gg_where_map(grid_bins, red_cells, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "slide03_where_map.png")), format = "file"),
  tar_target(slide04_johnston, fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JO",
    file.path(images_dir, "slide04_johnston.png")), format = "file"),
  tar_target(slide05_jarvis, fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JV",
    file.path(images_dir, "slide05_jarvis.png")), format = "file"),
  tar_target(slide06a_rose_map, fig_gg_rose_map(grid_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "slide06a_rose_atoll_map.png")), format = "file"),
  tar_target(slide06b_rose_plots, fig_gg_rose_plots(q1_data, file.path(images_dir, "slide06b_rose_atoll_plots.png")), format = "file"),
  tar_target(slide07a_hb_pk_maps, fig_gg_hb_pk_maps(grid_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "slide07a_howland_kingman_maps.png")), format = "file"),
  tar_target(slide07b_hb_pk_bars, fig_gg_hb_pk_bars(q1_data, file.path(images_dir, "slide07b_howland_kingman_bars.png")), format = "file"),
  tar_target(slide08a_pmnm_map, fig_gg_pmnm_map(grid_bins, pull_grid, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "slide08a_papahanaumokuakea_map.png")), format = "file"),
  tar_target(slide08b_pmnm_bars, fig_gg_pmnm_bars(hours_hi_pmnm, file.path(images_dir, "slide08b_papahanaumokuakea_bars.png")), format = "file"),
  tar_target(slide09_fleet, fig_gg_fleet(q1_data, gear_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "slide09_fleet.png")), format = "file"),

  # Slides: Markdown -> one self-contained reveal.js HTML (pandoc) ----
  tar_target(slides_q1_md, "slides/q1_first_look.md", format = "file"),
  tar_target(slides_q1_css, "slides/q1_first_look.css", format = "file"),
  tar_target(slides_q1, render_slides(slides_q1_md, slides_q1_css,
    figures = c(slide01_band_month, slide02_share_where, slide03_where_map, slide04_johnston, slide05_jarvis,
                slide06a_rose_map, slide06b_rose_plots, slide07a_hb_pk_maps, slide07b_hb_pk_bars,
                slide08a_pmnm_map, slide08b_pmnm_bars, slide09_fleet)), format = "file")
)
