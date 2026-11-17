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
| [boundaries/zones.gpkg](boundaries/zones.gpkg) | **Exclusive analysis zones** (41 rows, no overlaps, no gaps) covering the WCPFC area: monument core/expansion, 10/25/50 km buffer rings, rest of each US EEZ (American Samoa by sector), high seas, other EEZs. Local copy of the BigQuery `zones` table. | targets: `zones_file` in [_targets_01_data_pull.R](../_targets_01_data_pull.R) (`build_zones()` in [r/functions.R](../r/functions.R)) | built from the files above |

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

### Zones file columns

| Column | Description |
|---|---|
| `zone_id` | e.g. `PIHMNM-JV-core`, `PIHMNM-JV-exp`, `PIHMNM-JV-buf10`, `EEZ-HI`, `EEZ-AS-SE`, `HS`, `OTHER` |
| `zone_type` | `monument_core`, `monument_expansion`, `buffer_00_10km`, `buffer_10_25km`, `buffer_25_50km`, `eez_rest`, `as_sector_rest`, `high_seas`, `other_eez` |
| `in_old_layout`, `in_new_layout` | Monument zones only: core is in both layouts; expansion only in the new one |
| `established` | Monument zones only: year of the boundary (core 2009/2006, expansion 2014/2016) |
| `monument`, `site`, `site_code` | Monument and unit (`HB`, `PK`, `RA`, `JV`, `JO`, `WK`, `PM`) for monument and buffer zones |
| `eez_id`, `sector_id` | For `eez_rest` / `as_sector_rest` zones |
| `area_km2` | Area (equal-area projection on the WGS84 ellipsoid; matches NOAA's reported monument areas) |

Priority when building (highest first): monument core/expansion > buffer rings (smallest first) > rest of US EEZ > high seas > other EEZs. Island holes are filled; expansion slivers < 100 km² are merged into the core.

## BigQuery

Uploaded by [_targets_01_data_pull.R](../_targets_01_data_pull.R) to `emlab-gcp.pihc_mnm`:

| Table | 1 row = … | Built from |
|---|---|---|
| `zones` | one exclusive analysis zone | `boundaries/zones.gpkg` |
