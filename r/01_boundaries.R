# Filter Marine National Monument and EEZ boundaries to the project's areas of interest
#
# Inputs (emLab Nextcloud, read-only; originals are kept):
#   <proj_dir>/data/mnm2009/MPA_Inventory_Sites_March_2010.fgb  (Stanford Earthworks, 2010 MPA inventory)
#   <proj_dir>/data/mnm2026/MarineNationalMonument.gpkg         (NOAA Office for Coastal Management, 2026)
#   <proj_dir>/data/eez_v12_us/World_EEZ_v12_US.gpkg            (Marine Regions World EEZ v12, US subset)
#   <proj_dir>/data/wcpfc/WCPFC_RFB_COMP.gpkg                     (FAO RFB areas of competence, WCPFC)
#   <proj_dir>/data/high_seas/High_Seas_v2.gpkg                   (Marine Regions High Seas v2, global)
#
# Outputs (repo):
#   data/boundaries/mnm_old.gpkg  - pre-expansion layout: PRIMNM 2009, RAMNM 2009, Papahanaumokuakea 2006
#   data/boundaries/mnm_new.gpkg  - current layout: PIHMNM (5 units, 2014 expansion), RAMNM, Papahanaumokuakea 2016
#   data/boundaries/eez_us_other.gpkg - US EEZs of Alaska, Guam, and the Northern Mariana Islands (map only for now)
#   data/boundaries/eez.gpkg      - the 7 US Pacific EEZs around the monuments (Hawaii, American Samoa, Johnston,
#                                   Jarvis, Howland & Baker, Palmyra/Kingman, Wake) (type = "eez"), plus the
#                                   American Samoa EEZ split into 3 sectors: North, Central, South-east (type = "as_sector")
#   data/boundaries/wcpfc.gpkg    - WCPFC Convention Area (1 row, 2 parts split at +/-180)
#   data/boundaries/high_seas.gpkg - high seas inside the WCPFC Convention Area (1 row)
#
# All are harmonised to the same columns and to WGS84 (EPSG:4326), the CRS of GFW data.
#
# Run: source ~/opt/R/4.6.1/env.sh && Rscript r/01_boundaries.R   (from the repo root)

stopifnot(getRversion() == "4.6.1")

suppressPackageStartupMessages({
  library(sf)
  library(dplyr)
})

proj_dir <- Sys.getenv("PIHC_PROJ_DIR", "/home/emlab/projects/current-projects/pihc-mnm")
out_dir  <- "data/boundaries"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

# ---- Old layout (2010 MPA inventory) ---------------------------------------
old_raw <- st_read(
  file.path(proj_dir, "data/mnm2009/MPA_Inventory_Sites_March_2010.fgb"),
  quiet = TRUE
)

old_ids <- c(
  MNM8 = "PRIMNM", # Pacific Remote Islands MNM (2009), predecessor of PIHMNM
  MNM6 = "RAMNM",  # Rose Atoll MNM (2009)
  MNM1 = "PMNM"    # Papahanaumokuakea MNM (2006, pre-2016 expansion)
)

mnm_old <- old_raw |>
  filter(Site_ID %in% names(old_ids)) |>
  transmute(
    layout     = "old",
    monument   = unname(old_ids[Site_ID]),
    site       = Site_Name,
    estab_year = as.integer(Estab_Yr),
    area_km2_source = Area_KM,
    source_id  = Site_ID,
    source     = "MPA Inventory Sites March 2010 (Stanford Earthworks qc867hr5185)"
  )

stopifnot(nrow(mnm_old) == length(old_ids))

# ---- New layout (NOAA 2026) -------------------------------------------------
new_raw <- st_read(
  file.path(proj_dir, "data/mnm2026/MarineNationalMonument.gpkg"),
  fid_column_name = "OBJECTID",
  quiet = TRUE
)

