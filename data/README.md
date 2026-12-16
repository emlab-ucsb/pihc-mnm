# pihc-mnm: Data Directory

Small, processed inputs that are versioned with the code. Raw source files and large outputs live in the
emLab Nextcloud project folder (`emlab/projects/current-projects/pihc-mnm/data/`), never in the repo.

All geodata here is WGS84 (EPSG:4326), longitude -180/180, matching GFW data and BigQuery `GEOGRAPHY`.

## Inputs

| File / Folder | Description | Built by | Raw source (Nextcloud `data/`) |
|---|---|---|---|
| [boundaries/mnm_old.gpkg](boundaries/mnm_old.gpkg) | Pre-expansion layout: Pacific Remote Islands MNM (2009), Rose Atoll MNM (2009), Papahānaumokuākea (2006). | [r/01_boundaries.R](../r/01_boundaries.R) | `mnm2009/` (2010 MPA Inventory, Stanford Earthworks) |
| [boundaries/mnm_new.gpkg](boundaries/mnm_new.gpkg) | Current layout: PIHMNM (5 units, 2014 expansion), Rose Atoll MNM, Papahānaumokuākea (2016 expansion). | [r/01_boundaries.R](../r/01_boundaries.R) | `mnm2026/` (NOAA OCM 2026) |
| [boundaries/eez.gpkg](boundaries/eez.gpkg) | The 7 US Pacific EEZs around the monuments: Hawaiʻi (`HI`), American Samoa (`AS`), Johnston (`JO`), Jarvis (`JV`), Howland & Baker (`HB`), Palmyra/Kingman (`PK`), Wake (`WK`, overlapping claim with the Marshall Islands) (`type = "eez"`). Also the American Samoa EEZ split into 3 sectors (`type = "as_sector"`): North (Swains), Central (Tutuila, Manu'a), South-east (Rose Atoll), following the red lines on the map from B. Peck shared by PIHC on 2026-10-27. | [r/01_boundaries.R](../r/01_boundaries.R) | `eez_v12_us/` (Marine Regions World EEZ v12, CC BY 4.0) |
| [boundaries/wcpfc.gpkg](boundaries/wcpfc.gpkg) | WCPFC Convention Area: 1 row (`rfb`, `name`, `area_km2`, `source_id`, `source`), stored as 2 parts split at ±180. East edge at 150°W north of 4°S and 130°W south of it. | [r/01_boundaries.R](../r/01_boundaries.R) | `wcpfc/` (FAO RFB areas of competence) |
| [boundaries/high_seas.gpkg](boundaries/high_seas.gpkg) | High seas inside the WCPFC Convention Area: 1 row (`name`, `mrgid`, `area_km2`, `source_id`, `source`), 16 parts, ~47.4 million km². Its edges match the EEZ file exactly (same Marine Regions boundaries). | [r/01_boundaries.R](../r/01_boundaries.R) | `high_seas/` (Marine Regions High Seas v2, global, CC BY 4.0) |
| [boundaries/zones_bq.gpkg](boundaries/zones_bq.gpkg) | **Analysis areas** (44 rows): one row per area we report on, in 5 layers (`monument`, `buffer`, `eez`, `as_sector`, `region`). Areas never overlap within a layer, but do across layers. No `REGION-OTHER` polygon (the AIS pings are already limited to WCPFC, so "other EEZs" is assigned by elimination). Local copy of the BigQuery `zones` table. | targets: `zones_file` in [_targets_01_data_pull.R](../_targets_01_data_pull.R) (`build_zones()` in [r/functions.R](../r/functions.R), without `wcpfc`) | `mnm_old`, `mnm_new`, `eez`, `high_seas` |
| [boundaries/zones.gpkg](boundaries/zones.gpkg) | **Frozen** analysis areas of the gfwr preliminary analysis (45 rows: the 44 above plus `REGION-OTHER`, built with the WCPFC polygon). Read by [_targets_00_gfwr_preliminary_analysis.R](../_targets_00_gfwr_preliminary_analysis.R). No longer rebuilt. | was `zones_file` in pipeline 01 (until 2026-11-24) | the files above + `wcpfc` |

### Boundary file columns

| Column | Description |
|---|---|
| `layout` | `old` or `new` |
| `monument` | `PIHMNM` / `PRIMNM` (Pacific Islands Heritage / Pacific Remote Islands), `RAMNM` (Rose Atoll), `PMNM` (Papahānaumokuākea) |
| `site` | Monument unit (e.g. `Wake Island`) or full monument name |
| `estab_year` | Year the boundary was established |
| `area_km2_source` | Area reported by the source |
| `area_km2` | Area computed on the sphere (s2) |
| `source_id` | Feature ID in the source (MPA Inventory `Site_ID` / NOAA `OBJECTID`) |
| `source` | Source dataset |

### EEZ file columns

| Column | Description |
|---|---|
| `type` | `eez` (full EEZ) or `as_sector` (American Samoa sector). Filter on it: the sectors overlap the `AS` EEZ row |
| `eez_id` | Short code (`HI`, `AS`, `JO`, `JV`, `HB`, `PK`, `WK`) |
| `sector_id`, `sector` | `N` North, `C` Central, `SE` South-east (`NA` for full EEZs) |
| `description` | How each sector is defined (`NA` for full EEZs) |
| `eez` | Marine Regions name |
| `territory` | Territory |
| `pol_type` | `200NM` or `Overlapping claim` (Wake) |
| `mrgid` | Marine Regions ID (the same ID GFW uses to tag EEZs) |
| `area_km2_source`, `area_km2`, `source_id`, `source` | As in the boundary files |

Note: Papahānaumokuākea (2016, in `mnm_new.gpkg`) and the Hawaiʻi EEZ cross the antimeridian and are stored as 2 parts split at ±180.

### Analysis areas (`zones_bq.gpkg`, and the frozen `zones.gpkg`)

| layer | rows | each row is |
|---|---|---|
| `monument` | 11 | a monument unit's **core** (old layout: PIHMNM 2009, PMNM 2006, RAMNM) or **expansion** (added area: PIHMNM 2014 50–200 nm band, PMNM 2016) |
| `buffer` | 21 | a 0–10 / 10–25 / 25–50 km ring outside a unit's current outer boundary |
| `eez` | 7 | a **whole** US Pacific EEZ (`HI`, `AS`, `JO`, `JV`, `HB`, `PK`, `WK`), monuments and rings inside included |
| `as_sector` | 3 | a **whole** American Samoa sector (`N`, `C`, `SE`), including any monument or ring parts inside it |
| `region` | 2 (`zones_bq.gpkg`) / 3 (`zones.gpkg`) | the study's US EEZs / high seas / other EEZs (incl. other US EEZs such as Guam and CNMI, and land), together covering the WCPFC area. `zones_bq.gpkg` has no `REGION-OTHER` polygon: in BigQuery, pings in neither `REGION-US` nor `REGION-HS` are `REGION-OTHER` |

**Rule:** a fishing record counts in every area it falls in (e.g. a point in the Rose Atoll 10 km ring is in `RAMNM-RA-buf10`, `AS-C`, `EEZ-AS` and `REGION-US`). Totals per area are always complete; **only add up or take shares among areas of the same layer.**

| Column | Description |
|---|---|
| `area_id` | e.g. `PIHMNM-JV-core`, `PIHMNM-JV-expansion`, `PIHMNM-JV-buf10`, `EEZ-JV`, `AS-C`, `REGION-HS` |
| `layer`, `area_type`, `name` | Layer, type within it (`core`, `expansion`, `buffer_00_10km`, …, `eez`, `sector`, `us_eez`, `high_seas`, `other_eez`) and a readable name |
| `monument`, `site_code` | Monument and unit (`HB`, `PK`, `RA`, `JV`, `JO`, `WK`, `PM`) for monument and buffer areas |
| `in_old_layout`, `established` | Monument areas only: core is in the old layout (year 2009/2006), expansion isn't (2014/2016) |
| `eez_id`, `sector_id` | For `eez` and `as_sector` areas |
| `area_km2` | Area (equal-area projection on the WGS84 ellipsoid; matches NOAA's monument figures) |
| `gfwr_resolution` | Resolution used by the gfwr preliminary analysis pipeline (`HIGH` 0.01°, or `LOW` 0.1° for high seas / other EEZs) |

Island holes are filled; expansion slivers < 100 km² (source boundary mismatches) are merged into the core; rings of neighbouring units don't overlap (smaller rings first).

## BigQuery

Built by [_targets_01_data_pull.R](../_targets_01_data_pull.R) in `emlab-gcp.pihc_mnm` (design and validation:
[notes/2026-12-15-sql-pipeline-plan.md](../notes/2026-12-15-sql-pipeline-plan.md)). **Frozen** tables are built only when
missing and never overwritten (`bq_build_once()`); GFW reprocesses voyages and identities over time, so they keep the
results reproducible.

| Table | 1 row = … | Built from |
|---|---|---|
| `zones` | one analysis area (see layers above) | `boundaries/zones_bq.gpkg` |
| `pihcmnm_ais_messages` | one cleaned AIS ping (drifting longliners and purse seiners, any flag, WCPFC, 2015 - Sep 2026) | `sql/pihcmnm_ais_messages.sql` |
| `pihcmnm_trips` | one GFW voyage (port to port) of a fleet vessel, built 2026-11-26; its voyage records feed `trips_base` | `sql/pihcmnm_trips.sql` |
| `pihcmnm_encounters` | one encounter x fleet vessel, partner of any class, with the published-event flag and the analysis areas | `sql/pihcmnm_encounters.sql` |
| `fleet_years` | one vessel (ssvid) x year in the AIS pings: flag, vessel class, engine power | `sql/fleet_years.sql` |
| `trips_base` | one voyage of the fleet with both port lookups (frozen: the voyages of `pihcmnm_trips`) | `sql/trips_base_frozen.sql` (`sql/trips_base.sql`: today's voyages, for a refresh) |
| `positions` | one AIS ping with its analysis area per layer, trip keys and grid cell (yearly partitions, clustered by flag and ssvid) | `sql/positions.sql` |
| `trips` | one trip: ports, times, coverage, distance, fishing | `sql/trips.sql` |
| `trip_effort_by_area` | one trip x area x open / closed status x reopening flag: hours, fishing hours, distance, first / last fishing | `sql/trip_effort_by_area.sql` |
| `monument_fishing` | one US vessel x monument area x trip x open / closed status with fishing | `sql/monument_fishing.sql` |
| `encounter_vessel_trips_frozen`, `vessel_identity_frozen` | frozen copies (bq load, 2026-12-14) of all trips of the encounter vessels and of the identity_core rows of the report vessels | former downloads (`sql/pihcmnm_encounter_vessel_trips.sql` rebuilds the first from today's voyages) |

Port columns: `departure_*` / `arrival_*` come from GFW's `named_anchorages` view (as `pihcmnm_trips`); `*_v2` from the
newer anchorage table `named_anchorages_v20260302` (used by the Pago Pago, US purse seine and encounter analyses).

## Downloads (`data/bq/`, gitignored)

Written by pipeline 01 (one SQL file each in `sql/`), read by pipelines 02 and 03. Pipelines 02 and 03 cut the
per-question trip, carrier and identity files from them in R ([r/functions_derived.R](../r/functions_derived.R)) into
`data/derived/`.

| File | 1 row = … |
|---|---|
| `effort_by_area_us.csv` | one US vessel x month x reopening flag x area (every layer, incl. the `WCPFC` total and `REGION-OTHER`): pings, hours, fishing / no-score / gap hours, distance |
| `effort_grid_us.csv.gz` | one 0.1° cell x month x reopening flag x vessel class x monument area: US fishing hours |
| `effort_grid_1deg_year_fleets.csv.gz` | one 1° cell x year x vessel class x flag group (all flags, WCPFC): fishing hours |
| `positions_by_year.csv` | one year x fleet (US / non-US) x gear: AIS positions analysed (from `fleet_years`) |
| `band_daily_2025.csv` | one US vessel x day x PIHMNM 50-200 nm band area (Apr 15 - Aug 15, 2025): fishing and total hours |
| `nz_longline_vessels_us.csv` | one US longliner x month south of 30°S: fishing hours |
| `monument_fishing_us.csv` | one US vessel x monument area x trip x open / closed status with fishing (from `monument_fishing`) |
| `monument_fishing_trips.csv` | one trip x monument area x status of those trips: fishing inside vs outside, conservative hours, coverage |
| `closed_fishing_pings_us.csv.gz` | one US position within 24 h of a case of fishing inside a closed monument area, with its distance to the boundary |
| `transits_by_area_us.csv` | one US vessel x monument or buffer area x trip: non-fishing presence (hours, distance, moving) |
| `transits_by_zone_us.csv` | one US vessel x class x zone (EEZ, sector, region): non-fishing presence |
| `transit_grid_us.csv.gz` | one 0.1° cell x year around the monument units: US non-fishing hours and vessels |
| `vessel_grid_us.csv` | one 0.1° cell around the monument units: distinct US vessels with fishing, 2015 - Sep 2026 |
| `trips.csv.gz` | one trip of `trips`: every trip of a US vessel, plus every trip arriving at or leaving Pago Pago and the trip before each arrival (any flag), with both port lookups and the previous / next trip |
| `trip_effort_by_area.csv.gz` | the `trip_effort_by_area` rows of those trips |
| `q2_pago_pago_trip_effort_grid.csv.gz` | one Pago Pago trip x month x 0.1° cell: fishing pings and hours |
| `encounters.csv` | one encounter x fleet vessel from `pihcmnm_encounters`, without encounters with fishing gear |
| `encounter_vessel_trips.csv` | one trip of an encounter vessel that the encounter analysis reads (containing an encounter, or a Pago Pago arrival) |
| `carrier_fleet_fishing_positions.csv.gz` | one fishing position of a fishing vessel on a trip with a carrier encounter |
| `vessel_identity.csv` | one identity_core period of a monument, transit or carrier vessel (frozen copy) |

## Report outputs

Pipeline 02 writes the report figures to `figures/report/` and the report tables (CSV) to `tables/report/`, named by
their number in the report (`fig_2.3_grid_map_longline.png`, `tab_E.1_rings_by_monument.csv`; `tab_3_us_ps_ports.csv`
is the unnumbered port list of Chapter 3). Renumbering the report means renaming these files in `_targets_02_report.R`.
Public comment figures keep their document numbers in `figures/public_comment/`.
