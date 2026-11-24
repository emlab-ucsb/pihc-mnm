# Effort queries A (by area) and B (grid): design notes

Two aggregated tables built from the AIS ping table (`pihc_mnm.pihcmnm_ais_messages`) in
`_targets_01_data_pull.R`, first to replicate the gfwr preliminary analysis as a benchmark, then
for Q1-Q4. Decided 2026-11-24.

## Why aggregation queries, not a ping table with areas

A copy of the 951M pings with area columns would be a second ~134 GB table we do not need. The
pings are joined to the zones (`ST_COVERS`) inside each aggregation query and only the small
aggregated results are stored. Each query reads only our ping table (~110-120 GB, ~$0.70), so it
is cheap to rebuild: one query each (`run_gfw_query_and_save_table()`, as in bwbs), no chunks,
no "never" cue.

## A. `sql/pihcmnm_effort_by_area.sql` -> `pihcmnm_effort_by_area`

- One row per vessel (ssvid) x area x month x reopening-dates flag, with flag and vessel class.
- pings, hours (presence), fishing_pings / fishing_hours (nnet_score > 0.5; GFW publishes it as
  0/1), no_score_hours (NULL score), gap_hours (pings after an AIS gap > 12 h), distance_nm and
  fishing_distance_nm. Non-fishing hours / distance (transits) = total - fishing - no score.
- Areas: all 44 zones (layers monument, buffer, eez, as_sector, region), plus `WCPFC` (layer
  `total`, all pings, denominator for shares) and `REGION-OTHER` by elimination (WCPFC - US EEZs -
  high seas: every ping is already inside WCPFC, so no polygon is needed).
- Vessel counts are computed in R as distinct ssvid (e.g. fishing_hours > 0), for any period.
- Caveats: non-fishing hours include time in port / at anchor (large in the AS and HI EEZs);
  gap_hours inflate presence.

## B. `sql/pihcmnm_effort_grid.sql` -> `pihcmnm_effort_grid`

- One row per 0.1 degree cell x month x reopening-dates flag x vessel class x flag group
  (USA / foreign / unknown) x monument area (NULL outside monuments).
- pings, hours, fishing_hours, no_score_hours, gap_hours, vessels (per row only: not additive).
- Months (not years) so the preliminary map periods can be rebuilt exactly: Johnston / Jarvis
  closed = 2015-2024 + Jan-Mar 2025 vs the 2025 window; Papahanaumokuakea before = Jan 2015 -
  Aug 2016 vs after. The monument column gives the "red" cells (fishing inside the reopened band).
- Larger table: kept in BigQuery, subsets downloaded per figure.

## Shared definitions

- Months in UTC (as GFW). Reopening-dates flag: the ping's date in Honolulu time is within Apr 25 -
  Aug 8 of ANY year (2025 reopening + the same window in other years); April and August are split.
- One area per ping and layer: a ping exactly on a shared border of two areas of the same layer goes
  to the smaller area_id (ping key `ssvid, seg_id, timestamp`; BigQuery does not allow float
  columns such as lat/lon in a window PARTITION BY).
- Parameters (targets): `fishing_score_threshold` 0.5, `gap_hours` 12, `pixel_size` 0.1,
  `reopening_dates`.

## Grid cells: floating-point binning and exact cell keys

Cells are identified by their lower-left corner, computed as in the ocean-ghg gridded queries with
a temp function: `CREATE TEMP FUNCTION pixel_size() AS ({pixel_size});`. Plain
`FLOOR(lon / pixel_size()) * pixel_size()` has two floating-point problems at 0.1 degree:

1. **Float tails in the result**: e.g. `123 * 0.1 = 12.300000000000001`. Within one table every
   cell is computed the same way, so grouping is consistent, but cells do not match exactly when
   joined to another grid (e.g. the preliminary bins, or another table binned differently).
2. **Pings exactly on a cell edge go to the cell below**: `12.3 / 0.1 = 122.99999999999999`, so
   `FLOOR` gives 122 and the ping lands in 12.2 instead of 12.3. Rare, but AIS positions do fall
   on round values.

