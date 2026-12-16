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

# Runs `sql` and saves the result to bq_project.bq_dataset.bq_table_name (as in the bwbs pipeline): dry-run first and
# stop above `max_gb`, then log the billed GB (the dry run is an upper bound; clustering prunes the US-only queries).
# Returns the table metadata so targets can detect changes.
run_gfw_query_and_save_table <- function(sql, bq_table_name, bq_dataset, billing_project, bq_project, max_gb = Inf) {
  bq_dry_run_check(sql, billing_project, max_gb = max_gb)
  dest <- bigrquery::bq_table(bq_project, bq_dataset, bq_table_name)
  job <- bigrquery::bq_perform_query(sql, billing = billing_project, destination_table = dest,
                                     write_disposition = "WRITE_TRUNCATE")
  bigrquery::bq_job_wait(job, quiet = TRUE)
  message(sprintf("Billed: %.2f GB (%s)",
                  as.numeric(bigrquery::bq_job_meta(job)$statistics$query$totalBytesBilled) / 1e9, bq_table_name))
  bigrquery::bq_table_meta(dest)
}

# Run a query and write its result to a CSV (.csv.gz compressed): dry-run first and stop above `max_gb`. Logs the billed GB.
download_query_to_csv <- function(sql, path, billing_project, max_gb = 50) {
  bq_dry_run_check(sql, billing_project, max_gb = max_gb)
  job <- bigrquery::bq_perform_query(sql, billing = billing_project)
  bigrquery::bq_job_wait(job, quiet = TRUE)
  meta <- bigrquery::bq_job_meta(job)
  # billed bytes (the dry run is an upper bound; clustering on flag prunes the US-only queries)
  message(sprintf("Billed: %.2f GB (%s)", as.numeric(meta$statistics$query$totalBytesBilled) / 1e9, basename(path)))
  tb <- bigrquery::as_bq_table(meta$configuration$query$destinationTable)
  d <- bigrquery::bq_table_download(tb, n_max = Inf, bigint = "numeric", quiet = TRUE)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  readr::write_csv(d, path)
  path
}

# Create the BigQuery dataset if it does not exist. Returns the dataset id.
bq_ensure_dataset <- function(bq_project, bq_dataset, location = "US") {
  ds <- bigrquery::bq_dataset(bq_project, bq_dataset)
  if (!bigrquery::bq_dataset_exists(ds)) bigrquery::bq_dataset_create(ds, location = location)
  paste(bq_project, bq_dataset, sep = ".")
}

# Frozen tables: return the metadata of bq_project.bq_dataset.table when it already exists, and evaluate `build` (the
# query that makes it) only when it does not. So a new targets store, or a changed SQL, never rebuilds or overwrites a
# built table; to rebuild one on purpose, delete it in BigQuery first, then tar_invalidate() its target.
bq_build_once <- function(bq_project, bq_dataset, table, build) {
  tb <- bigrquery::bq_table(bq_project, bq_dataset, table)
  if (bigrquery::bq_table_exists(tb)) return(bigrquery::bq_table_meta(tb))
  build
}

# ---- BigQuery: build a large partitioned table in date chunks ----------------