new_mon <- c(
  "Pacific Islands Heritage" = "PIHMNM",
  "Rose Atoll"               = "RAMNM",
  "Papahanaumokuakea"        = "PMNM"
)
new_year <- c(PIHMNM = 2014L, RAMNM = 2009L, PMNM = 2016L) # year of current boundary

mnm_new <- new_raw |>
  filter(monumentName %in% names(new_mon)) |>
  mutate(monument = unname(new_mon[monumentName])) |>
  transmute(
    layout     = "new",
    monument,
    site       = recode(siteName, "Johnson Atoll" = "Johnston Atoll"), # typo in NOAA source
    estab_year = unname(new_year[monument]),
    area_km2_source = squareKilometer,
    source_id  = as.character(OBJECTID),
    source     = "NOAA OCM Marine National Monuments 2026 (InPort 67101)"
  )

stopifnot(nrow(mnm_new) == 7) # 5 PIHMNM units + Rose Atoll + Papahanaumokuakea

# ---- US Pacific EEZs (Marine Regions World EEZ v12) -------------------------
eez_raw <- st_read(
  file.path(proj_dir, "data/eez_v12_us/World_EEZ_v12_US.gpkg"),
  layer = "eez",
  quiet = TRUE
)

eez_ids <- c( # Marine Regions MRGID = short code (also the EEZ ID used in GFW region tags)
  "8453" = "HI", # Hawaii
  "8444" = "AS", # American Samoa
  "8452" = "JO", # Johnston Atoll
  "8442" = "JV", # Jarvis Island
  "8451" = "HB", # Howland and Baker Islands
  "8443" = "PK", # Palmyra Atoll (incl. Kingman Reef)
  "8319" = "WK"  # Wake Island (overlapping claim: United States / Marshall Islands)
)

eez <- eez_raw |>
  filter(as.character(mrgid) %in% names(eez_ids)) |>
  transmute(
    type       = "eez",
    eez_id     = unname(eez_ids[as.character(mrgid)]),
    sector_id  = NA_character_,
    sector     = NA_character_,
    description = NA_character_,
    eez        = geoname,
    territory  = territory1,
    pol_type,
    mrgid      = as.integer(mrgid),
    area_km2_source = area_km2,
    source_id  = as.character(mrgid),
    source     = "Marine Regions World EEZ v12 (doi:10.14284/632)"
  )

stopifnot(nrow(eez) == length(eez_ids))

