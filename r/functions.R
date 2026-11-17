# Helper functions for the pihc-mnm targets pipelines.
# Pattern follows emlab-ucsb/ocean-ghg-bwbs (r/functions.R).

# ---- Paths -------------------------------------------------------------------

# emLab Nextcloud root: /home/emlab on the GRIT servers, otherwise the usual local mount.
get_data_directory_base <- function() {
  node <- Sys.info()[["nodename"]]
  sys <- Sys.info()[["sysname"]]
  if (node %in% c("quebracho", "sequoia") || startsWith(node, "hpc-")) {
    "/home/emlab"
  } else if (sys == "Darwin") {
    "/Users/Shared/nextcloud/emLab"
  } else if (sys == "Windows") {
    "G:/Shared drives/nextcloud/emLab"
  } else {
    # Other Linux machines: set PIHC_DATA_BASE in ~/.Renviron
    Sys.getenv("PIHC_DATA_BASE", "/home/your_username/Nextcloud")
  }
}

# ---- BigQuery: cost guard ---------------------------------------------------

# Dry-run a query and return the bytes it would scan. Stops if it is over `max_gb`
# (project rule: anything above 10 GB needs explicit sign-off; raise max_gb only then).
bq_dry_run_check <- function(sql, billing_project, max_gb = 10) {
  bytes <- bigrquery::bq_perform_query_dry_run(
    query = sql,
    billing = billing_project,
    use_legacy_sql = FALSE
  )
  gb <- as.numeric(bytes) / 1e9
  message(sprintf("Dry run: %.2f GB would be scanned", gb))
  if (gb > max_gb) {
    stop(sprintf(
      "Query would scan %.2f GB (> %s GB limit). Get sign-off, then rerun with a higher max_gb.",
      gb, max_gb
    ))
  }
  invisible(bytes)
}

# ---- BigQuery: run a query into a table -------------------------------------

# Runs `sql` (after a dry-run check) and saves the result to bq_project.bq_dataset.bq_table_name.
# Returns the table metadata so targets can detect changes.
run_gfw_query_and_save_table <- function(
  sql,
  bq_table_name,
  bq_dataset,
  billing_project,
  bq_project,
  write_disposition = "WRITE_TRUNCATE",
  max_gb = 10
) {
  bq_dry_run_check(sql, billing_project, max_gb = max_gb)

  bq_table <- bigrquery::bq_table(
    project = bq_project,
    dataset = bq_dataset,
    table = bq_table_name
  )

  bigrquery::bq_project_query(
    billing_project,
    sql,
    destination_table = bq_table,
    use_legacy_sql = FALSE,
    allowLargeResults = TRUE,
    write_disposition = write_disposition
  )

  bigrquery::bq_table_meta(bq_table)
}

# ---- BigQuery: upload sf polygons as GEOGRAPHY ------------------------------