# Adapted from ocean-ghg r/functions.R (create_bq_partitioned_table_in_chunks). Runs `sql_template`
# once per date chunk ("year" or "month"), filling {date_start} / {date_end} (quoted dates) plus any
# `sql_params`. The first chunk creates the table (CREATE OR REPLACE ... PARTITION BY ... CLUSTER BY
# ... AS), the next ones append (INSERT INTO). Each chunk is one job: it either lands whole or not.
#
# No cost caps (final pipeline runs are launched deliberately). Every chunk is dry-run first and the
# estimated scan of each one and the total are printed to the log; billed GB are printed as each
# chunk finishes.
# Resume (`resume = TRUE`): with the table already there, chunks that already have partitions in
# the table are skipped and only the missing ones are appended. A chunk is one job, so it is either
# fully in the table or not at all. This finishes an interrupted build without paying again for
# the chunks already done, and makes a re-run of a complete table cost only the partition listing.
# Use it only for the SAME SQL: with a changed SQL it would mix versions (delete the table to
# rebuild). Before resuming after a crash, make sure no chunk job is still running in BigQuery
# (it would be inserted twice). Default FALSE: the table is rebuilt from scratch.
# Returns the table metadata, for targets.
create_bq_partitioned_table_in_chunks <- function(
  sql_template,
  date_start,
  date_end,
  bq_project,
  bq_dataset,
  bq_table_name,
  partition_by,
  cluster_by,
  billing_project,
  chunk_by = "year",
  sql_params = list(),
  resume = FALSE
) {
  clean_start <- as.Date(gsub("'", "", date_start))
  clean_end <- as.Date(gsub("'", "", date_end))
  stopifnot(chunk_by %in% c("month", "year"), clean_start <= clean_end)

  floor_date <- function(d) as.Date(format(d, if (chunk_by == "year") "%Y-01-01" else "%Y-%m-01"))
  chunk_starts <- seq.Date(floor_date(clean_start), floor_date(clean_end), by = chunk_by)
  chunk_starts[1] <- clean_start
  chunk_ends <- vapply(seq_along(chunk_starts), function(i) {
    next_start <- seq.Date(floor_date(chunk_starts[i]), by = chunk_by, length.out = 2)[2]
    as.character(min(next_start - 1, clean_end))
  }, character(1))
  chunk_ends <- as.Date(chunk_ends)

  full_table_name <- sprintf("`%s.%s.%s`", bq_project, bq_dataset, bq_table_name)
  dest <- bigrquery::bq_table(bq_project, bq_dataset, bq_table_name)

  chunk_sql <- function(i) {
    do.call(glue::glue, c(
      list(sql_template),
      sql_params,
      list(
        date_start = paste0("'", chunk_starts[i], "'"),
        date_end = paste0("'", chunk_ends[i], "'")
      )
    ))
  }

  # Chunks to run (resume: skip chunks whose dates already have partitions in the table)
  todo <- seq_along(chunk_starts)
  table_exists <- bigrquery::bq_table_exists(dest)
  if (resume && table_exists) {
    parts <- bigrquery::bq_table_download(bigrquery::bq_project_query(
      billing_project,
      sprintf(
        "SELECT partition_id FROM `%s.%s.INFORMATION_SCHEMA.PARTITIONS` WHERE table_name = '%s'",
        bq_project, bq_dataset, bq_table_name
      )
    ))$partition_id
    done_days <- as.Date(parts[grepl("^[0-9]{8}$", parts)], format = "%Y%m%d")
    has_data <- vapply(seq_along(chunk_starts), function(i) {
      any(done_days >= chunk_starts[i] & done_days <= chunk_ends[i])
    }, logical(1))
    todo <- which(!has_data)
    message(sprintf("Resume: %d of %d chunks already in %s, %d to run",
                    sum(has_data), length(has_data), full_table_name, length(todo)))
  }
  if (length(todo) == 0) return(bigrquery::bq_table_meta(dest))

  # The first chunk run creates the table unless we are appending to an existing one (resume)
  create_first <- !(resume && table_exists)
  full_sql <- function(i, k) {
    if (k == 1 && create_first) {
      sprintf("CREATE OR REPLACE TABLE %s PARTITION BY %s CLUSTER BY %s AS %s",
              full_table_name, partition_by, cluster_by, chunk_sql(i))
    } else {
      sprintf("INSERT INTO %s %s", full_table_name, chunk_sql(i))
    }
  }

  # Dry-run every chunk first and log the estimates (no cap). INSERT chunks are dry-run as plain
  # SELECTs (the table may not exist yet); the scan is the same.
  gb <- vapply(todo, function(i) {
    as.numeric(bigrquery::bq_perform_query_dry_run(
      chunk_sql(i), billing = billing_project, use_legacy_sql = FALSE
    )) / 1e9
  }, numeric(1))
  for (k in seq_along(todo)) {
    message(sprintf("Dry run %s to %s: %.1f GB", chunk_starts[todo[k]], chunk_ends[todo[k]], gb[k]))
  }
  message(sprintf("Dry run total: %.1f GB (%d chunks)", sum(gb), length(todo)))

  billed <- 0
  for (k in seq_along(todo)) {
    i <- todo[k]
    message(sprintf("Running %s to %s (%d/%d)", chunk_starts[i], chunk_ends[i], k, length(todo)))
    job <- bigrquery::bq_perform_query(full_sql(i, k), billing = billing_project)
    bigrquery::bq_job_wait(job, quiet = TRUE)
    b <- as.numeric(bigrquery::bq_job_meta(job)$statistics$query$totalBytesBilled) / 1e9
    billed <- billed + b
    message(sprintf("Done %s to %s: billed %.1f GB (running total %.1f GB)",
                    chunk_starts[i], chunk_ends[i], b, billed))
  }

  bigrquery::bq_table_meta(dest)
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
#   region     the study's US EEZs / high seas / other EEZs, together covering the WCPFC area.
#              Without `wcpfc` (wcpfc = NULL, used for the BigQuery zones): only US EEZs and high
#              seas. "Other EEZs" is then assigned by elimination, since every AIS ping is already
#              inside WCPFC (GFW region tag), and the WCPFC coverage check is skipped.
#
# Island holes are filled (land is ~27 km2 in total; avoids near-shore positions falling into gaps).
# Expansion pieces smaller than `sliver_km2` (boundary mismatches between sources) join the core.
# Geometry operations are planar in lon/lat (all layers split at +/-180 consistently); buffers are
# geodesic (local azimuthal equidistant projection per unit); areas use an equal-area projection.
build_zones <- function(mnm_old, mnm_new, eez, high_seas, wcpfc = NULL,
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
  region_rows <- list(
    area_row(area_id = "REGION-US", layer = "region", area_type = "us_eez",
             name = "US Pacific EEZs (study)", g = us),
    area_row(area_id = "REGION-HS", layer = "region", area_type = "high_seas",
             name = "High seas (WCPFC)", g = hs)
  )
  if (!is.null(wcpfc)) {
    other <- polys(pl(sf::st_difference(geom(wcpfc), pl(sf::st_union(c(us, as_mp(hs)))))))
    region_rows[[3]] <- area_row(
      area_id = "REGION-OTHER", layer = "region", area_type = "other_eez",
      name = "Other EEZs (WCPFC; incl. other US EEZs e.g. Guam, CNMI, and land)", g = other
    )
  }

  areas <- dplyr::bind_rows(c(mon, ring, eez_rows, sector_rows, region_rows))
  areas <- sf::st_sf(areas, sf_column_name = "geometry")
  areas$area_km2 <- round(area_km2(sf::st_geometry(areas)), 1)
  # gfwr preliminary analysis pulls: fine-grained layers at 0.01 deg, broad regions at 0.1 deg
  areas$gfwr_resolution <- ifelse(areas$area_type %in% c("high_seas", "other_eez"), "LOW", "HIGH")
  areas <- dplyr::relocate(areas, area_km2, gfwr_resolution, .before = geometry)

  # Checks: unique ids; no overlaps within a layer; buffers never overlap monuments;
  # the region layer covers the WCPFC area (only when wcpfc is given)
  stopifnot(!anyDuplicated(areas$area_id))
  for (ly in unique(areas$layer)) {
    a <- areas[areas$layer == ly, ]
    u_area <- area_km2(pl(sf::st_union(sf::st_geometry(a))))
    if (abs(sum(a$area_km2) - u_area) / u_area > 1e-4) stop("areas overlap within layer ", ly)
  }
  mb <- areas[areas$layer %in% c("monument", "buffer"), ]
  stopifnot(abs(sum(mb$area_km2) - area_km2(pl(sf::st_union(sf::st_geometry(mb))))) / sum(mb$area_km2) < 1e-4)
  if (!is.null(wcpfc)) {
    reg <- sum(areas$area_km2[areas$layer == "region"])
    stopifnot(abs(reg - area_km2(geom(wcpfc))) / reg < 1e-3)
  }

  areas
}

# Writes an sf object to a GeoPackage and returns the path (for format = "file" targets)
write_gpkg <- function(x, path, layer) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  sf::st_write(x, path, layer = layer, delete_dsn = TRUE, quiet = TRUE)
  path
}