# ---- American Samoa EEZ sectors ---------------------------------------------
# Follows the red lines drawn by Brian Peck (Puipui Measina) on the map shared by PIHC on 2026-10-27
# (email "EmLab question on American Samoa EEZ"); agreed on 2026-10-28 to use the red lines only.
#   - North / rest: straight line between two vertices of the EEZ boundary,
#       west end ~ (-170.543, -12.611), east end ~ (-168.466, -11.731)
#   - Central / South-east: meridian at the western edge of Rose Atoll MNM (~ -169.012),
#       from the North line down to the southern EEZ boundary
# Endpoints are snapped to the actual EEZ / RAMNM coordinates, not traced from the image.
# The lines are straight in lon/lat (as drawn on the map), so the split is done in planar mode.
split_as_sectors <- function(as_eez, ramnm) {
  old_s2 <- sf_use_s2(FALSE)
  on.exit(suppressMessages(sf_use_s2(old_s2)))

  eez_xy <- unique(st_coordinates(as_eez)[, c("X", "Y")])
  snap <- function(x, y) eez_xy[which.min((eez_xy[, "X"] - x)^2 + (eez_xy[, "Y"] - y)^2), ]
  north_w <- snap(-170.543, -12.611)
  north_e <- snap(-168.466, -11.731)
  ramnm_west <- unname(st_bbox(ramnm)["xmin"])

  # Half-planes, extended past the EEZ (both North-line ends are boundary vertices where the EEZ
  # turns, so the extension stays outside it)
  slope <- unname((north_e["Y"] - north_w["Y"]) / (north_e["X"] - north_w["X"]))
  y_at <- function(x) unname(north_w["Y"] + slope * (x - north_w["X"]))
  x_min <- -176; x_max <- -163; y_top <- -8; y_bot <- -19
  north_cut <- st_sfc(st_polygon(list(rbind(
    c(x_min, y_at(x_min)), c(x_max, y_at(x_max)), c(x_max, y_top), c(x_min, y_top), c(x_min, y_at(x_min))
  ))), crs = st_crs(as_eez))
  east_cut <- st_sfc(st_polygon(list(rbind(
    c(ramnm_west, y_bot), c(x_max, y_bot), c(x_max, y_top), c(ramnm_west, y_top), c(ramnm_west, y_bot)
  ))), crs = st_crs(as_eez))

  g <- st_geometry(as_eez)
  rest <- suppressMessages(st_difference(g, north_cut))
  geoms <- suppressMessages(c(
    st_intersection(g, north_cut),
    st_difference(rest, east_cut),
    st_intersection(rest, east_cut)
  ))

  message(sprintf("AS sectors: North line (%.3f, %.3f) -> (%.3f, %.3f); RAMNM west edge %.3f",
                  north_w["X"], north_w["Y"], north_e["X"], north_e["Y"], ramnm_west))

  sectors <- as_eez[rep(1, 3), ]
  st_geometry(sectors) <- st_cast(st_set_crs(geoms, st_crs(as_eez)), "MULTIPOLYGON")
  sectors |>
    mutate(
      type        = "as_sector",
      sector_id   = c("N", "C", "SE"),
      sector      = c("North", "Central", "South-east"),
      description = c(
        "North of the line between EEZ vertices (-170.543, -12.611) and (-168.466, -11.731); includes Swains Island",
        "South of the North line and west of the Rose Atoll MNM western edge; includes Tutuila and Manu'a",
        "South of the North line and east of the Rose Atoll MNM western edge; includes Rose Atoll MNM"
      ),
      area_km2_source = NA_real_,
      source_id   = paste0(source_id, "-", sector_id),
      source      = paste0(source, "; split by emLab following B. Peck map (PIHC, 2026-10-27)")
    )
}

as_sectors <- split_as_sectors(
  as_eez = filter(eez, eez_id == "AS"),
  ramnm  = filter(mnm_new, monument == "RAMNM")
)
eez <- rbind(eez, as_sectors)
row.names(eez) <- NULL

# ---- WCPFC Convention Area (FAO) ---------------------------------------------
wcpfc_raw <- st_read(file.path(proj_dir, "data/wcpfc/WCPFC_RFB_COMP.gpkg"), layer = "wcpfc", quiet = TRUE)
stopifnot(nrow(wcpfc_raw) == 2, all(wcpfc_raw$RFB == "WCPFC"))

wcpfc <- wcpfc_raw |>
  summarise(
    rfb = "WCPFC",
    name = "Western and Central Pacific Fisheries Commission Convention Area",
    source_id = paste(OBJECTID, collapse = ","),
    source = "FAO RFB areas of competence (fifao:RFB_COMP)",
    do_union = FALSE
  ) |>
  st_cast("MULTIPOLYGON")

# ---- High seas within the WCPFC area (Marine Regions High Seas v2) -----------
hs_raw <- st_read(file.path(proj_dir, "data/high_seas/High_Seas_v2.gpkg"), layer = "high_seas", quiet = TRUE)
stopifnot(nrow(hs_raw) == 1)

high_seas <- local({
  suppressMessages(sf_use_s2(FALSE)); on.exit(suppressMessages(sf_use_s2(TRUE)))
  g <- suppressMessages(st_intersection(
    st_make_valid(st_geometry(hs_raw)),
    st_make_valid(st_transform(st_geometry(wcpfc), st_crs(hs_raw)))
  ))
  st_sf(
    name = "High seas within the WCPFC Convention Area",
    mrgid = as.integer(hs_raw$mrgid),
    area_km2_source = NA_real_, # source area is global
    source_id = as.character(hs_raw$mrgid),
    source = "Marine Regions High Seas v2 (2024), clipped to the FAO WCPFC Convention Area",
    geometry = st_cast(st_collection_extract(g, "POLYGON"), "MULTIPOLYGON")
  )
})

