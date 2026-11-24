# AIS ping pull (`sql/ais_positions.sql`): decisions so far

Draft agreed in the 2026-11-24 discussion. Not run yet: nothing in `emlab-gcp.pihc_mnm` so far.

## Downstream rule: define fishing from `nnet_score`

The table stores the raw GFW fishing score (`nnet_score`) per ping and **no fishing flag**.
Every query that reads the table must define fishing itself:

```sql
IFNULL(nnet_score > {fishing_score_threshold}, FALSE) AS is_fishing   -- threshold = 0.5
```

- 0.5 is the GFW / ocean-ghg threshold. Keep it as one parameter (a targets value passed to the
  SQL templates) so it can change in one place without re-pulling.
- `nnet_score` can be NULL. `NULL > 0.5` is NULL, not FALSE: wrap it in `IFNULL(..., FALSE)` (or
  `COALESCE(nnet_score, 0) > 0.5`) so those pings count as non-fishing.
- Fishing hours = `SUM(IF(is_fishing, hours, 0))`. Transit / non-fishing hours = the rest.
- ocean-ghg uses `night_loitering` instead of `nnet_score` for squid jiggers. Not needed: squid
  jiggers are not in our vessel classes (and not reading the column saves ~5% of the scan).

## What the query does

- **Pings**: `global-fishing-watch.pipe_ais_v4_published.messages`. ALL pings are kept (fishing and
  not), as in ocean-ghg `ping_level_emissions.sql`, so transits, distances, speeds and trip
  durations can be computed.
- **Quality filters** (ocean-ghg `ping_level_emissions.sql`):
  - speed < 2 x design speed, with speed = AIS `speed_knots` for gaps <= 1 h, else `implied_speed_knots`
  - `hours > 0`
  - good segments (`pipe_ais_v4_published.segs_activity`, `good_seg`)
  - no overlapping segment-days (`world-fishing-827.gfw_research.overlap_segs_daily_v20260109`,
    which covers data up to 2026-10-02)
  - pings in water (`world-fishing-827.proj_ocean_ghg.inland_cell_raster`, 0.05 degree cells)
- **Vessel identity**: GFW pipe v5 `pipe_ais_identity_v5_partners_published.product_vessel_info_summary`
  (as in `high_seas_effort_2025.sql`), NOT the ocean-ghg `vessel_info` table.
  - Flag (`gfw_best_flag`), engine power (`rf_best_engine_power_kw`) and design speed
    (`rf_max_speed_kn`) collapsed to one row per ssvid with `ANY_VALUE` (they never vary within
    an ssvid). Vessels need power > 0 and speed > 0, and `noisy_vessel` must be false on all rows.
  - **Vessel class = `prod_geartype`** (the class GFW's map / API / 4Wings use, as in the gfwr
    preliminary analysis), joined **by ssvid and year** because it changes by year. When an
    ssvid-year has two values (10k of 15M), the vessel_id with the most positions wins.
  - Why not `rf_atomic_class`: it is one stable, always specific value per ssvid, but it is a
    model prediction. `prod_geartype` is more conservative (specific gear only when GFW is
    confident, otherwise `fishing` / `fixed_gear`; `inactive` / `insufficient_data` in low-
    activity years). Consequence: ~66 US vessels that rf calls drifting longliners are only
    `fishing` in prod and are left out (they were also left out of the preliminary analysis).
    US vessels by year (2018-2025): ~222-234 by prod vs ~260-271 by rf (DLL + TPS, global).
- **Classes kept**: `drifting_longlines`, `tuna_purse_seines`, `purse_seines`, `other_purse_seines`,
  any flag (Q2 needs foreign vessels arriving in Pago Pago). A vessel only counts in the years
  its class is one of these. Left out: `set_longlines` (US ones are the Alaska groundfish fleet),
  `seiners`, `other_seines`, `purse_seine_support`, and all non-fishing classes.
  The SOW says "purse seine" in general and "tuna purse seine" only in RQ3. All 44 US purse
  seiners are `tuna_purse_seines`.
- **Area**: `'WCPFC' IN UNNEST(regions.rfmo)` on each ping (GFW's region tag, checked on messages
  2026-11-24: the value is exactly `WCPFC`). Nothing uploaded.
  - Hawaii longline effort east of 150W (north of 4S) is IATTC and is NOT pulled. Q4 fleet totals
    therefore cover the WCPFC part only. Adding it later means a new full scan.
  - GFW's WCPFC boundary may differ slightly from the FAO polygon our zones' `region` layer uses
    (`data/boundaries/wcpfc.gpkg`). Only matters at the outer edge of the region totals.
- **Output columns**: `ssvid, seg_id, timestamp, hours, lat, lon, distance_nm, speed_knots,
  nnet_score, flag, vessel_class, main_engine_power_kw`.
  Dropped on purpose (2025 dry run: together 16% of the scan, ~1 TB/yr): `receiver_type`
  (satellite vs terrestrial, only used by ocean-ghg for emissions), `distance_from_shore_m`
  (zones locate every ping), `distance_from_port_m` (in-port time comes from port visits /
  trips; if fishing-effort numbers need to match GFW's near-port handling, use port visits).

## Cost (dry runs, on-demand ~$6.25/TB)

- 2025: 5.0 TB. Oct 2014 - Sep 2026: 26.9 TB (~$170).
- Every query on the `messages` view pays ~28 GB fixed overhead (its joins), so build in **yearly**
  chunks, not monthly (`create_bq_partitioned_table_in_chunks(chunk_by = "year")` from ocean-ghg).
- Fleet and area filters only shrink the stored table, not the scan. Columns drive the cost:
  `regions.rfmo` added ~15%, dropping `night_loitering` saved ~5%, dropping `receiver_type` and
  the two distance columns saved ~16%.

## Open before the pilot

- Carriers (`prod_geartype = 'carrier'`): Q2.2 asks where carriers operated before reaching
  Pago Pago. Not in the pull yet (encounters cover it only partly, see
  `notes/2026-11-24-encounters-and-carriers.md`).
- Add `vessel_id` (links pings to port visits, trips and encounters, which are keyed on it)?
- Pilot one month first, check billed bytes vs the dry run, row counts, and compare with the
  preliminary analysis (2025 window: 1,168 h in the band, 12 US longliners).
