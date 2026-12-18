# Pipeline 02: the BigQuery report (Quarto book in report/) and most of the public comment figures.
#
# Run (from repo root, on sequoia), after pipeline 01 has written its downloads to data/bq/:
#   source ~/opt/R/4.6.1/env.sh && export TMPDIR=$HOME/scratch/tmp
#   Rscript -e 'targets::tar_make(script = "_targets_02_report.R", store = "<proj_dir>/data/_targets/02_report")'
#
# 1. Inputs: the CSVs of pipeline 01 in data/bq/ (tracked as files; no BigQuery here). The per-question trip, carrier
#    and identity files are cut from them in R (r/functions_derived.R) -> data/derived/.
# 2. The CSVs are reshaped and the figures and tables drawn (r/functions_report.R, functions_q2*.R,
#    functions_q3.R) -> figures/report/, figures/preliminary_analysis/bq/ and figures/public_comment/.
# 3. The facts in the text are computed from these objects, and the Quarto book in report/ is rendered
#    with tar_quarto() to docs/ (served by GitHub Pages).
# Nothing here changes pipeline 00 or 01.

# Setup ----
library(targets)
library(tarchetypes)

tar_source(c("r/functions.R", "r/functions_gfwr.R", "r/functions_figures_q1.R", "r/functions_figures_gg.R",
             "r/functions_report.R", "r/functions_q2.R", "r/functions_q2_encounters.R", "r/functions_q3.R",
             "r/functions_derived.R"))

# Project folder: PIHC_PROJ_DIR when set (a local folder, e.g. when Nextcloud is not reachable), otherwise Nextcloud
project_directory <- Sys.getenv("PIHC_PROJ_DIR", file.path(get_data_directory_base(), "projects/current-projects/pihc-mnm"))
# With PIHC_PROJ_DIR set, build with an explicit store, e.g. store = file.path(Sys.getenv("PIHC_PROJ_DIR"), "data/_targets/02_report")

if (!nzchar(Sys.getenv("PIHC_PROJ_DIR"))) {
  tar_config_set(
    project = "02_report",
    script = "_targets_02_report.R",
    store = file.path(project_directory, "data/_targets/02_report")
  )
}

tar_option_set(
  packages = c("dplyr", "sf", "readr", "ggplot2", "patchwork", "knitr"),
  format = "rds"
)

# Quarto CLI: not on PATH on sequoia, but bundled with RStudio Server
if (!nzchar(Sys.which("quarto")) && file.exists("/usr/lib/rstudio-server/bin/quarto/bin/quarto")) {
  Sys.setenv(QUARTO_PATH = "/usr/lib/rstudio-server/bin/quarto/bin/quarto")
}

options(scipen = 20) # no scientific notation (numbers in the figure labels and tables)

data_dir <- "data/bq" # downloads of pipeline 01
derived_dir <- "data/derived" # per-question files cut from them here
images_dir <- "figures/preliminary_analysis/bq" # report figures: BigQuery versions of the preliminary analysis (gitignored)
report_fig_dir <- "figures/report" # report figures, named by their number in the report (gitignored until final)
report_tab_dir <- "tables/report" # report tables (CSV), named by their number in the report (gitignored until final)
pc_dir <- "figures/public_comment" # public comment figures for the document: no titles, sized for the page (gitignored)

