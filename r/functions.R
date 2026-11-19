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

# ---- Analysis areas ---------------------------------------------------------------

# Builds the analysis areas: one row per area we report on, grouped in layers.
# Areas never overlap WITHIN a layer, but do ACROSS layers (a point in the Rose Atoll 10 km ring is
# also in American Samoa sector C, the American Samoa EEZ and the "US EEZs" region). So:
#   - totals per area: join each fishing record to every area it falls in, then group by area_id;
#   - shares (e.g. % of effort): only add up areas of the SAME layer.
#
# Layers:
#   monument   each new monument unit split into core (old layout: PIHMNM 2009 / PMNM 2006 / RAMNM)
#              and expansion (new - old: PIHMNM 2014 50-200 nm band / PMNM 2016)
#   buffer     rings outside each unit's current outer boundary (e.g. 0-10, 10-25, 25-50 km); rings of
#              neighbouring units don't overlap (smaller rings first) and never overlap a monument
#   eez        whole US Pacific EEZs (monuments and rings inside them included)
#   as_sector  whole American Samoa EEZ sectors (N, C, SE)
#   region     the study's US EEZs / high seas / other EEZs, together covering the WCPFC area
#
# Island holes are filled (land is ~27 km2 in total; avoids near-shore positions falling into gaps).
# Expansion pieces smaller than `sliver_km2` (boundary mismatches between sources) join the core.
# Geometry operations are planar in lon/lat (all layers split at +/-180 consistently); buffers are
# geodesic (local azimuthal equidistant projection per unit); areas use an equal-area projection.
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
  union_all <- function(gs) pl(sf::st_union(do.call(c, gs)))
  empty <- function(g) length(g) == 0 || all(sf::st_is_empty(g))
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
  area_row <- function(area_id, layer, area_type, name, g, ...) {
    sf::st_sf(area_id = area_id, layer = layer, area_type = area_type, name = name, ...,
              geometry = as_mp(g))
  }

  site_codes <- c(
    "Howland and Baker Islands" = "HB", "Kingman Reef and Palmyra Atoll" = "PK", "Rose Atoll" = "RA",
    "Jarvis Island" = "JV", "Johnston Atoll" = "JO", "Wake Island" = "WK", "Papahanaumokuakea" = "PM"
  )
  mnm_new$site_code <- unname(site_codes[mnm_new$site])
  stopifnot(!anyNA(mnm_new$site_code))

  # Layer: monument (core / expansion) -----------------------------------------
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
    attrs <- list(monument = u$monument, site_code = u$site_code)
    mon[[length(mon) + 1]] <- do.call(area_row, c(list(
      area_id = paste(u$monument, u$site_code, "core", sep = "-"), layer = "monument", area_type = "core",
      name = paste(u$site, "core"), g = core, in_old_layout = TRUE, established = min(o$estab_year)), attrs))
    if (!empty(expn)) {
      mon[[length(mon) + 1]] <- do.call(area_row, c(list(
        area_id = paste(u$monument, u$site_code, "expansion", sep = "-"), layer = "monument",
        area_type = "expansion", name = paste(u$site, "expansion"), g = expn,
        in_old_layout = FALSE, established = u$estab_year), attrs))
    }
  }
  monuments_all <- union_all(lapply(mon, sf::st_geometry))

  # Layer: buffer (rings outside each unit, smallest rings first) ----------------
  ring <- list()
  taken <- monuments_all
  bounds <- c(0, rings_km)
  for (k in seq_along(rings_km)) {
    for (i in seq_len(nrow(mnm_new))) {
      u <- mnm_new[i, ]
      r <- polys(pl(sf::st_difference(buffer_km(geom(u), rings_km[k]), taken)))
      if (empty(r) || sum(area_km2(r)) < 1) next
      ring[[length(ring) + 1]] <- area_row(
        area_id = sprintf("%s-%s-buf%02d", u$monument, u$site_code, rings_km[k]),
        layer = "buffer", area_type = sprintf("buffer_%02d_%02dkm", bounds[k], bounds[k + 1]),
        name = sprintf("%s %d-%d km", u$site, bounds[k], bounds[k + 1]), g = r,
        monument = u$monument, site_code = u$site_code
      )
      taken <- pl(sf::st_union(c(taken, as_mp(r))))
    }
  }

  # Layer: eez (whole US Pacific EEZs) -------------------------------------------
  e <- eez[eez$type == "eez", ]
  eez_rows <- lapply(seq_len(nrow(e)), function(i) area_row(
    area_id = paste0("EEZ-", e$eez_id[i]), layer = "eez", area_type = "eez",
    name = paste(e$territory[i], "EEZ"), g = geom(e[i, ]), eez_id = e$eez_id[i]
  ))

  # Layer: as_sector (whole American Samoa sectors) -------------------------------
  s <- eez[eez$type == "as_sector", ]
  sector_rows <- lapply(seq_len(nrow(s)), function(i) area_row(
    area_id = paste0("AS-", s$sector_id[i]), layer = "as_sector", area_type = "sector",
    name = paste("American Samoa", s$sector[i]), g = geom(s[i, ]), eez_id = "AS", sector_id = s$sector_id[i]
  ))

  # Layer: region (US EEZs / high seas / other EEZs, covering WCPFC) --------------
  us <- union_all(lapply(eez_rows, sf::st_geometry))
  hs <- polys(pl(sf::st_difference(geom(high_seas), us)))
  other <- polys(pl(sf::st_difference(geom(wcpfc), pl(sf::st_union(c(us, as_mp(hs)))))))
  region_rows <- list(
    area_row(area_id = "REGION-US", layer = "region", area_type = "us_eez",
             name = "US Pacific EEZs (study)", g = us),
    area_row(area_id = "REGION-HS", layer = "region", area_type = "high_seas",
             name = "High seas (WCPFC)", g = hs),
    area_row(area_id = "REGION-OTHER", layer = "region", area_type = "other_eez",
             name = "Other EEZs (WCPFC; incl. other US EEZs e.g. Guam, CNMI, and land)", g = other)
  )

  areas <- dplyr::bind_rows(c(mon, ring, eez_rows, sector_rows, region_rows))
  areas <- sf::st_sf(areas, sf_column_name = "geometry")
  areas$area_km2 <- round(area_km2(sf::st_geometry(areas)), 1)
  # gfwr preliminary analysis pulls: fine-grained layers at 0.01 deg, broad regions at 0.1 deg
  areas$gfwr_resolution <- ifelse(areas$area_type %in% c("high_seas", "other_eez"), "LOW", "HIGH")
  areas <- dplyr::relocate(areas, area_km2, gfwr_resolution, .before = geometry)

  # Checks: unique ids; no overlaps within a layer; buffers never overlap monuments;
  # the region layer covers the WCPFC area
  stopifnot(!anyDuplicated(areas$area_id))
  for (ly in unique(areas$layer)) {
    a <- areas[areas$layer == ly, ]
    u_area <- area_km2(pl(sf::st_union(sf::st_geometry(a))))
    if (abs(sum(a$area_km2) - u_area) / u_area > 1e-4) stop("areas overlap within layer ", ly)
  }
  mb <- areas[areas$layer %in% c("monument", "buffer"), ]
  stopifnot(abs(sum(mb$area_km2) - area_km2(pl(sf::st_union(sf::st_geometry(mb))))) / sum(mb$area_km2) < 1e-4)
  reg <- sum(areas$area_km2[areas$layer == "region"])
  stopifnot(abs(reg - area_km2(geom(wcpfc))) / reg < 1e-3)

  areas
}

# Writes an sf object to a GeoPackage and returns the path (for format = "file" targets)
write_gpkg <- function(x, path, layer) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  sf::st_write(x, path, layer = layer, delete_dsn = TRUE, quiet = TRUE)
  path
}
