# Plan: a leaner SQL pipeline for the report and the public comment (2026-12-15)

Goal: fewer BigQuery queries and downloads, a simpler pipeline structure, and the **exact same final
figures, tables and values** in the HTML report (`report/`) and the public comment figures and lists.
Intermediate tables may change shape. Pipeline 00 (gfwr) is out of scope. The AIS positions table
`pihcmnm_ais_messages` (pipe v5 messages) stays as it is: everything is rebuilt from it.

Reference for good practice: [ocean-ghg-bwbs](https://github.com/emlab-ucsb/ocean-ghg-bwbs):
one data-pull pipeline that builds a chain of materialised BigQuery tables (each SQL file reads the
previous tables by id, passed in as target dependencies), downloads the final analysis-ready tables
whole (`bq_table_download`, no extra query) to `data/`, documents every downloaded file in a data
README (grain, rows, columns), and a second pipeline that only reads local files and renders the book.

## 1. Current state

| Pipeline | BigQuery jobs | Downloads | Notes |
|---|---|---|---|
| 01 data pull | 6 tables + zones upload | 0 | ais_messages (134 GB, 951 M rows), effort_by_area, effort_grid, trips, trip_effort_by_area, encounters |
| 02 report | 25 queries | 25 CSVs (≈ 330 MB, 283 MB of them `encounter_vessel_trips.csv`) | also draws most public comment figures |
| 03 public comment | 2 queries | 2 CSVs | reads 2 CSVs of pipeline 02 from disk |

Redundancies found:

1. **The positions table is scanned again and again.** 13 queries read `pihcmnm_ais_messages`
   directly (monument fishing, transits by area, transits by zone, transit grid, vessel grid, NZ
   longliners, band daily, closed-area pings, Pago Pago trip grid, carrier fleet effort x2, carrier
   hourly fishing, monument fishing trips), on top of the 4 tables of pipeline 01 built from it. The
   table is clustered by `ssvid` only, so the US-only queries still read every vessel.
2. **The same spatial join is repeated.** Positions are joined to the zones polygons (`ST_COVERS`) in
   effort_by_area, effort_grid, trip_effort_by_area, monument fishing, transits by area, transits by
   zone, band daily and closed-area pings, each with the same tie rule (smaller area_id).
3. **Trips are rebuilt five times.** pipe v5 `voyages_c3` with the same rules (confidence >= 3 at both
   ends, duration limits, shortest trip when one MMSI overlaps) in pihcmnm_trips, monument fishing,
   transits by area, transits by zone, transit grid, plus a sixth variant for the encounter vessels.
   Small differences between them (the trips table keeps only fleet vessel-years; the others keep all
   voyages) must be kept or proven not to matter.
4. **Overlapping trip downloads.** Pago Pago trips, US purse seine trips, US longline trips by port pair,
   Hawaiʻi longline trip effort, and the public comment Hawaiʻi longline trips are five slices of the
   same trips and trip effort tables; Pago Pago and US purse seine trip effort are two more.
5. **BigQuery -> R -> BigQuery round trips.** Five queries take literal arrays built in R from earlier
   downloads (carrier fleet effort x2, carrier hourly fishing, closed-area pings, monument fishing
   trips) and two take MMSI lists (vessel identity, carrier identity). Each round trip is a separate
   download plus query, and ties pipeline order to R code.
6. **One very large download.** `encounter_vessel_trips.csv` (283 MB) holds every trip of every vessel
   that had an encounter, worldwide, so R can find the next port after an encounter. Only a small part
   is used.
7. **Cross-pipeline file links.** Pipeline 03 reads `monument_fishing_us.csv` and
   `effort_grid_1deg_year_fleets.csv.gz` from pipeline 02's download folder.

## 2. Proposed structure

One data-pull pipeline builds every BigQuery table and downloads every CSV the report and the public
comment need. Pipelines 02 (report) and 03 (public comment) then only read local files: no BigQuery,
no `*_modified` checks, no cross-pipeline downloads.

### Layer 1: core tables (built once from the positions table)

| Table | Grain | Built from | Replaces |
|---|---|---|---|
| `trips` | one trip | `voyages_c3`, vessel_info, both anchorage versions | pihcmnm_trips and the 5 inline trip builds; fleet vessels **and** encounter partners; flags `in_fleet_year`; prev / next trip of the same vessel; Hawaiʻi and Pago Pago port flags; ports from both anchorage tables while both are still used |
| `positions` | one AIS position | `pihcmnm_ais_messages`, `zones`, `trips` | the 8 spatial joins and the per-query trip assignment. Adds one area id per layer (monument, buffer, eez, as_sector, region), `trip_id`, 0.1° cell, `is_fishing`, flag group, `area_status` (open / closed), reopening flags. Partitioned by date, clustered by flag group, `is_fishing`, `ssvid` |

The `positions` build is the only full scan of the 134 GB table (one scan instead of 13 plus the 4 core tables).
Every query after it reads only the columns and clusters it needs.

### Layer 2: analysis tables (small, built from layer 1)

| Table | Grain | Replaces |
|---|---|---|
| `effort_by_area` | vessel x area x month | pihcmnm_effort_by_area (same rows) |
| `effort_grid` | cell x month x class x flag group x monument | pihcmnm_effort_grid (same rows) |
| `trip_effort_by_area` | trip x area x status | pihcmnm_trip_effort_by_area (same rows) |
| `monument_fishing` | vessel x area x trip x status, with inside / outside split and conservative hours | report_monument_fishing_us + public_comment_monument_fishing_trips (no R literal) |
| `closed_area_pings` | position in the windows around closed-area fishing | report_closed_fishing_pings_us (windows from `monument_fishing`, no R literal) |
| `transits` | vessel x area (monument / buffer / zone layers) x trip | report_transits_by_area_us + report_transits_by_zone_us |
| `us_cell_grids` | cell x year x measure (fishing vessels, transit hours, transit vessels) | report_vessel_grid_us + report_transit_grid_us |
| `encounter_links` | encounter x side: trip containing it, next port, first Pago Pago arrival within the window | the 283 MB encounter_vessel_trips download |
| `carrier_fleet_fishing` | fleet trip x cell x hour, before / after the last carrier encounter | q2_carrier_pp_fleet_effort (x2) + q3_carrier_fleet_fishing_hourly (no R literal) |
| `vessel_identity` | MMSI x identity period | both identity queries (one MMSI list built in SQL) |

### Layer 3: downloads (whole tables or one light filter, about 14 instead of 27)

| File | Feeds | Replaces |
|---|---|---|
| `effort_by_area_us.csv` | ch. 1, 4, appendices A-B | same file |
| `effort_grid_us.csv.gz` | maps | same file |
| `effort_grid_1deg_year_fleets.csv.gz` | ch. 4, public comment fig. 11-14 | same file |
| `us_cell_grids.csv.gz` | unit maps, transit maps | vessel grid, transit grid |
| `trips.csv.gz` (US vessels + Pago Pago trips and the trip before each arrival) | ch. 1.3, 2, 3, app. C, public comment fig. 3 | 5 trip downloads |
| `trip_effort_by_area.csv.gz` (same trips) | ch. 1.3, 2, 3, app. C, E | 4 trip effort downloads |
| `trip_grid_pago_pago.csv.gz` | ch. 2 maps | same file |
| `monument_fishing.csv` | ch. 1.5, app. D, public comment fig. 6-9 and lists | 2 files |
| `closed_area_pings.csv.gz` | app. D, public comment fig. 7-9 | same file |
| `transits.csv` | ch. 1.5, app. A | 2 files |
| `encounters.csv.gz` + `encounter_links.csv` | ch. 2.3, 3.3, app. E-F | encounters + the 283 MB trips file |
| `carrier_fleet_fishing.csv` | ch. 2.3, 3.3 | 3 files |
| `vessel_identity.csv` | vessel lists | 2 files |
| `band_daily_2025.csv`, `nz_longline_vessels_us.csv` | ch. 1.2, app. A | same files, now cheap reads of `positions` |

Each file gets a row in `data/README.md` (grain, rows, columns), as in the bwbs repo.

### Pipelines after the change

- `_targets_01_data_pull.R`: zones upload, `pihcmnm_ais_messages` (unchanged), layers 1-3.
- `_targets_02_report.R` and `_targets_03_public_comment.R`: read `data/` only. Pipeline 03 no longer
  depends on pipeline 02's folder.

## 3. How we test it (nothing definitive until it matches)

1. **Separate names.** New BigQuery tables use a `v2_` prefix in `emlab-gcp.pihc_mnm` (or a separate
   dataset `pihc_mnm_v2`). The new pull runs as a separate pipeline (`_targets_01_data_pull_v2.R`,
   own store) and writes to `data/v2/`. Pipelines 02 and 03 get a switch (`PIHC_DATA_VERSION=v2`)
   that points them to `data/v2/`, `figures/v2/` and a separate store.
2. **Layer checks.** For tables that keep their rows (effort_by_area, effort_grid, trip_effort_by_area),
   an `EXCEPT DISTINCT` query both ways against the current tables: zero rows expected.
3. **Downstream checks.** Run 02 and 03 in v2 mode. Compare every target of the v2 store with the
   current store (`tar_read` both, `identical()`, with a numeric tolerance of 1e-9 only where
   BigQuery's summation order can move the last digits), and every figure and table file by checksum.
   Report every difference, with the target and the first values that differ.
4. **Switch.** Only when everything matches: rename `data/v2/` to the current folders, drop the old
   SQL files and tables.

## 4. Risks and how they are handled

- **Trip definitions.** The trips table keeps only fleet vessel-years; monument fishing and transits use
  all voyages; Pago Pago and US purse seine trips re-join ports from `named_anchorages_v20260302`
  instead of the old view. `trips` is a superset (all voyages passing the common rules, `in_fleet_year`
  flag, ports from both anchorage tables) and `positions` keeps two trip ids (`trip_id`: fleet
  vessel-years, `trip_id_all`: all voyages), so each layer-2 query uses the variant it uses today.
  Check: trip sets and position-to-trip assignment, `EXCEPT DISTINCT` both ways against each current
  build. One id is dropped at the switch only if both agree wherever they are used.
- **Gap and fishing rules.** `positions` keeps raw `hours`, raw `nnet_score` (nulls included) and
  `after_gap = hours > gap_hours`, not a single precomputed fishing flag. Each layer-2 query copies
  today's filter verbatim (`nnet_score > threshold` for fishing, `nnet_score = 0` and not after a gap
  for transits). Check: `EXCEPT DISTINCT` against the current download.
- **Spatial join.** Same `zones` table, same `ST_COVERS`, same tie rule (smaller area_id per layer),
  copied verbatim. Check: `EXCEPT DISTINCT` on effort_by_area, effort_grid and trip_effort_by_area,
  zero rows expected.
- **R logic moved to SQL** (carrier trips of interest, carrier class fix, next port, Pago Pago window).
  Stage A: keep the R rules, fed from the new downloads. Stage B: move one rule at a time to SQL and
  compare key by key with the R result (e.g. next port per encounter side from `encounter_links` vs
  the one R finds in `encounter_vessel_trips.csv`, for every encounter). A rule with an unexplained
  difference stays in R, passed as one combined literal instead of five.
- **Floating point.** Every SQL output ends with `ORDER BY` (fixed row order). Characters and integers
  must match exactly, numbers within 1e-9; the rendered book text (numbers as printed) and the table
  CSVs exactly. Figures by checksum; if a PNG differs, the plotted data (`ggplot_build`) is compared to
  tell a real change from rendering noise.
- **End of the period.** The data stop in September 2026 and GFW history has not changed, but trips and
  encounter-vessel trips overlapping the period may end later, and a vessel's last voyage is left out
  while still open: a 2026 trip still at sea when our tables were built (trips 2026-11-26) can be
  complete now. No rerun of the current SQL: a difference is only accepted as this if it is limited to
  such late-2026 trips, listed separately.
- **Cost.** `positions` = one scan of `pihcmnm_ais_messages` (about 134 GB) plus about the same in
  storage. Every query is dry-run first; above 10 GB needs approval. The expensive builds rebuild only on
  purpose (`tar_cue(mode = "never")` or a manual trigger), so a code edit cannot start a 134 GB scan.

## 5. Cost

Every query is dry-run first and its estimate reported (anything above 10 GB needs approval). Expected:
one full scan of `pihcmnm_ais_messages` for `positions` (about 134 GB), then small scans of the
clustered `positions` table, instead of 13 separate scans of the positions table today (several of them tens of GB;
the current estimates are measured by dry run in step 2, not guessed here). A
before/after table of dry-run estimates per query goes into this note during the build.

## 6. Steps

1. Agree on this plan (table list, download list, test method).
2. Write the layer 1 SQL (`trips`, `positions`), dry-run, build under `v2_`, compare with the current
   core tables.
3. Write the layer 2 SQL and the downloads, one group at a time (effort, trips, monuments, transits,
   encounters), each compared before moving on.
4. Adapt the readers in pipelines 02 and 03 to the new files (v2 switch), run both, compare all targets
   and files.
5. Switch, clean up, update `data/README.md`.

## 7. Progress log

2026-12-15 (pipeline `_targets_01_data_pull_v2.R`, BigQuery dataset `emlab-gcp.pihc_mnm_v2`, downloads in `data/v2/`):

- **Layer 1 built.**
  - `v2_fleet_years`: 32,876 vessel-years, 49.2 GB.
  - `v2_trips_base` (FROZEN, see below).
  - `v2_positions`:
    - 950,880,622 rows, the same as the source; 86.6 GB storage; 69.7 GB to build.
    - Slimmed after a first wide version (268 GB). Text trip ids are now INT64 keys `FARM_FINGERPRINT(trip_id)`, unique over the trips.
    - `seg_id`, vessel class, engine power and Honolulu date are dropped. Class and power come from `v2_fleet_years`.
- **No duplicate positions.** No two positions share `ssvid` and `timestamp` (all 950,880,622 checked), so the one-row-per-key steps of the current trip queries do nothing.
- **GFW data changed.** `voyages_c3` and `vessel_info` were reprocessed after our tables were built.
  - Trips rebuilt from today's voyages add 153, drop 16 (48 of the added end before 2026-11-26, some from 2015) and change 170.
  - Every difference was explained by those changes (zero unexplained).
  - Decision: v2 uses the frozen voyage records of `pihcmnm_trips` (`sql/v2/v2_trips_base_frozen.sql`) for the validation. `sql/v2/v2_trips_base.sql` is kept for a refresh.
- **Checks, all identical** (rows only in one: 0; numbers within 1e-9):
  - effort downloads:
    - `effort_by_area_us.csv`: 84,454 rows;
    - `effort_grid_us.csv.gz`: 745,578 rows;
    - `effort_grid_1deg_year_fleets.csv.gz`: 94,922 rows.
  - `v2_trips` = `pihcmnm_trips` and `v2_trip_effort_by_area` = `pihcmnm_trip_effort_by_area` (0 / 0 / 0).
- **Cost notes** (billed, from `region-us.INFORMATION_SCHEMA.JOBS_BY_USER`):
  - **Clustering did not prune at first.** With daily partitions (about 230,000 rows, one storage block each), clustering by flag could not skip anything. US-only queries were billed the full read: effort by area 51 GB, US grid 38 GB, monument fishing 36 GB.
  - Fix: `v2_positions` rebuilt with yearly partitions (`TIMESTAMP_TRUNC(timestamp, YEAR)`, about 7 GB each) clustered by flag, ssvid.
  - The billed GB of every v2 job are now printed to the log (`run_v2_query_and_save_table()`, `v2_download_query_to_csv()`).
  - **An edit to a shared helper function rebuilt `v2_fleet_years`** (49 GB) and `v2_trips_base`. Validated tables and downloads now have `cue = tar_cue(mode = "never")`; rebuild them only on purpose with `tar_invalidate()`.
  - All-flag queries over `v2_positions` cost about 50-53 GB each.
  - Billed for v2 on 2026-12-15: about 810 GB before the yearly rebuild.
- **Trip downloads: 7 became 2.**
  - `trips.csv.gz`: US vessels plus the Pago Pago trips, with both port versions and the previous / next trip.
  - `trip_effort_by_area.csv.gz`: the trip effort rows of those trips.
  - Both cost 0.2 GB.
  - `v2_write_trip_files()` (r/functions_v2.R) rebuilds the 7 current files from them. All identical (0 / 0 / 0, max difference 6e-15):
    - q2 Pago Pago trips and effort;
    - q3 US purse seine trips and effort;
    - US longline trips by port pair;
    - Hawaiʻi longline trip effort;
    - public comment Hawaiʻi trips.
- **Monuments.**
  - `v2_monument_fishing` is a BigQuery table; `monument_fishing_us.csv` reads it.
  - The closed-area pings and the public comment monument trips read it directly (no R-built literals).
  - Checks:
    - `monument_fishing_us.csv`: 99 rows, identical except shipname / callsign / imo. GFW's `product_vessel_info_summary` has ties (2-4 vessel_ids with equal positions) for 12 vessel-years, which the current query resolves at random; v2 breaks ties by vessel_id.
    - `monument_fishing_trips.csv`: 191 rows, identical.
  - Billed after the yearly rebuild: monument fishing 11.3 GB (was 36.5); public comment trips 3.9-4.2 GB.
  - Dry runs fell to the pruned size once BigQuery updated the clustering metadata of the new table.
- **Closed-area pings.**
  - The windows are built in SQL from `v2_monument_fishing`.
  - `closed_fishing_pings_us.csv.gz` matches (60,741 rows; `seg_id` dropped, unused). Billed 5.6 GB, but 15 min of runtime from the vessel-only range join (to speed up: join on vessel and day).
- **Transits and grids.** All 6 identical, about 28 GB billed in total (the current versions took up to 155 GB each):
  - transits by area (5,359 rows; tied names excluded);
  - transits by zone (1,499);
  - transit grid (199,114);
  - vessel grid (27,765);
  - NZ longliners (308);
  - band daily (124).
- **Pago Pago trip grid.** Identical (473,961 rows), 44.4 GB billed (all flags, no pruning).
- **Encounters.**
  - `encounters.csv`: identical (163,169 rows).
  - The 283 MB `encounter_vessel_trips.csv` (1,006,683 trips) is replaced by the trips the analysis reads: 54,497 trips, 15.6 MB. These are the trips containing an encounter of the vessel, plus the Pago Pago arrivals.
    - Validation reads the frozen current download, loaded into `v2_encounter_vessel_trips_frozen`.
    - Checked with the report's own functions: `prep_encounters()` (147,569 rows), `prep_carrier_pp_fleet_trips()` (29) and `prep_q3_enc_fleet_trips()` (24) are `identical()` on the full and the reduced file.
- **Carrier fishing: 3 downloads became 1.**
  - `carrier_fleet_fishing_positions.csv.gz` (fishing positions of the superset of trips, 11.7 GB billed).
  - `v2_carrier_files()` rebuilds the three current tables with the report's trip lists and the same joins and time windows. All identical: 19,528, 1,574 and 10,685 rows.
- **Identities: 2 downloads became 1.**
  - `vessel_identity.csv`: the vessel list is built in SQL (monument, transit and carrier vessels).
  - GFW updated `identity_core` (a view) since the current downloads, so v2 reads the frozen downloads (`v2_identity_frozen`) for the validation.
  - Both current files are identical as row sets: 315 and 273 rows.
- **Step 7, pipelines 02 and 03 on the current vs the v2 data** (2026-12-16).
  - Setup:
    - `PIHC_DATA_VERSION=base|v2` switch in both pipelines;
    - `data/v2/compat/` and `compat_pc/` hold every file they read under its current name (`v2_compat_files`);
    - fresh runs in stores `02_report_base`, `02_report_v2`, `03_public_comment_base`, `03_public_comment_v2`;
    - `v2_compare_stores()` and `v2_same_unordered()`.
  - **Pipeline 02** (175 targets). Every figure and table file is byte-identical. `facts_bq`, `unit_tables`, `zone_summary` and `coverage_table` are equal within 1e-9.
  - The only differences:
    - the input CSVs (row order and number formatting);
    - objects that are the same apart from row order: 12;
    - `enc_trips` (the reduced file, by design) and `enc` (internal row index only);
    - `closed_fishing_pings` (`seg_id` dropped);
    - tied GFW identities (names in `transits` and `monument_fishing`);
    - `hours_wcpfc`, `hours_pm`, `hours_units`, `vessels`, `q1_data`: extra or missing rows with about 1e-13 h. These are floating residues of REGION-OTHER = total - US - high seas that pass `fishing_hours > 0` depending on the summation order. A **pre-existing issue**: such rows can add vessels to the other-EEZ counts in any run.
  - **Pipeline 03** (30 targets):
    - the hi_ll trips are the same apart from row order;
    - `fig04_reopening_trips.png` differs only in the random horizontal jitter of the points (same data; the jitter depends on row order);
    - the monument trip list / supplementary list: 2 callsigns from tied identities, and one value at a rounding edge (85.835 h shown as 85.84 vs 85.83).
- **Conclusion:** v2 reproduces every report and public comment output. The remaining differences come from non-determinism already in the current pipeline (row order, identity ties, float residues, jitter) or from the frozen inputs.
- **Possible hardening** (not done):
  - REGION-OTHER float residues: **done in R** (2026-12-16). `build_bq_hours_by_area()` and `build_bq_vessels()` in `r/functions_report.R` now keep `fishing_hours > 1e-6` instead of `> 0`. Residues reach at most about 1.1e-13 h, and the smallest real value is 0.0028 h (10 s). **To do at the next query update:** fix it at the source in `sql/v2/v2_effort_by_area_us.sql`, either with `IF(x < 1e-6, 0, x)` in place of `GREATEST(x, 0)`, or by summing REGION-OTHER directly over positions in neither REGION-US nor REGION-HS (no subtraction). Then drop the R threshold. Not done now because the download rerun costs about 55 GB;
  - a fixed seed for the jitter;
  - tie-breaks in every identity pick.

2026-12-16, **switch-over** (step 8: v2 made definitive; inputs stay frozen until a deliberate refresh):

- **Pipeline 01** is now one script, `_targets_01_data_pull.R` (the former `_targets_01_data_pull_v2.R` plus the source tables
  of the old pipeline 01). Layer 0 (`zones`, `pihcmnm_ais_messages`, `pihcmnm_trips`, `pihcmnm_encounters`) and the core v2
  tables are wrapped in `bq_build_once()` (r/functions.R): built only when the table is missing, so a new store or an edited
  SQL never rebuilds or overwrites them. The old `pihcmnm_effort_by_area`, `pihcmnm_effort_grid` and
  `pihcmnm_trip_effort_by_area` targets, and all check / compat targets, are gone. Names kept: BigQuery tables `v2_*`,
  folder `data/v2/`, the SQL in `sql/v2/` (renaming them would rerun the paid downloads; do it at the next full rebuild).
  Local store: `01_data_pull_v2` copied to `01_data_pull`; `tar_make` after the switch ran only metadata calls (no query).
- `data/boundaries/zones_bq.gpkg` is frozen too (written only when missing): rebuilt with today's sf / GEOS, the 21 buffer
  rings get different vertices (same areas to 1e-8), while the BigQuery `zones` table was built from the committed file.
- **Pipelines 02 and 03** read `data/v2/` directly (file targets; no BigQuery, no `PIHC_DATA_VERSION`). The per-question
  trip files (`v2_write_trip_files()`), the carrier fleet cells (`carrier_fleet_cells()`, `carrier_fleet_hourly()`) and the
  identities (`read_vessel_identity_for()`, the combined identity file filtered to the MMSIs of each use) are cut in R into
  `data/v2/derived/`.
- **Check** against the validated v2 stores (`02_report_v2`, `03_public_comment_v2`), every target:
  - pipeline 03: identical, except the identity file (now the combined file) and its object (same values, readr attributes);
  - pipeline 02: 114 identical. Objects that differ: `hours_wcpfc`, `vessels`, `hours_units`, `q1_data`, exactly the
    REGION-OTHER residue rows that the new `> 1e-6` filter drops (filtering the validated objects the same way makes them
    identical); identity as above. 11 maps differ in bytes only: their inputs are identical, and redrawing one in fresh R
    sessions from either store gives the same bytes (a third hash), so the PNG bytes depend on the R session, as already
    seen between the earlier runs. `facts_bq` and every table identical.
- **Removed:** 27 old SQL files (in git history; `sql/pihcmnm_encounter_vessel_trips.sql` kept for a refresh of the frozen
  encounter trips, `sql/check_encounters_raw_vs_published.sql` kept as a documented check), the R helpers that built SQL
  literals or downloads (`download_bq_query_to_csv()`, `bq_table_modified()`, `trips_array_sql()`, ...), the v2 check
  helpers that compared with the old files. Kept for future re-validation: `v2_compare_csv()`, `v2_compare_stores()`,
  `v2_same_unordered()`.
- **Report re-rendered on the Mac** from the v2 data (figures untrimmed): the text of all 15 pages is identical to the
  previous HTML (2,539 lines, every number, table and caption). The 37 figures were compared one by one in a side-by-side
  viewer (10 byte-identical, 27 differ only in rendering: trimming, font metrics). Supplementary list
  `closed_area_fishing_vessels_trips.csv`: 2 callsigns from tied GFW identities (now resolved by vessel_id, so stable) and
  one value at a rounding edge (85.835 h: 85.84 before, 85.83 now). Local check folders, old downloads and the check
  stores deleted.

2026-12-16, **names without "v2"** (one version only):

- BigQuery: the v2 tables copied (free copy jobs) into `emlab-gcp.pihc_mnm` as `fleet_years`, `trips_base`, `positions`,
  `trips`, `trip_effort_by_area`, `encounter_vessel_trips_frozen`, `vessel_identity_frozen`; `monument_fishing` rebuilt.
  One dataset now. SQL in `sql/` (no `sql/v2/`), targets and R functions without the `v2_` prefix (`r/functions_v2.R`
  split into `r/functions_derived.R`, the per-question files, and `r/functions_checks.R`, the comparison tools; the
  BigQuery helpers moved to `r/functions.R`). Downloads in `data/bq/`, per-question files in `data/derived/`.
  The `*_v2` port columns keep their name: they refer to GFW's anchorage table `named_anchorages_v20260302`.
- The 19 downloads rebuilt under the new names: 172 GB billed (~$1). Dry runs on the copied `positions` table came out
  higher than before (61-67 GB for the transits and closed-area pings; billed 6-10 GB as before): approved manually,
  cap `max_gb_scans` = 70 for those 4. All 19 hold the same values as before (`compare_csv()`: same rows, numbers within
  1.4e-12; 9 byte-identical).
- Report figures in `figures/report/` and tables in `tables/report/` named by their number in the report
  (`fig_2.3_grid_map_longline.png`, `tab_E.1_rings_by_monument.csv`; `tab_3_us_ps_ports.csv`: the unnumbered port list
  of Chapter 3).
- Supplementary list hours now round half up (`round(x + 1e-9, 2)`): plain `round()` flipped values sitting exactly on
  a .xx5 edge with the 1e-15 float noise of each run (CAPE MAY 110.35 / 110.36 between two runs today). Against the
  previous HTML: NAHOA 0.22 -> 0.23 h and TRACEY C 494.40 -> 494.41 h, plus the 2 tied callsigns.
- The report now tracks the two supplementary lists (`tar_quarto()` extra_files), so a change in pipeline 03 re-renders
  it (run 03 before 02).
- Check: report re-rendered; text of all 15 pages identical to the previous HTML (2,539 lines); 02 / 03 targets identical
  or equal within 1e-9 apart from row order and the figure bytes (session).
- **Still to do:** rebuild the figures on sequoia (trimming) and re-render there; copy the local `01_data_pull` store to
  Nextcloud (otherwise a run there redoes the downloads, ~170 GB billed).
- Deleted in BigQuery (2026-12-16): the dataset `pihc_mnm_v2` (8 tables, copies of the tables above) and the unused
  `pihcmnm_effort_by_area`, `pihcmnm_effort_grid`, `pihcmnm_trip_effort_by_area`. `pihc_mnm` holds the 12 tables of
  pipeline 01 (221.9 GB).