list(
  # Parameters ----
  # Days of the daily chart of the reopened band (as the preliminary slide)
  tar_target(name = band_daily_dates, c("2025-04-15", "2025-08-15")),
  tar_target(name = q2_port_label, "PAGO PAGO HARBOR"),

  # Downloads of pipeline 01 (data/bq/, tracked as files) ----
  tar_target(name = effort_by_area_us_csv, file.path(data_dir, "effort_by_area_us.csv"), format = "file"),
  tar_target(name = effort_grid_us_csv, file.path(data_dir, "effort_grid_us.csv.gz"), format = "file"),
  tar_target(name = effort_grid_1deg_year_csv, file.path(data_dir, "effort_grid_1deg_year_fleets.csv.gz"), format = "file"),
  tar_target(name = positions_by_year_csv, file.path(data_dir, "positions_by_year.csv"), format = "file"),
  tar_target(name = band_daily_csv, file.path(data_dir, "band_daily_2025.csv"), format = "file"),
  tar_target(name = monument_fishing_us_csv, file.path(data_dir, "monument_fishing_us.csv"), format = "file"),
  tar_target(name = closed_fishing_pings_us_csv, file.path(data_dir, "closed_fishing_pings_us.csv.gz"), format = "file"),
  tar_target(name = fleet_speeds_us_csv, file.path(data_dir, "fleet_speeds_us.csv"), format = "file"),
  tar_target(name = transits_by_area_us_csv, file.path(data_dir, "transits_by_area_us.csv"), format = "file"),
  tar_target(name = transits_by_zone_us_csv, file.path(data_dir, "transits_by_zone_us.csv"), format = "file"),
  tar_target(name = transit_grid_us_csv, file.path(data_dir, "transit_grid_us.csv.gz"), format = "file"),
  tar_target(name = vessel_grid_us_csv, file.path(data_dir, "vessel_grid_us.csv"), format = "file"),
  tar_target(name = nz_ll_vessels_us_csv, file.path(data_dir, "nz_longline_vessels_us.csv"), format = "file"),
  tar_target(name = q2_port_trip_effort_grid_csv, file.path(data_dir, "q2_pago_pago_trip_effort_grid.csv.gz"),
             format = "file"),
  # Encounters without fishing gear (AIS buoys), and the trips of the encounter vessels the analysis reads
  tar_target(name = encounters_csv, file.path(data_dir, "encounters.csv"), format = "file"),
  tar_target(name = encounter_vessel_trips_csv, file.path(data_dir, "encounter_vessel_trips.csv"), format = "file"),
  tar_target(name = carrier_positions_csv, file.path(data_dir, "carrier_fleet_fishing_positions.csv.gz"), format = "file"),
  # Registry identities (identity_core) of the monument, transit and carrier vessels, matched by MMSI and time in R
  tar_target(name = vessel_identity_csv, file.path(data_dir, "vessel_identity.csv"), format = "file"),
  # Every trip of the fleet and its effort by area
  tar_target(name = trips_csv, file.path(data_dir, "trips.csv.gz"), format = "file"),
  tar_target(name = trip_effort_csv, file.path(data_dir, "trip_effort_by_area.csv.gz"), format = "file"),

  # Per-question trip files (data/derived/): Pago Pago trips (Q2), US purse seine trips (Q3), each with its effort by
  # area; US longline port pairs and the Hawaiʻi longline trip effort (report 1.3) ----
  tar_target(name = trip_files, write_trip_files(trips_csv, trip_effort_csv, derived_dir), format = "file"),
  tar_target(name = q2_port_trips_csv, trip_files[basename(trip_files) == "q2_pago_pago_trips.csv"], format = "file"),
  tar_target(name = q2_port_trip_effort_csv, trip_files[basename(trip_files) == "q2_pago_pago_trip_effort_by_area.csv"], format = "file"),
  tar_target(name = q3_fleet_trips_csv, trip_files[basename(trip_files) == "q3_us_ps_trips.csv"], format = "file"),
  tar_target(name = q3_fleet_trip_effort_csv, trip_files[basename(trip_files) == "q3_us_ps_trip_effort_by_area.csv"], format = "file"),
  tar_target(name = ll_trip_ports_us_csv, trip_files[basename(trip_files) == "ll_trip_ports_us.csv"], format = "file"),
  tar_target(name = hi_ll_trip_effort_us_csv, trip_files[basename(trip_files) == "hi_ll_trip_effort_us.csv"], format = "file"),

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
  # US EEZs of Alaska, Guam, and the Northern Mariana Islands (Marine Regions WFS, MRGID 8463, 48957, 48980), drawn as
  # US EEZs on the study area map only; until the planned rerun the analysis counts them with the other EEZs (zones.gpkg)
  tar_target(name = eez_us_other_file, "data/boundaries/eez_us_other.gpkg", format = "file"),
  tar_target(name = eez_us_other_sf, sf::st_read(eez_us_other_file, quiet = TRUE)),
  tar_target(name = land, load_land()),

  # Q2 Pago Pago: classify the trips, pre-arrival fishing by area, figures -> figures/report/ ----
  # Trip types and rules: r/functions_q2.R and notes/2026-12-14-q2-pago-pago.md
  tar_target(name = q2_period, c("2015-01-01", "2026-09-30")),
  tar_target(name = q2_hop_max_hours, 48),
  tar_target(name = q2_trips, read_q2_csv(q2_port_trips_csv)),
  tar_target(name = q2_effort, read_q2_csv(q2_port_trip_effort_csv)),
  tar_target(name = q2_arrivals, prep_q2_arrivals(q2_trips, q2_period, q2_hop_max_hours)),
  tar_target(name = q2_classes, q2_trip_area_classes(q2_effort)),
  tar_target(name = q2_pre, q2_prearrival(q2_arrivals, q2_classes)),
  tar_target(name = q2_fig_flags, no_titles(fig_q2_flags(q2_arrivals, file.path(report_fig_dir, "fig_E.1_visits_flags.png"))), format = "file"),
  tar_target(name = q2_fig_pre_hours, no_titles(fig_q2_prearrival(q2_pre, q2_effort, file.path(report_fig_dir, "fig_2.2_prearrival_hours.png"))), format = "file"),
  tar_target(name = q2_fig_us_nonus, pc_fig(fig_q2_us_nonus(q2_arrivals, q2_pre, file.path(report_fig_dir, "fig_2.1_us_nonus.png")),
    width = 9), format = "file"),
  # Where the vessels arriving at Pago Pago fished (0.1 deg grid) and US / non-US overlap
  tar_target(name = q2_grid, q2_grid_prep(read_q2_csv(q2_port_trip_effort_grid_csv), q2_arrivals)),
  tar_target(name = q2_fig_grid_map_ll,
             no_titles(fig_q2_grid_map(q2_grid, "Drifting longline", areas_all, wcpfc_sf, high_seas_sf, land,
                             file.path(report_fig_dir, "fig_2.3_grid_map_longline.png"))), format = "file"),
  tar_target(name = q2_fig_grid_map_ps,
             no_titles(fig_q2_grid_map(q2_grid, "Tuna purse seine", areas_all, wcpfc_sf, high_seas_sf, land,
                             file.path(report_fig_dir, "fig_2.4_grid_map_purse_seine.png"))), format = "file"),
  tar_target(name = q2_tab_rings, tab_q2_rings(q2_effort, q2_pre, file.path(report_tab_dir, "tab_E.1_rings_by_monument.csv")),
             format = "file"),
  # Q2 fish carriers and Q3 potential transshipment (r/functions_q2_encounters.R) ----
  # Encounters inside WCPFC (fishing gear left out in the download), each vessel's next port, carrier arrivals at Pago Pago
  tar_target(name = enc_pp_days, 30),
  tar_target(name = enc_trips, read_q2_csv(encounter_vessel_trips_csv)),
  tar_target(name = enc, prep_encounters(read_encounters_csv(encounters_csv), wcpfc_sf, enc_trips, q2_port_label, enc_pp_days)),
  # Carrier trips of interest: carrier trips with at least one published encounter with the fleet inside WCPFC, and
  # the port where each ended
  tar_target(name = carrier_trips, prep_carrier_trips(enc, q2_port_label)),
  # Fishing of the fishing vessels on the trips in which they met a carrier that then went to Pago Pago
  tar_target(name = carrier_pp_fleet_trips, prep_carrier_pp_fleet_trips(enc, enc_trips)),
  tar_target(name = carrier_positions, read_carrier_positions(carrier_positions_csv)),
  tar_target(name = carrier_pp_fleet_effort_csv,
             carrier_fleet_cells(carrier_positions, carrier_pp_fleet_trips, file.path(derived_dir, "q2_carrier_pp_fleet_effort.csv")),
             format = "file"),
  tar_target(name = carrier_pp_fleet_effort, prep_carrier_pp_fleet_effort(carrier_pp_fleet_effort_csv, carrier_pp_fleet_trips)),
  # Registry identities of the carriers of interest
  tar_target(name = carrier_identity, read_vessel_identity_for(vessel_identity_csv, carrier_trips$ssvid)),
  tar_target(name = q2_fig_carrier_pp_map,
             no_titles(fig_q2_carrier_pp_map(enc, carrier_identity, areas_all, wcpfc_sf, high_seas_sf, land,
                                   file.path(report_fig_dir, "fig_2.5_carrier_pago_pago_map.png"), carrier_pp_fleet_effort)), format = "file"),
  tar_target(name = q2_fig_carrier_next_port, no_titles(fig_q2_carrier_next_port(carrier_trips, file.path(report_fig_dir, "fig_E.3_carrier_next_port.png"))),
             format = "file"),
  tar_target(name = q2_fig_ll_carrier_trips, no_titles(fig_q2_ll_carrier_trips(q2_arrivals, enc, file.path(report_fig_dir, "fig_E.4_trips_carrier.png"))),
             format = "file"),
  tar_target(name = q2_tab_carrier_pp_trips,
             tab_q2_carrier_pp_trips(carrier_trips, carrier_identity,
                                     file.path(report_tab_dir, "tab_2.1_carrier_trips_pago_pago.csv")),
             format = "file"),
  tar_target(name = q2_fig_coverage, pc_fig(fig_q2_coverage(q2_arrivals, file.path(report_fig_dir, "fig_E.2_coverage.png")), width = 9),
             format = "file"),

  # Q3 ports of the US purse seine fleet (r/functions_q3.R): every trip of the fleet and its fishing by area ----
  tar_target(name = q3_trips, read_q2_csv(q3_fleet_trips_csv)),
  tar_target(name = q3_effort, read_q2_csv(q3_fleet_trip_effort_csv)),
  tar_target(name = q3_arrivals, prep_q3_arrivals(q3_trips, q2_period, q2_hop_max_hours)),
  tar_target(name = q3_classes, q2_trip_area_classes(q3_effort)),
  tar_target(name = q3_pre, q3_prearrival(q3_arrivals, q3_classes)),
  tar_target(name = q3_fig_ports_year, no_titles(fig_q3_ports_year(q3_arrivals, file.path(report_fig_dir, "fig_3.1_us_ps_ports_year.png"))), format = "file"),
  tar_target(name = q3_tab_zones, tab_q3_zones(q3_effort, q3_pre, file.path(report_tab_dir, "tab_F.1_us_ps_prearrival_zones.csv")),
             format = "file"),
  tar_target(name = q3_tab_ports, tab_q3_ports(q3_arrivals, q3_pre, file.path(report_tab_dir, "tab_3_us_ps_ports.csv"), min_arrivals = 1), format = "file"),
  tar_target(name = q3_enc, q3_us_ps_enc(enc)),
  tar_target(name = q3_enc_fleet_trips, prep_q3_enc_fleet_trips(q3_enc, enc_trips)),
  # Fishing of the US purse seiners on the trips where they met a carrier, before / after their last encounter
  tar_target(name = q3_enc_fleet_effort_csv,
             carrier_fleet_cells(carrier_positions, q3_enc_fleet_trips, file.path(derived_dir, "q3_us_ps_carrier_fleet_effort.csv"),
                                 # only the fishing before the last encounter is used: the cut stops there (after is partial)
                                 window_trips = dplyr::mutate(q3_enc_fleet_trips, arrival_time = pmin(arrival_time, last_encounter_time))),
             format = "file"),
  tar_target(name = q3_enc_fleet_effort, prep_carrier_pp_fleet_effort(q3_enc_fleet_effort_csv, q3_enc_fleet_trips)),
  # Fishing hours per hour on the same trips, whole trip (to split the fishing between the carriers met and the purse
  # seiner's own arrival port)
  tar_target(name = q3_carrier_fleet_hourly_csv,
             carrier_fleet_hourly(carrier_positions, q3_enc_fleet_trips, file.path(derived_dir, "q3_us_ps_carrier_fleet_fishing_hourly.csv")),
             format = "file"),
  tar_target(name = q3_carrier_fleet_split, q3_carrier_split(q3_carrier_fleet_hourly_csv, q3_enc)),
  tar_target(name = q3_hours_route, q3_hours_by_route(q3_pre, q3_carrier_fleet_split)),
  tar_target(name = q3_fig_hours_route, no_titles(fig_q3_hours_route(q3_hours_route, q3_arrivals, file.path(report_fig_dir, "fig_3.3_us_ps_hours_by_route.png"))),
             format = "file"),
  tar_target(name = q3_fig_enc_map, no_titles(fig_q3_us_ps_enc_map(q3_enc, areas_all, wcpfc_sf, high_seas_sf, land,
                                                         file.path(report_fig_dir, "fig_3.2_us_ps_carrier_encounters_map.png"),
                                                         effort = q3_enc_fleet_effort)), format = "file"),
  tar_target(name = q3_tab_enc, tab_q3_us_ps_enc(q3_enc, q3_hours_route, file.path(report_tab_dir, "tab_F.2_us_ps_carrier_encounters.csv")), format = "file"),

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
  tar_target(name = grid_bins_gear, build_bq_grid_bins_gear(effort_grid_us)),
  # Trips: from the preliminary analysis (GFW API port visits), with the band hours recomputed from
  # BigQuery, until they are rebuilt from BigQuery voyages
  tar_target(name = prelim_band_trips_file, "data/gfwr_preliminary_analysis/band_trips_2025.csv", format = "file"),
  tar_target(name = prelim_band_trips, readr::read_csv(prelim_band_trips_file, show_col_types = FALSE,
                                                       col_types = readr::cols(mmsi = "c", .default = readr::col_guess()))),
  tar_target(name = band_trips, build_bq_band_trips(prelim_band_trips, band_daily)),

  # Preliminary objects for the benchmark (pipeline 00 store, read-only; tracked as files) ----

  # Facts quoted in the report, computed the same way for both analyses ----
  tar_target(name = facts_bq, compute_report_facts(q1_data, hours_wcpfc, vessels, reopening_check, hours_pm, band_trips)),

  # Figures (same functions and file names as the preliminary slides) -> figures/preliminary_analysis/bq/ ----
  tar_target(fig00_title_map, fig_gg_title_map(grid_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(images_dir, "bq_slide00_title_map.png"), hatch = TRUE), format = "file"),
  tar_target(fig01_band_month, fig_gg_band_month(q1_data, file.path(images_dir, "bq_slide01_band_month.png")), format = "file"),
  tar_target(fig02a_share_where, fig_gg_share_where(q1_data, reopening_check, hours_wcpfc, band_trips,
    file.path(images_dir, "bq_slide02a_share_where.png"), part = "top"), format = "file"),
  tar_target(fig02b_hours_by_area, no_titles(fig_gg_share_where(q1_data, reopening_check, hours_wcpfc, band_trips,
    file.path(images_dir, "bq_slide02b_hours_by_area.png"), part = "area")), format = "file"),
  # Report figure (section 1): all US fishing during the 2025 reopening dates, blue only
  tar_target(fig_reopening_map, fig_bq_reopening_map(grid_bins_gear, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(report_fig_dir, "fig_1.2_reopening_map.png"),
    open_ids = c("PIHMNM-JO-expansion", "PIHMNM-JV-expansion", "PIHMNM-WK-expansion")), format = "file"),
  # Question 4: the Hawaiʻi longline fleet (the fishing on trips from and to Hawaiʻi ports) and
  # Papahānaumokuākea; the slide figures again in the document format (no titles), for report 1.3
  tar_target(name = ll_trip_ports, readr::read_csv(ll_trip_ports_us_csv, show_col_types = FALSE,
    col_types = readr::cols(ssvid = "c"))),
  tar_target(name = hawaii_fleet, build_hawaii_fleet(ll_trip_ports)),
  tar_target(name = pmnm_fleet, build_pmnm_fleet(
    readr::read_csv(hi_ll_trip_effort_us_csv, show_col_types = FALSE, col_types = readr::cols(ssvid = "c")), ll_trip_ports)),
  tar_target(fig_pmnm_band_doc, pc_fig(fig_bq_pmnm_band(hours_pm, effort_grid_us, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(report_fig_dir, "fig_1.7_pmnm_band.png"), pal = gg_ll_ramp, by_gear = TRUE,
    open_ids = "PMNM-PM-expansion"), width = 8.4), format = "file"),

  # Vessels and trips inside the monuments, transits, buffers, foreign fleets (added for PIHC) ----
  tar_target(name = vessel_identity, read_vessel_identity_for(vessel_identity_csv,
                                                              csv_ssvids(c(monument_fishing_us_csv, transits_by_area_us_csv)))),
  tar_target(name = transits_raw, read_transits_csv(transits_by_area_us_csv)),
  tar_target(name = transits, build_transits(transits_raw, vessel_identity)),
  # Ping-level tracks around the fishing inside the monuments while closed: every position of each vessel from 24 h
  # before to 24 h after its closed-area fishing on a trip, with the signed distance to the monument boundary
  tar_target(name = closed_fishing_pings, read_closed_fishing_pings_csv(closed_fishing_pings_us_csv)),
  tar_target(name = fleet_speeds_us, readr::read_csv(fleet_speeds_us_csv, show_col_types = FALSE)),
  tar_target(name = monument_fishing, build_monument_fishing(read_monument_fishing_csv(monument_fishing_us_csv),
                                                             transits_raw, vessel_identity)),
  tar_target(name = unit_areas, report_unit_areas(areas_all)),
  tar_target(name = hours_units, dplyr::bind_rows(hours_wcpfc, hours_pm)),
  tar_target(name = transit_grid, readr::read_csv(transit_grid_us_csv, show_col_types = FALSE)),
  # Public comment document figures (figures/public_comment/, numbered as in the document): no titles, drawn at the
  # printed size (pc_fig(width): `width` in inches, text keeps its point size). Figures 4, 5 and 15: pipeline 03.
  tar_target(pc_fig02_johnston, pc_fig(fig_gg_band_unit(q1_data, grid_bins, areas_all, wcpfc_sf, high_seas_sf, land, "JO",
    file.path(pc_dir, "fig02_johnston_band.png"), red = red_cells, by_period = TRUE, single_colour = TRUE), width = 8.4), format = "file"),
  # Report version of the public comment's Figure 2 (report Figure 2.4): same figure, drifting longline colours of
  # Figure 2.1; the public comment file is left as it was. Map: longline only; the 4.6 purse seine hours in the area
  # shown (2021, 2 cells at 10.7N 166W) are given in the caption instead
  tar_target(fig_johnston_band_report, pc_fig(fig_gg_band_unit(q1_data, grid_bins_gear["longline"], areas_all, wcpfc_sf, high_seas_sf, land, "JO",
    file.path(report_fig_dir, "fig_1.4_johnston_band.png"), red = red_cells, by_period = TRUE, single_colour = TRUE, open_ids = "PIHMNM-JO-expansion",
    pal = gg_ll_ramp), width = 8.4), format = "file"),
  tar_target(pc_fig03_johnston_daily, pc_fig(fig_bq_unit_daily(band_daily, band_trips, "PIHMNM-JO-expansion",
    band_daily_dates[1], band_daily_dates[2], file.path(pc_dir, "fig03_johnston_daily.png")), width = 8), format = "file"),
  # Report version (report Figure 2.5): drifting longline colours of Figure 2.1 instead of the reds
  tar_target(fig_johnston_daily_report, pc_fig(fig_bq_unit_daily(band_daily, band_trips, "PIHMNM-JO-expansion",
    band_daily_dates[1], band_daily_dates[2], file.path(report_fig_dir, "fig_1.5_johnston_daily.png"),
    cols = gg_ll_ramp[c(6, 3)]), width = 8), format = "file"),
  # Report version of the public comment's Figure 4 with all seven monument units (report 1.4)
  tar_target(fig_buffer_all_report, pc_fig(fig_bq_buffer_density_all(hours_units, unit_areas,
    file.path(report_fig_dir, "fig_1.8_buffer_density_all.png")), width = 7), format = "file"),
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
  tar_target(fig_closed_speed_report, pc_fig(fig_bq_closed_fishing_speed(closed_fishing_pings, fleet_speeds_us,
    file.path(report_fig_dir, "fig_D.1_closed_fishing_speed.png")), width = 7), format = "file"),
  tar_target(pc_fig12_closed_speed_map, pc_fig(fig_bq_closed_fishing_speed_map(closed_fishing_pings, areas_all, wcpfc_sf,
    high_seas_sf, land, file.path(pc_dir, "fig12_closed_fishing_speed_map.png")), width = 7.5), format = "file"),
  tar_target(pc_fig13_fleet_vessels, pc_fig(fig_gg_fleet(q1_data, gear_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(pc_dir, "fig13_fleet_vessels.png"), part = "vessels"), width = 7), format = "file"),
  tar_target(pc_fig14_fleet_effort, pc_fig(fig_bq_fleet_effort(effort_grid_1deg_year_csv,
    file.path(pc_dir, "fig14_fleet_effort.png")), width = 7), format = "file"),
  # Appendix B: Jarvis in the format of the Johnston figure (one blue on the maps), bars kept by gear
  tar_target(app_fig_jarvis, pc_fig(fig_gg_band_unit(q1_data, grid_bins_gear, areas_all, wcpfc_sf, high_seas_sf, land, "JV",
    file.path(report_fig_dir, "fig_B.3_jarvis_band.png"), pal = gg_ll_ramp, single_colour = TRUE, gear_bars = TRUE, open_ids = "PIHMNM-JV-expansion"), width = 8.4), format = "file"),
  # Overview section (report 1.1): US fishing by fleet with the monuments, and per unit the hours and vessels per cell
  tar_target(fig_study_area_map, fig_bq_study_area_map(areas_all, wcpfc_sf, high_seas_sf, land, eez_us_other_sf,
    file.path(report_fig_dir, "fig_intro_study_area_map.png")), format = "file"),
  tar_target(fig_where_fleet_map, fig_bq_where_fleet_map(gear_bins, areas_all, wcpfc_sf, high_seas_sf, land,
    file.path(report_fig_dir, "fig_1.1_where_fleet_map.png")), format = "file"),
  tar_target(name = vessel_grid, readr::read_csv(vessel_grid_us_csv, show_col_types = FALSE)),
  tar_target(name = transits_by_zone, readr::read_csv(transits_by_zone_us_csv, col_types = readr::cols(ssvid = "c"))),
  tar_target(name = zone_summary, build_zone_summary(effort_by_area_us, transits, transits_by_zone)),
  tar_target(name = nz_ll_vessels, readr::read_csv(nz_ll_vessels_us_csv, col_types = readr::cols(ssvid = "c", month = "D"))),
  tar_target(fig_nz_longline, fig_bq_nz_longline(effort_grid_us, nz_ll_vessels, q1_data$fleet_year, areas_all, wcpfc_sf,
    high_seas_sf, land, file.path(report_fig_dir, "fig_A.2_nz_longline.png")), format = "file"),
  tar_target(fig_units_hv, fig_bq_units_hours_vessels(grid_bins, vessel_grid, transit_grid, areas_all, wcpfc_sf, high_seas_sf, land,
    c("JO", "JV", "WK", "HB", "PK", "RA", "PM"), file.path(report_fig_dir, "fig_A.1_units_hours_vessels.png")), format = "file"),

  # Tables for the report ----
  tar_target(name = unit_tables, build_unit_tables(monument_fishing, transits, unit_areas)),
  tar_target(name = coverage_table, report_coverage_table(effort_by_area_us)),
  tar_target(name = positions_table, report_positions_table(positions_by_year_csv)),

  # Report: Quarto book (report/, as the bwbs report) -> docs/ ----
  # The chapters load the targets above with tar_load() (store from _targets.yaml), so tar_quarto()
  # re-renders when any of them changes. The shared chapter helpers and report functions are tracked as
  # extra files (tar_quarto() only tracks the .qmd sources and _quarto.yml).
  tar_quarto(
    name = report,
    path = "report",
    # the supplementary lists of pipeline 03 too (copied into the book by its appendices): run pipeline 03 first
    extra_files = c("report/_common.R", "r/functions_report.R",
                    "data/bq_gfw_public_comment/supplementary/closed_area_fishing_vessels_trips.csv",
                    "data/bq_gfw_public_comment/supplementary/reopening_2025_vessels_trips.csv"),
    quiet = FALSE
  )
)