**How the shared repos handle it**

- ocean-ghg (`daily_gridded_emissions_by_vessel.sql`, `monthly_spatial_vessel_emissions_by_receiver_type.sql`),
  ocean-ghg-bwbs (`bwbs_spatial_emissions.sql`), ocean-ghg-ct-ers and proj-ocean-ghg-port-loitering:
  plain `FLOOR(x / pixel_size()) * pixel_size()`, no rounding; maps drawn with `geom_tile()` /
  `geom_raster()`, which do not care about the tails. Neither issue is handled.
- s1_ratios_rf: `CAST(FLOOR(x / pixel_size()) * pixel_size() AS INT64)` (e.g. `rf_model_features.sql`,
  `marine_mask.sql`, and `CAST(lon_bin AS INT64)` in its join keys), "so the (lon_bin, lat_bin)
  join lines up exactly". This works only because its pixel size is **1 degree**
  (`dark_fleet_model_gridded_pixel_size = 1`): bins are whole numbers. At 0.1 degree an INT64 cast
  would merge ten cells into one. It solves problem 1, not problem 2.
- gfwr preliminary analysis (R): `floor(round(lon * 10, 6)) / 10`: rounds before flooring, which
  solves problem 2.

**How it is solved here** (`sql/pihcmnm_effort_grid.sql`):

```sql
ROUND(FLOOR(ROUND(lon / pixel_size(), 6)) * pixel_size(), 6) AS lon_bin
```

- The inner `ROUND(..., 6)` fixes problem 2 (same idea as the preliminary R code).
- The outer `ROUND(..., 6)` fixes problem 1: cells are exact keys, matching across tables and in R
  (round the other side the same way, e.g. `round(x, 6)`), at any pixel size.
- Checked in BigQuery (2026-11-24, literals only): `x = 0.3` -> plain 0.2 (wrong cell), ours 0.3;
  `x = -170.7` -> plain -170.70000000000001705 (not equal to -170.7), ours -170.69999999999998863
  (exactly the stored value of -170.7); 12.34, -0.05, 179.95, -179.95, -14.27 -> same cells.
- Alternative (same effect, s1_ratios_rf idea adapted to non-integer pixels): an integer cell index
  `CAST(FLOOR(ROUND(lon / pixel_size(), 6)) AS INT64)`, with the coordinate computed when plotting.
  Not used, to keep the ocean-ghg column style (`lon_bin` / `lat_bin` in degrees).

## Built (2026-11-24)

`tar_make()` in 2m 19s, exit 0 (single queries, no resource-limit problem). Log:
`~/scratch/tmp/effort_build.log`.

- `zones`: 44 rows. Local copy `data/boundaries/zones_bq.gpkg`.
- `pihcmnm_effort_by_area` (A): 750,637 rows, 0.10 GB (46 s).
- `pihcmnm_effort_grid` (B): 24,455,282 rows, 2.48 GB (15 s).

Checks:
- Totals identical in A (`WCPFC` rows), B and the ping table: 950,880,622 pings, 94.56 M hours,
  49.57 M fishing hours (1.98 M no-score hours, 7.80 M gap hours).
- Region layer = WCPFC total. Fishing hours: REGION-HS 52.7%, REGION-OTHER 45.2%, REGION-US 2.1%.
  EEZ layer = REGION-US (48.8 M pings).
- Benchmark, 2025 reopening (Apr 25 - Aug 8), US fishing in the PIHMNM 50-200 nm band:
  BigQuery 1,164.7 h / 12 vessels (Johnston 1,139.7 h, 11 longliners; Jarvis 25.0 h, 1 longliner;
  0 purse seiners fishing) vs preliminary gfwr 1,168 h / 12 (1,143 / 11 and 25 / 1). Same window in
  earlier years: at most 24.8 h a year (2018-2024), none 2015-2017, as in the preliminary analysis.
  A US purse seiner crossed the Jarvis band without fishing during the window (10.6 h presence).