# ---- Harmonise and write ----------------------------------------------------
# Papahanaumokuakea (2016) crosses the antimeridian and is stored as 2 parts split at +/-180.
# st_make_valid() under s2 merges them into one spherical polygon whose -180/180 edge renders as a
# band across the whole map in planar tools, so validate in planar mode to keep the split.
# Areas are computed on the sphere (s2) from a temporary s2-repaired copy (s2 is stricter than
# GEOS about self-intersections), while the stored geometry stays planar-valid.
tidy <- function(x) {
  x <- st_transform(x, 4326)
  area_km2 <- as.numeric(st_area(st_make_valid(st_geometry(x)))) / 1e6 # s2 on
  suppressMessages(sf_use_s2(FALSE))
  x <- st_make_valid(x)
  suppressMessages(sf_use_s2(TRUE))
  x |>
    st_set_geometry("geometry") |>
    mutate(area_km2 = area_km2, .before = source_id)
}

mnm_old <- tidy(mnm_old)
mnm_new <- tidy(mnm_new)
eez     <- tidy(eez)
wcpfc   <- tidy(wcpfc)
high_seas <- tidy(high_seas)

# Sanity checks: the AS sectors tile the AS EEZ, and Rose Atoll MNM falls in the South-east sector
as_area <- eez$area_km2[eez$type == "eez" & eez$eez_id == "AS"]
stopifnot(abs(sum(eez$area_km2[eez$type == "as_sector"]) - as_area) / as_area < 1e-3)
local({
  suppressMessages(sf_use_s2(FALSE)); on.exit(suppressMessages(sf_use_s2(TRUE)))
  rose <- suppressWarnings(st_point_on_surface(st_geometry(filter(mnm_new, monument == "RAMNM"))))
  sec <- filter(eez, type == "as_sector")
  stopifnot(sec$sector_id[suppressMessages(st_within(rose, sec))[[1]]] == "SE")
})

# ---- Other US EEZs in the WCPFC Convention Area (Alaska, Guam, Northern Mariana Islands) --------------------
# Same source as the study EEZs. Drawn as US EEZs on the study area map; to be added to the analysis areas at the
# next full rerun (until then they are counted with the other EEZs)
eez_us_other <- eez_raw |>
  filter(mrgid %in% c(8463, 48957, 48980)) |> # Alaska, Guam, Northern Mariana Islands
  select(mrgid, geoname, territory1)
stopifnot(nrow(eez_us_other) == 3)

st_write(mnm_old, file.path(out_dir, "mnm_old.gpkg"), layer = "mnm_old", delete_dsn = TRUE, quiet = TRUE)
st_write(mnm_new, file.path(out_dir, "mnm_new.gpkg"), layer = "mnm_new", delete_dsn = TRUE, quiet = TRUE)
st_write(eez,     file.path(out_dir, "eez.gpkg"),     layer = "eez",     delete_dsn = TRUE, quiet = TRUE)
st_write(wcpfc,   file.path(out_dir, "wcpfc.gpkg"),   layer = "wcpfc",   delete_dsn = TRUE, quiet = TRUE)
st_write(high_seas, file.path(out_dir, "high_seas.gpkg"), layer = "high_seas", delete_dsn = TRUE, quiet = TRUE)
st_write(eez_us_other, file.path(out_dir, "eez_us_other.gpkg"), layer = "eez_us_other", delete_dsn = TRUE, quiet = TRUE)

print(st_drop_geometry(mnm_old))
print(st_drop_geometry(mnm_new))
print(st_drop_geometry(eez))
print(st_drop_geometry(wcpfc))
print(st_drop_geometry(high_seas))
