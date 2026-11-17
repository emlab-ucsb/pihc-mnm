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

  # Zone parameters ----
  tar_target(name = buffer_rings_km, c(10, 25, 50)),
  # Expansion pieces smaller than this are boundary mismatches between sources, merged into the core
  tar_target(name = sliver_km2, 100),

  # Source boundary layers (built by r/01_boundaries.R; tracked as files) ----
  tar_target(name = mnm_old_file, "data/boundaries/mnm_old.gpkg", format = "file"),
  tar_target(name = mnm_new_file, "data/boundaries/mnm_new.gpkg", format = "file"),
  tar_target(name = eez_file, "data/boundaries/eez.gpkg", format = "file"),
  tar_target(name = high_seas_file, "data/boundaries/high_seas.gpkg", format = "file"),
  tar_target(name = wcpfc_file, "data/boundaries/wcpfc.gpkg", format = "file"),

  # Exclusive analysis zones (see build_zones() in r/functions.R) ----
  tar_target(
    name = zones,
    build_zones(
      mnm_old = sf::st_read(mnm_old_file, quiet = TRUE),
      mnm_new = sf::st_read(mnm_new_file, quiet = TRUE),
      eez = sf::st_read(eez_file, quiet = TRUE),
      high_seas = sf::st_read(high_seas_file, quiet = TRUE),
      wcpfc = sf::st_read(wcpfc_file, quiet = TRUE),
      rings_km = buffer_rings_km,
      sliver_km2 = sliver_km2
    )
  ),

  # Local copy in the repo (the source of the BigQuery table)
  tar_target(
    name = zones_file,
    write_gpkg(zones, "data/boundaries/zones.gpkg", layer = "zones"),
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
  )

  # To add ----
  # - GFW queries in sql/*.sql via tar_file_read(... run_gfw_query_and_save_table(...)),
  #   joining points to zones with ST_COVERS(z.geometry, ST_GEOGPOINT(lon, lat)),
  #   following _targets_01_bwbs_data_pull.R in emlab-ucsb/ocean-ghg-bwbs
)