# Uploads an sf object (lon/lat, -180/180) to BigQuery with a GEOGRAPHY column named `geometry`.
#  1. Validates in planar mode (keeps antimeridian-split parts, e.g. Papahanaumokuakea 2016).
#  2. Uploads attributes + WKT as STRING.
#  3. Rebuilds the table with ST_GEOGFROMTEXT(planar => TRUE, make_valid => TRUE): edges are read as
#     straight lines in lon/lat (as drawn in the source shapefiles), not as geodesics.
#  4. Fails if any geometry did not convert (SAFE. would otherwise silently return NULL).
upload_sf_to_bq_geography <- function(
  x,
  bq_table_name,
  bq_dataset,
  billing_project,
  bq_project,
  write_disposition = "WRITE_TRUNCATE"
) {
  old_s2 <- sf::sf_use_s2(FALSE)
  on.exit(suppressMessages(sf::sf_use_s2(old_s2)), add = TRUE)

  x <- sf::st_transform(sf::st_zm(x), 4326)
  x <- x[!sf::st_is_empty(x), ]
  x <- sf::st_make_valid(x)

  upload_ready <- sf::st_drop_geometry(x) |>
    janitor::clean_names() |>
    dplyr::mutate(geometry_wkt = sf::st_as_text(sf::st_geometry(x))) |>
    as.data.frame()

  dest_table <- bigrquery::bq_table(bq_project, bq_dataset, bq_table_name)

  bigrquery::bq_table_upload(
    x = dest_table,
    values = upload_ready,
    write_disposition = write_disposition,
    billing = billing_project
  )

  table_ref <- glue::glue("`{bq_project}.{bq_dataset}.{bq_table_name}`")

  bigrquery::bq_project_query(billing_project, glue::glue("
    CREATE OR REPLACE TABLE {table_ref} AS
    SELECT
      * EXCEPT (geometry_wkt),
      SAFE.ST_GEOGFROMTEXT(geometry_wkt, planar => TRUE, make_valid => TRUE) AS geometry
    FROM {table_ref}
  "))

  n_null <- bigrquery::bq_table_download(bigrquery::bq_project_query(
    billing_project,
    glue::glue("SELECT COUNTIF(geometry IS NULL) AS n FROM {table_ref}")
  ))$n
  if (n_null > 0) {
    stop(sprintf("%d geometries failed to convert to GEOGRAPHY in %s", n_null, table_ref))
  }

  bigrquery::bq_table_meta(dest_table)
}

# ---- BigQuery: download a table to CSV --------------------------------------

download_bq_table_to_csv <- function(table_meta, bq_project, bq_dataset, path) {
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  data <- bigrquery::bq_table_download(
    bigrquery::bq_table(
      project = bq_project,
      dataset = bq_dataset,
      table = table_meta$tableReference$tableId
    ),
    n_max = Inf
  )
  readr::write_csv(data, path)
  data
}

# ---- Analysis zones -----------------------------------------------------------

# Builds the exclusive analysis zones (no overlaps, no gaps) covering the WCPFC Convention Area.
# Priority, highest first:
#   1. monument_core      new monument unit ∩ old layout (PIHMNM 2009 / PMNM 2006 / RAMNM)
#      monument_expansion new unit − old layout (PIHMNM 2014 50-200 nm band / PMNM 2016 expansion)
#   2. buffer rings outside each new monument unit (e.g. 0-10, 10-25, 25-50 km), smallest first
#   3. eez_rest / as_sector_rest  rest of each US Pacific EEZ (American Samoa by sector)
#   4. high_seas          Marine Regions high seas inside WCPFC
#   5. other_eez          everything else inside WCPFC (mostly other countries' EEZs; also some land)
# Island holes are filled (land is ~27 km2 in total, and filling avoids near-shore positions falling
# into gaps). Expansion pieces smaller than `sliver_km2` (source boundary mismatches) are merged into
# the core. Geometry operations are planar in lon/lat (layers are split at +/-180 consistently);
# buffers are geodesic (local azimuthal equidistant projection per unit); areas are on the sphere.
build_zones <- function(mnm_old, mnm_new, eez, high_seas, wcpfc,
                        rings_km = c(10, 25, 50), sliver_km2 = 100) {
  pl <- function(x) suppressWarnings(suppressMessages(x))
  old_s2 <- sf::sf_use_s2(FALSE)
  on.exit(suppressMessages(sf::sf_use_s2(old_s2)), add = TRUE)

  fill_holes <- function(g) {
    sf::st_sfc(lapply(g, function(mp) sf::st_multipolygon(lapply(mp, function(p) list(p[[1]])))),
               crs = sf::st_crs(g))
  }
  geom <- function(x) pl(sf::st_make_valid(fill_holes(sf::st_cast(sf::st_geometry(x), "MULTIPOLYGON"))))
  polys <- function(g) pl(sf::st_collection_extract(sf::st_make_valid(g), "POLYGON"))
  as_mp <- function(g) sf::st_cast(pl(sf::st_union(polys(g))), "MULTIPOLYGON")
  area_km2 <- function(g) {
    cea <- "+proj=cea +lon_0=180 +datum=WGS84 +units=m"
    pl(as.numeric(sf::st_area(sf::st_make_valid(sf::st_transform(sf::st_shift_longitude(g), cea))))) / 1e6
  }
  buffer_km <- function(g, d) {
    c0 <- sf::st_coordinates(pl(sf::st_centroid(pl(sf::st_union(sf::st_shift_longitude(g))))))[1, ]
    lon0 <- if (c0[1] > 180) c0[1] - 360 else c0[1]
    aeqd <- sprintf("+proj=aeqd +lat_0=%f +lon_0=%f +datum=WGS84 +units=m", c0[2], lon0)
    b <- pl(sf::st_buffer(pl(sf::st_union(sf::st_transform(g, aeqd))), d * 1000))
    pl(sf::st_make_valid(sf::st_wrap_dateline(sf::st_transform(b, 4326),
                                              options = c("WRAPDATELINE=YES", "DATELINEOFFSET=180"))))
  }
  zone <- function(zone_id, zone_type, g, ...) {
    sf::st_sf(zone_id = zone_id, zone_type = zone_type, ..., geometry = as_mp(g))
  }

  site_codes <- c(
    "Howland and Baker Islands" = "HB", "Kingman Reef and Palmyra Atoll" = "PK", "Rose Atoll" = "RA",
    "Jarvis Island" = "JV", "Johnston Atoll" = "JO", "Wake Island" = "WK", "Papahanaumokuakea" = "PM"
  )
  mnm_new$site_code <- unname(site_codes[mnm_new$site])
  stopifnot(!anyNA(mnm_new$site_code))

  empty <- function(g) length(g) == 0 || all(sf::st_is_empty(g))

  # 1. Monument core / expansion
  mon <- list()
  for (i in seq_len(nrow(mnm_new))) {
    u <- mnm_new[i, ]
    o <- if (u$monument == "PIHMNM") mnm_old[mnm_old$monument == "PRIMNM", ] else mnm_old[mnm_old$monument == u$monument, ]
    g <- geom(u)
    og <- pl(sf::st_union(geom(o)))
    core <- polys(pl(sf::st_intersection(g, og)))
    expn <- polys(pl(sf::st_difference(g, og)))
    if (!empty(expn)) {
      small <- area_km2(expn) < sliver_km2
      if (any(small)) core <- polys(pl(sf::st_union(c(core, expn[small]))))
      expn <- expn[!small]
    }
    attrs <- list(monument = u$monument, site = u$site, site_code = u$site_code)
    mon[[length(mon) + 1]] <- do.call(zone, c(list(
      zone_id = paste(u$monument, u$site_code, "core", sep = "-"), zone_type = "monument_core", g = core,
      in_old_layout = TRUE, in_new_layout = TRUE, established = min(o$estab_year)), attrs))
    if (!empty(expn)) {
      mon[[length(mon) + 1]] <- do.call(zone, c(list(
        zone_id = paste(u$monument, u$site_code, "exp", sep = "-"), zone_type = "monument_expansion", g = expn,
        in_old_layout = FALSE, in_new_layout = TRUE, established = u$estab_year), attrs))
    }
  }
  taken <- pl(sf::st_union(do.call(c, lapply(mon, sf::st_geometry))))

  # 2. Buffer rings, smallest first, each unit in turn
  ring <- list()
  bounds <- c(0, rings_km)
  for (k in seq_along(rings_km)) {
    for (i in seq_len(nrow(mnm_new))) {
      u <- mnm_new[i, ]
      r <- polys(pl(sf::st_difference(buffer_km(geom(u), rings_km[k]), taken)))
      if (empty(r) || sum(area_km2(r)) < 1) next
      ring[[length(ring) + 1]] <- zone(
        zone_id = sprintf("%s-%s-buf%02d", u$monument, u$site_code, rings_km[k]),
        zone_type = sprintf("buffer_%02d_%02dkm", bounds[k], bounds[k + 1]), g = r,
        monument = u$monument, site = u$site, site_code = u$site_code
      )
      taken <- pl(sf::st_union(c(taken, as_mp(r))))
    }
  }

  # 3. Rest of the US Pacific EEZs (American Samoa replaced by its sectors)
  e <- eez[(eez$type == "eez" & eez$eez_id != "AS") | eez$type == "as_sector", ]
  rest <- list()
  for (i in seq_len(nrow(e))) {
    g <- polys(pl(sf::st_difference(geom(e[i, ]), taken)))
    if (empty(g)) next
    g <- g[area_km2(g) >= 1] # drop numerical crumbs only
    if (empty(g)) next
    is_sector <- e$type[i] == "as_sector"
    rest[[length(rest) + 1]] <- zone(
      zone_id = paste0("EEZ-", e$eez_id[i], if (is_sector) paste0("-", e$sector_id[i]) else ""),
      zone_type = if (is_sector) "as_sector_rest" else "eez_rest", g = g,
      site = if (is_sector) paste("American Samoa", e$sector[i]) else e$territory[i],
      eez_id = e$eez_id[i], sector_id = if (is_sector) e$sector_id[i] else NA_character_
    )
  }
  for (r in rest) taken <- pl(sf::st_union(c(taken, sf::st_geometry(r))))

  # 4. High seas inside WCPFC, 5. everything else inside WCPFC
  hs <- polys(pl(sf::st_difference(geom(high_seas), taken)))
  taken <- pl(sf::st_union(c(taken, as_mp(hs))))
  other <- polys(pl(sf::st_difference(geom(wcpfc), taken)))
  tail_zones <- list(
    zone(zone_id = "HS", zone_type = "high_seas", g = hs, site = "High seas (WCPFC)"),
    zone(zone_id = "OTHER", zone_type = "other_eez", g = other, site = "Other EEZs and land (WCPFC)")
  )

  zones <- dplyr::bind_rows(c(mon, ring, rest, tail_zones))
  zones <- sf::st_sf(zones, sf_column_name = "geometry")
  zones$area_km2 <- round(area_km2(sf::st_geometry(zones)), 1)
  zones <- dplyr::relocate(zones, area_km2, .before = geometry)

  # Checks: unique ids, no overlaps (sum of areas == area of union), tiles the WCPFC area
  stopifnot(!anyDuplicated(zones$zone_id))
  total <- sum(zones$area_km2)
  union_area <- area_km2(pl(sf::st_union(sf::st_geometry(zones))))
  stopifnot(abs(total - union_area) / union_area < 1e-4)
  stopifnot(abs(union_area - area_km2(geom(wcpfc))) / union_area < 1e-3)

  zones
}

# Writes an sf object to a GeoPackage and returns the path (for format = "file" targets)
write_gpkg <- function(x, path, layer) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  sf::st_write(x, path, layer = layer, delete_dsn = TRUE, quiet = TRUE)
  path
}
