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

Uploaded by [_targets_01_data_pull.R](../_targets_01_data_pull.R) to `emlab-gcp.pihc_mnm`:

| Table | 1 row = … | Built from |
|---|---|---|
| `zones` | one analysis area (see layers above) | `boundaries/zones_bq.gpkg` |
| `pihcmnm_ais_messages` | one cleaned AIS ping (drifting longliners and purse seiners, WCPFC, 2015 - Sep 2026) | `sql/pihcmnm_ais_messages.sql` |
| `pihcmnm_effort_by_area` | one vessel x area x month x reopening-dates flag: hours, fishing / no-score / gap hours, distance (incl. the `WCPFC` total and `REGION-OTHER`) | `sql/pihcmnm_effort_by_area.sql` |
| `pihcmnm_effort_grid` | one 0.1° cell x month x reopening-dates flag x vessel class x flag group x monument area: hours, fishing / no-score / gap hours, vessels | `sql/pihcmnm_effort_grid.sql` |
